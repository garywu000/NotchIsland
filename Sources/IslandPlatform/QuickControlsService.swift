import AppKit
import CoreWLAN
import Intents
import IOKit.pwr_mgt
import IslandCore

/// The clock and assertion operations are injectable so expiry never requires real sleep in tests.
@MainActor
final class KeepAwakeAssertion {
    private let now: () -> Date
    private let acquire: () -> IOPMAssertionID?
    private let release: (IOPMAssertionID) -> IOReturn
    private(set) var id: IOPMAssertionID?
    private(set) var deadline: Date?

    init(now: @escaping () -> Date, acquire: @escaping () -> IOPMAssertionID?, release: @escaping (IOPMAssertionID) -> IOReturn) {
        self.now = now
        self.acquire = acquire
        self.release = release
    }

    var isOn: Bool { id != nil }
    @discardableResult func start(minutes: Int) -> Bool {
        if id == nil { id = acquire() }
        guard id != nil else { return false }
        deadline = minutes > 0 ? now().addingTimeInterval(Double(minutes) * 60) : nil
        return true
    }
    @discardableResult func stop() -> Bool {
        if let id, release(id) != kIOReturnSuccess { return false }
        id = nil
        deadline = nil
        return true
    }
    @discardableResult func expire() -> Bool {
        guard let deadline, now() >= deadline else { return false }
        return stop()
    }
}

/// Preserves the distinction between an absent Finder preference and an explicit Boolean.
struct FinderDesktopRecovery {
    let defaults: UserDefaults
    private let key = "M6FinderCreateDesktopRecovery"

    func toggle(current: Bool?, write: (Bool?) -> Bool) -> Bool {
        if current == false {
            let original = defaults.string(forKey: key)
            let restored: Bool? = original == "absent" ? nil : original != "false"
            guard write(restored) else { return false }
            defaults.removeObject(forKey: key)
            if !defaults.synchronize() {
                if let original { defaults.set(original, forKey: key) }
                return false
            }
            return true
        }
        if defaults.string(forKey: key) == nil {
            defaults.set(current.map { $0 ? "true" : "false" } ?? "absent", forKey: key)
        }
        guard defaults.synchronize() else { return false }
        return write(false)
    }
}

struct QuickControlCommandResult: Sendable {
    var succeeded: Bool
    var output: String
}

@MainActor @Observable
public final class QuickControlsService {
    public private(set) var states: [QuickControlState] = []
    @ObservationIgnored private var settings = AppSettings()
    @ObservationIgnored private let privacy: PrivacyMonitor
    @ObservationIgnored private let activityAPI: ActivityAPIService
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let awake: KeepAwakeAssertion
    @ObservationIgnored private var expiryTimer: Timer?
    @ObservationIgnored private var expiryReleaseFailed = false
    @ObservationIgnored private var failures: [QuickControl: QuickControlState.Availability] = [:]
    @ObservationIgnored private var inFlight: Set<QuickControl> = []
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var errorTimers: [QuickControl: Task<Void, Never>] = [:]
    public private(set) var lastError: [QuickControl: String] = [:]
    @ObservationIgnored private var sample = false

    public convenience init(privacy: PrivacyMonitor, activityAPI: ActivityAPIService) {
        self.init(privacy: privacy, activityAPI: activityAPI, now: Date.init, acquire: {
            var id: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(kIOPMAssertPreventUserIdleDisplaySleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn), "NotchIsland Keep Awake" as CFString, &id)
            return result == kIOReturnSuccess ? id : nil
        }, release: { IOPMAssertionRelease($0) })
    }

    init(privacy: PrivacyMonitor, activityAPI: ActivityAPIService, now: @escaping () -> Date,
         acquire: @escaping () -> IOPMAssertionID?, release: @escaping (IOPMAssertionID) -> IOReturn, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.privacy = privacy
        self.activityAPI = activityAPI
        self.now = now
        awake = KeepAwakeAssertion(now: now, acquire: acquire, release: release)
    }

    public func applySettings(_ settings: AppSettings) {
        if self.settings.focusShortcutName != settings.focusShortcutName { failures[.focus] = nil }
        self.settings = settings
        refresh()
    }

    static func shortcutArguments(_ name: String) -> [String] { ["run", name] }

    private static let finderDomain = "com.apple.finder" as CFString
    private static let desktopKey = "CreateDesktop" as CFString

    private static func desktopPreference() -> Bool? {
        CFPreferencesCopyValue(desktopKey, finderDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost) as? Bool
    }

    static func focusAvailability(shortcut: String?, authorization: INFocusStatusAuthorizationStatus) -> QuickControlState.Availability {
        guard let shortcut, !shortcut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .needsSetup("Choose a Focus shortcut in Settings")
        }
        switch authorization {
        case .denied, .restricted: return .needsPermission("Allow NotchIsland to read Focus status")
        default: return .available
        }
    }

    private var awakeDetail: String {
        awake.deadline.map { "Until " + $0.formatted(date: .omitted, time: .shortened) } ?? "Until off"
    }

    private var microphoneState: QuickControlState {
        .init(control: .muteMicrophone, isOn: privacy.usage.microphoneMuted,
              availability: privacy.canMuteMicrophone ? .available : .unavailable("Input mute unavailable"),
              lastError: lastError[.muteMicrophone])
    }

    public func refreshMicrophone() {
        guard !sample else { return }
        let state = microphoneState
        if let index = states.firstIndex(where: { $0.control == .muteMicrophone }), states[index] != state {
            states[index] = state
        }
    }

    public func refresh() {
        if !expiryReleaseFailed, let deadline = awake.deadline, now() >= deadline {
            if awake.expire() { clearAwakeActivity() }
            else { expiryReleaseFailed = true; recordError(.keepAwake, "Could not release Keep Awake") }
        }
        let focus = INFocusStatusCenter.default
        let focusAvailability = Self.focusAvailability(shortcut: settings.focusShortcutName, authorization: focus.authorizationStatus)
        let interface = CWWiFiClient.shared().interface()
        let appearance = NSApp?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
        let dark = appearance.map { $0 == .darkAqua } ?? (UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark")
        let actual: [QuickControlState] = [
            .init(control: .focus, isOn: focus.authorizationStatus == .authorized && (focus.focusStatus.isFocused ?? false),
                  availability: focusAvailability == .available ? failures[.focus] ?? .available : focusAvailability),
            .init(control: .keepAwake, isOn: awake.isOn, availability: failures[.keepAwake] ?? .available,
                  detail: awake.isOn ? awakeDetail : nil),
            microphoneState,
            .init(control: .darkMode, isOn: dark, availability: failures[.darkMode] ?? .available),
            .init(control: .wifi, isOn: interface?.powerOn() ?? false,
                  availability: interface == nil ? .unavailable("No Wi-Fi interface") : failures[.wifi] ?? .available),
            .init(control: .hideDesktopIcons, isOn: Self.desktopPreference() == false,
                  availability: failures[.hideDesktopIcons] ?? .available),
            .init(control: .lockScreen, isOn: false, availability: failures[.lockScreen] ?? .available)
        ]
        let ordered = settings.quickControls.compactMap { control in
            actual.first { $0.control == control }.map { state in
                var state = state
                state.lastError = lastError[control]
                return state
            }
        }
        let displayed = sample ? sampleStates : ordered
        if states != displayed { states = displayed }
    }

    private var sampleStates: [QuickControlState] {
        settings.quickControls.map { control in
            switch control {
            case .focus: .init(control: control, isOn: false, availability: .needsSetup("Choose a Focus shortcut in Settings"))
            case .keepAwake: .init(control: control, isOn: true, detail: "Until 3:40 PM")
            case .muteMicrophone: .init(control: control, isOn: false)
            case .darkMode: .init(control: control, isOn: true)
            case .wifi: .init(control: control, isOn: true)
            default: .init(control: control, isOn: false)
            }
        }
    }

    public func injectSample(_ enabled: Bool = true) {
        sample = enabled
        refresh()
    }

    public func toggle(_ control: QuickControl) async {
        guard !sample, inFlight.insert(control).inserted else { return }
        defer { inFlight.remove(control); refresh() }
        failures[control] = nil
        clearError(control)
        switch control {
        case .focus:
            guard let name = settings.focusShortcutName, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            let center = INFocusStatusCenter.default
            if center.authorizationStatus == .notDetermined {
                guard Bundle.main.object(forInfoDictionaryKey: "NSFocusStatusUsageDescription") != nil else {
                    failures[control] = .needsPermission("Focus status requires the app bundle")
                    return
                }
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    center.requestAuthorization { _ in continuation.resume() }
                }
            }
            guard center.authorizationStatus == .authorized else { return }
            let result = await Self.run("/usr/bin/shortcuts", Self.shortcutArguments(name))
            if !result.succeeded { recordError(control, "Could not run the Focus shortcut") }
        case .keepAwake:
            if awake.isOn { stopKeepAwake() } else { startKeepAwake(minutes: settings.keepAwakeDefaultMinutes) }
        case .muteMicrophone:
            if !privacy.setMicrophoneMuted(!privacy.usage.microphoneMuted) {
                recordError(control, "Could not change input mute")
            }
        case .darkMode:
            var error: NSDictionary?
            let script = NSAppleScript(source: "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode")
            _ = script?.executeAndReturnError(&error)
            if let error {
                if error[NSAppleScript.errorNumber] as? Int == -1743 {
                    failures[control] = .needsPermission("Allow NotchIsland to control System Events")
                } else { recordError(control, "Could not change appearance") }
            } else if script == nil { recordError(control, "Could not change appearance") }
        case .wifi:
            guard let interface = CWWiFiClient.shared().interface() else { return }
            do { try interface.setPower(!interface.powerOn()) }
            catch { recordError(control, "Could not change Wi-Fi power") }
        case .hideDesktopIcons:
            let recovery = FinderDesktopRecovery(defaults: defaults)
            let saved = recovery.toggle(current: Self.desktopPreference()) { value in
                CFPreferencesSetAppValue(Self.desktopKey, value.map { $0 ? kCFBooleanTrue : kCFBooleanFalse } ?? nil, Self.finderDomain)
                return CFPreferencesAppSynchronize(Self.finderDomain) && Self.desktopPreference() == value
            }
            guard saved else {
                recordError(control, "Could not save Finder preferences")
                return
            }
            let result = await Self.run("/usr/bin/killall", ["Finder"])
            if !result.succeeded { recordError(control, "Could not relaunch Finder") }
        case .lockScreen:
            if !Self.lockImmediately() {
                let result = await Self.run("/usr/bin/pmset", ["displaysleepnow"])
                if !result.succeeded { recordError(control, "Could not lock screen") }
            }
        }
    }

    public func startKeepAwake(minutes: Int) {
        guard !sample else { return }
        failures[.keepAwake] = nil
        clearError(.keepAwake)
        expiryReleaseFailed = false
        if awake.start(minutes: max(0, minutes)) {
            activityAPI.postInternal(.init(id: "keep-awake", title: "Keep Awake", subtitle: awakeDetail, symbol: "cup.and.saucer.fill"))
            scheduleExpiry()
        } else { recordError(.keepAwake, "Could not prevent display sleep") }
        refresh()
    }

    public func stopKeepAwake() {
        guard !sample else { return }
        releaseKeepAwake()
    }

    private func releaseKeepAwake() {
        expiryTimer?.invalidate()
        expiryTimer = nil
        if awake.stop() {
            expiryReleaseFailed = false
            clearError(.keepAwake)
            clearAwakeActivity()
        }
        else { expiryReleaseFailed = true; recordError(.keepAwake, "Could not release Keep Awake") }
        refreshStatesAfterRelease()
    }

    private func refreshStatesAfterRelease() {
        // Refresh without immediately retrying an expired assertion after a failed release.
        if let index = states.firstIndex(where: { $0.control == .keepAwake }) {
            states[index].isOn = awake.isOn
            states[index].detail = awake.isOn ? awakeDetail : nil
            states[index].lastError = lastError[.keepAwake]
        }
    }

    private func clearAwakeActivity() {
        expiryTimer?.invalidate()
        expiryTimer = nil
        activityAPI.removeInternal(id: "keep-awake")
    }

    private func scheduleExpiry() {
        expiryTimer?.invalidate()
        expiryTimer = nil
        guard let deadline = awake.deadline else { return }
        let timer = Timer(timeInterval: max(0.01, deadline.timeIntervalSince(now())), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refresh()
                if self.awake.isOn, let deadline = self.awake.deadline, deadline > self.now() { self.scheduleExpiry() }
            }
        }
        timer.tolerance = 0.1
        expiryTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    public func stop() { releaseKeepAwake() }

    private func clearError(_ control: QuickControl) {
        errorTimers.removeValue(forKey: control)?.cancel()
        lastError[control] = nil
    }

    private func recordError(_ control: QuickControl, _ message: String) {
        clearError(control)
        lastError[control] = message
        errorTimers[control] = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard let self else { return }
            self.lastError[control] = nil
            self.errorTimers[control] = nil
            if let index = self.states.firstIndex(where: { $0.control == control }) {
                self.states[index].lastError = nil
            }
        }
    }

    public func availableShortcuts() async -> [String] {
        let result = await Self.run("/usr/bin/shortcuts", ["list"])
        return result.succeeded ? result.output.split(whereSeparator: \.isNewline).map(String.init) : []
    }

    nonisolated private static func run(_ path: String, _ arguments: [String]) async -> QuickControlCommandResult {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                return QuickControlCommandResult(succeeded: process.terminationStatus == 0, output: String(decoding: data, as: UTF8.self))
            } catch { return QuickControlCommandResult(succeeded: false, output: "") }
        }.value
    }

    private static func lockImmediately() -> Bool {
        guard let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/A/login", RTLD_LAZY) else { return false }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, "SACLockScreenImmediate") else { return false }
        typealias Lock = @convention(c) () -> Void
        unsafeBitCast(symbol, to: Lock.self)()
        return true
    }
}
