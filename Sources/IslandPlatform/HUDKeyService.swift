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
public protocol TrustProvider {
    func isTrusted() -> Bool
}

@MainActor
public protocol EventTap {
    var isValid: Bool { get }
    var isEnabled: Bool { get }
    func enable()
    func invalidate()
}

@MainActor
public protocol EventTapFactory {
    func create(callback: CGEventTapCallBack, context: UnsafeMutableRawPointer) -> (any EventTap)?
}

private struct SystemTrustProvider: TrustProvider {
    func isTrusted() -> Bool { AXIsProcessTrusted() }
}

@MainActor
private final class SystemEventTap: EventTap {
    private let port: CFMachPort
    private let source: CFRunLoopSource

    init(port: CFMachPort, source: CFRunLoopSource) {
        self.port = port
        self.source = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
    }

    var isValid: Bool { CFMachPortIsValid(port) }
    var isEnabled: Bool { CGEvent.tapIsEnabled(tap: port) }
    func enable() { CGEvent.tapEnable(tap: port, enable: true) }
    func invalidate() {
        CFMachPortInvalidate(port)
        CFRunLoopSourceInvalidate(source)
    }
}

private struct SystemEventTapFactory: EventTapFactory {
    func create(callback: CGEventTapCallBack, context: UnsafeMutableRawPointer) -> (any EventTap)? {
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: 1 << 14, callback: callback, userInfo: context) else { return nil }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
            CFMachPortInvalidate(port)
            return nil
        }
        return SystemEventTap(port: port, source: source)
    }
}

@MainActor
public final class HUDKeyService {
    private let streams = HUDKeyEventStreams()
    public var events: AsyncStream<TransientEvent> { streams.all.stream }
    public var interceptedEvents: AsyncStream<TransientEvent> { streams.intercepted.stream }
    private let trustProvider: any TrustProvider
    private let tapFactory: any EventTapFactory
    public var isActive: Bool {
        trustProvider.isTrusted() && tap?.isValid == true && tap?.isEnabled == true
    }
    public var takesVolumeKeys = true
    public var takesBrightnessKeys = true
    public var shouldPassThrough: @MainActor () -> Bool = { false }
    private let brightness = DisplayBrightness()
    private var tap: (any EventTap)?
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
        "accessibility=\(trustProvider.isTrusted()), inputMonitoring=\(CGPreflightListenEventAccess()), tapActive=\(isActive), tapAttempt=\(lastTapAttempt), received=\(receivedKeyPresses), intercepted=\(interceptedKeyPresses), lastKeyResult=\(lastKeyResult)"
    }

    private enum Key: Int { case volumeUp = 0, volumeDown, brightnessUp, brightnessDown, mute = 7 }

    public convenience init() {
        self.init(trustProvider: SystemTrustProvider(), tapFactory: SystemEventTapFactory())
    }

    public init(trustProvider: any TrustProvider, tapFactory: any EventTapFactory) {
        self.trustProvider = trustProvider
        self.tapFactory = tapFactory
    }

    @discardableResult
    public func start() -> Bool {
        if !started {
            started = true
            routeListener = AudioPropertyListener(OutputDevice.system, OutputDevice.defaultOutput) { [weak self] in
                self?.followDefaultOutput()
            }
            followDefaultOutput()
            // Only re-arms the key tap if macOS disabled it; no need to wake every second.
            let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshTapStatus() }
            }
            timer.tolerance = 0.5
            statusTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }
        refreshTapStatus()
        return isActive
    }

    private func removeTap() {
        tap?.invalidate()
        tap = nil
        handledKeys.removeAll()
    }

    // Also called by the periodic timer so re-granting permission recreates the tap.
    func refreshTapStatus() {
        guard started, trustProvider.isTrusted() else {
            removeTap()
            lastTapAttempt = started ? "Accessibility unavailable" : "not started"
            return
        }
        if tap?.isValid != true {
            removeTap()
            let callback: CGEventTapCallBack = { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let service = Unmanaged<HUDKeyService>.fromOpaque(context).takeUnretainedValue()
                let swallow = MainActor.assumeIsolated { service.handle(type, event: event) }
                return swallow ? nil : Unmanaged.passUnretained(event)
            }
            tap = tapFactory.create(callback: callback, context: Unmanaged.passUnretained(self).toOpaque())
            guard tap != nil else { lastTapAttempt = "event tap creation failed"; return }
        }
        if tap?.isEnabled != true {
            handledKeys.removeAll()
            tap?.enable()
        }
        lastTapAttempt = isActive ? "enabled" : "disabled"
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
            return false
        }
        refreshTapStatus()
        guard isActive else { return false }
        guard type.rawValue == 14, let ns = NSEvent(cgEvent: event), ns.subtype.rawValue == 8,
              let key = Key(rawValue: (ns.data1 >> 16) & 0xffff) else { return false }
        let phase = (ns.data1 >> 8) & 0xff
        if phase == 0x0b { return handledKeys.remove(key) != nil }
        guard phase == 0x0a else { return false }
        guard !shouldPassThrough() else { return false }
        switch key {
        case .volumeUp, .volumeDown, .mute: guard takesVolumeKeys else { return false }
        case .brightnessUp, .brightnessDown: guard takesBrightnessKeys else { return false }
        }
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
