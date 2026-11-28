import AppKit
import ApplicationServices
import IslandCore

/// The first external change is immediate. A burst gets a trailing read from the device,
/// so the final value is delivered even if CoreAudio sends no further notification.
struct VolumeCoalescer {
    enum Action: Equatable { case ignore, emit, readAt(ContinuousClock.Instant) }
    private var lastValue: TransientEvent?
    private var lastEmission: ContinuousClock.Instant?

    init(baseline: TransientEvent? = nil) { lastValue = baseline }

    mutating func emitted(_ value: TransientEvent, at now: ContinuousClock.Instant) {
        lastValue = value
        lastEmission = now
    }

    mutating func external(_ value: TransientEvent, at now: ContinuousClock.Instant) -> Action {
        guard value != lastValue else { return .ignore }
        if let lastEmission {
            let next = lastEmission.advanced(by: .milliseconds(100))
            if now < next { return .readAt(next) }
        }
        emitted(value, at: now)
        return .emit
    }
}

struct HUDKeyEventStreams {
    // Consumers may subscribe to just one stream; retain a bounded recent history.
    let all = AsyncStream<TransientEvent>.makeStream(bufferingPolicy: .bufferingNewest(64))
    let intercepted = AsyncStream<TransientEvent>.makeStream(bufferingPolicy: .bufferingNewest(64))

    func emit(_ value: TransientEvent, interceptedKey: Bool) {
        all.continuation.yield(value)
        if interceptedKey { intercepted.continuation.yield(value) }
    }

    func finish() {
        all.continuation.finish()
        intercepted.continuation.finish()
    }
}

@MainActor
public final class HUDKeyService {
    private let streams = HUDKeyEventStreams()
    public var events: AsyncStream<TransientEvent> { streams.all.stream }
    public var interceptedEvents: AsyncStream<TransientEvent> { streams.intercepted.stream }
    private var tapActive = false
    public private(set) var isActive: Bool {
        get {
            guard tapActive, let tap, CFMachPortIsValid(tap), AXIsProcessTrusted() else { return false }
            return CGEvent.tapIsEnabled(tap: tap)
        }
        set { tapActive = newValue }
    }
    private let brightness = DisplayBrightness()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var statusTimer: Timer?
    private var handledKeys: Set<Key> = []
    private var routeListener: AudioPropertyListener?
    private var listeners: [AudioPropertyListener] = []
    private var device: OutputDevice?
    private var coalescer = VolumeCoalescer()
    private var trailingRead: Task<Void, Never>?
    private var started = false
    private var lastTapAttempt = "not started"
    private var receivedKeyPresses = 0
    private var interceptedKeyPresses = 0
    private var lastKeyResult = "none"

    /// No key contents or media metadata are included; useful when macOS retains its native HUD.
    public var diagnosticSummary: String {
        "accessibility=\(AXIsProcessTrusted()), inputMonitoring=\(CGPreflightListenEventAccess()), tapActive=\(isActive), tapAttempt=\(lastTapAttempt), received=\(receivedKeyPresses), intercepted=\(interceptedKeyPresses), lastKeyResult=\(lastKeyResult)"
    }

    private enum Key: Int { case volumeUp = 0, volumeDown, brightnessUp, brightnessDown, mute = 7 }

    public init() {}

    @discardableResult
    public func start() -> Bool {
        if !started {
            started = true
            routeListener = AudioPropertyListener(OutputDevice.system, OutputDevice.defaultOutput) { [weak self] in
                self?.followDefaultOutput()
            }
            followDefaultOutput()
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshTapStatus() }
            }
            statusTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        refreshTapStatus()
        guard AXIsProcessTrusted() else { lastTapAttempt = "Accessibility unavailable"; return false }
        if let tap {
            if !isActive { CGEvent.tapEnable(tap: tap, enable: true) }
            refreshTapStatus()
            lastTapAttempt = isActive ? "enabled" : "disabled"
            return isActive
        }
        let callback: CGEventTapCallBack = { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let service = Unmanaged<HUDKeyService>.fromOpaque(context).takeUnretainedValue()
            let swallow = MainActor.assumeIsolated { service.handle(type, event: event) }
            return swallow ? nil : Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: 1 << 14, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { lastTapAttempt = "event tap creation failed"; return false }
        self.tap = tap
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        refreshTapStatus()
        lastTapAttempt = isActive ? "enabled" : "disabled"
        return isActive
    }

    private func removeTap() {
        isActive = false
        if let tap { CFMachPortInvalidate(tap) }
        if let source { CFRunLoopSourceInvalidate(source) }
        tap = nil
        source = nil
        handledKeys.removeAll()
    }

    private func refreshTapStatus() {
        guard let tap, CFMachPortIsValid(tap), AXIsProcessTrusted() else {
            removeTap()
            return
        }
        isActive = CGEvent.tapIsEnabled(tap: tap)
        if !isActive { handledKeys.removeAll() }
    }

    public func stop() {
        started = false
        statusTimer?.invalidate()
        statusTimer = nil
        removeTap()
        routeListener = nil
        listeners.removeAll()
        device = nil
        trailingRead?.cancel()
        trailingRead = nil
        coalescer = VolumeCoalescer()
    }

    isolated deinit { stop(); streams.finish() }

    private func followDefaultOutput() {
        guard started else { return }
        let next = OutputDevice.current
        guard next != device else { return }
        listeners.removeAll()
        trailingRead?.cancel()
        trailingRead = nil
        let firstDevice = device == nil
        device = next
        guard let next else { return }
        listeners = [OutputDevice.volume, OutputDevice.mute].compactMap { property in
            AudioPropertyListener(next.id, property) { [weak self] in
                guard self?.device == next else { return }
                self?.volumeChanged()
            }
        }
        if firstDevice { coalescer = VolumeCoalescer(baseline: next.state) }
        else { volumeChanged() }
    }

    private func volumeChanged() {
        refreshTapStatus()
        guard let value = device?.state else { return }
        switch coalescer.external(value, at: .now) {
        case .emit: streams.emit(value, interceptedKey: false)
        case .ignore: break
        case .readAt(let deadline):
            guard trailingRead == nil else { return }
            trailingRead = Task { [weak self] in
                do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.trailingRead = nil
                self.volumeChanged()
            }
        }
    }

    private func handle(_ type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            handledKeys.removeAll()
            refreshTapStatus()
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            refreshTapStatus()
            return false
        }
        refreshTapStatus()
        guard isActive else { return false }
        guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8,
              let key = Key(rawValue: (ns.data1 >> 16) & 0xffff) else { return false }
        let phase = (ns.data1 >> 8) & 0xff
        if phase == 0x0b { return handledKeys.remove(key) != nil }
        guard phase == 0x0a else { return false }
        receivedKeyPresses += 1
        let fine = ns.modifierFlags.contains([.option, .shift])
        let step: Float = fine ? 1.0 / 64 : 1.0 / 16
        let value: TransientEvent?
        switch key {
        case .volumeUp, .volumeDown, .mute:
            followDefaultOutput()
            if key == .mute && ns.data1 & 1 != 0 { return handledKeys.contains(.mute) }
            value = key == .mute ? device?.toggleMute() : device?.adjust(by: key == .volumeUp ? step : -step)
        case .brightnessUp, .brightnessDown:
            value = brightness?.adjust(by: key == .brightnessUp ? step : -step).map { .brightness(level: $0) }
        }
        guard let value else {
            lastKeyResult = "\(key): device adjustment unavailable"
            handledKeys.remove(key)
            return false
        }
        if value.kind == .volume { coalescer.emitted(value, at: .now) }
        handledKeys.insert(key)
        interceptedKeyPresses += 1
        lastKeyResult = "\(key): intercepted"
        streams.emit(value, interceptedKey: true)
        return true
    }
}
