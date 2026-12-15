import AppKit
import ApplicationServices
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
    private(set) var startedAt: Date?

    init(now: @escaping () -> Date, acquire: @escaping () -> IOPMAssertionID?, release: @escaping (IOPMAssertionID) -> IOReturn) {
        self.now = now
        self.acquire = acquire
        self.release = release
    }

    var isOn: Bool { id != nil }
    @discardableResult func start(minutes: Int) -> Bool {
        if id == nil { id = acquire() }
        guard id != nil else { return false }
        startedAt = now()
        deadline = minutes > 0 ? now().addingTimeInterval(Double(minutes) * 60) : nil
        return true
    }
    @discardableResult func stop() -> Bool {
        if let id, release(id) != kIOReturnSuccess { return false }
        id = nil
        deadline = nil
        startedAt = nil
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
    public private(set) var isFocusActive = false
    public private(set) var states: [QuickControlState] = []
    @ObservationIgnored private var settings = AppSettings()
    @ObservationIgnored private let privacy: PrivacyMonitor
    @ObservationIgnored private let activityAPI: ActivityAPIService
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let awake: KeepAwakeAssertion
    @ObservationIgnored private var expiryTimer: Timer?
    @ObservationIgnored private var releaseRetryAt: Date?
    @ObservationIgnored private var releaseRetryCount = 0
    @ObservationIgnored private var permissionCheck: Task<Void, Never>?
    @ObservationIgnored private let readFocus: () -> Bool
    @ObservationIgnored private let automationAllowed: @Sendable () -> Bool
    @ObservationIgnored private let toggleAppearance: () async -> Int?
    @ObservationIgnored private let openPermissionSettings: (QuickControl) -> Void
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
         acquire: @escaping () -> IOPMAssertionID?, release: @escaping (IOPMAssertionID) -> IOReturn, defaults: UserDefaults = .standard,
         automationAllowed: (@Sendable () -> Bool)? = nil, toggleAppearance: (() async -> Int?)? = nil,
         openPermissionSettings: ((QuickControl) -> Void)? = nil,
         themeCenter: NotificationCenter = DistributedNotificationCenter.default(),
         readFocus: @escaping () -> Bool = {
             let center = INFocusStatusCenter.default
             return center.authorizationStatus == .authorized && center.focusStatus.isFocused == true
         }) {
        self.readFocus = readFocus
        self.themeCenter = themeCenter
        self.defaults = defaults
        self.privacy = privacy
        self.activityAPI = activityAPI
        self.now = now
        awake = KeepAwakeAssertion(now: now, acquire: acquire, release: release)
        self.automationAllowed = automationAllowed ?? Self.hasAutomationPermission
        self.toggleAppearance = toggleAppearance ?? Self.changeAppearance
        self.openPermissionSettings = openPermissionSettings ?? Self.showPermissionSettings
    }

    public func startObservingAppearance() {
        guard themeObserver == nil else { return }
        // Appearance can change from Control Center, System Settings, Auto (sunset) or our own toggle.
        themeObserver = themeCenter.addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
    }

    @ObservationIgnored private let themeCenter: NotificationCenter
    @ObservationIgnored private var themeObserver: NSObjectProtocol?
    @ObservationIgnored private var pendingAppearance: (dark: Bool, until: Date)?

    public func applySettings(_ settings: AppSettings) {
        let previous = self.settings
        if previous.focusShortcutName != settings.focusShortcutName { failures[.focus] = nil }
        self.settings = settings
        // A full refresh reads Focus, Wi-Fi, appearance and Finder's prefs (~4 ms): only when something it shows
        // changed, not on every unrelated Settings click (0.8.0 performance pass).
        guard previous.quickControls != settings.quickControls || previous.focusShortcutName != settings.focusShortcutName
                || previous.keepAwakeDefaultMinutes != settings.keepAwakeDefaultMinutes || states.isEmpty else { return }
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
        .init(control: .muteMicrophone, isOn: privacy.microphoneMuteState == .muted,
              availability: privacy.microphoneMuteState == .unknown ? .unavailable("Mute state unavailable") :
                  (privacy.canMuteMicrophone ? .available : .unavailable("Input mute unavailable")),
              lastError: lastError[.muteMicrophone], isLive: privacy.usage.microphoneOn)
    }

    public func refreshMicrophone() {
        guard !sample else { return }
        let state = microphoneState
        if let index = states.firstIndex(where: { $0.control == .muteMicrophone }), states[index] != state {
            states[index] = state
        }
    }

    public func refreshFocusStatus() {
        let active = !sample && readFocus()
        if isFocusActive != active { isFocusActive = active }
    }

    public func refresh() {
        refreshFocusStatus()
        if let releaseAt = releaseRetryAt ?? awake.deadline, now() >= releaseAt {
            releaseKeepAwake()
        }
        if sample {
            let displayed = sampleStates
            if states != displayed { states = displayed }
            return
        }
        recheckAutomationPermission()
        let focus = INFocusStatusCenter.default
        if focus.authorizationStatus == .authorized, case .needsPermission = failures[.focus] {
            failures[.focus] = nil
        }
        let focusAvailability = Self.focusAvailability(shortcut: settings.focusShortcutName, authorization: focus.authorizationStatus)
        let interface = CWWiFiClient.shared().interface()
        var dark = Self.systemIsDark()
        if let pending = pendingAppearance {
            if dark == pending.dark || now() > pending.until { pendingAppearance = nil } else { dark = pending.dark }
        }
        let actual: [QuickControlState] = [
            .init(control: .focus, isOn: isFocusActive,
                  availability: focusAvailability == .available ? failures[.focus] ?? .available : focusAvailability),
            .init(control: .keepAwake, isOn: awake.isOn, availability: failures[.keepAwake] ?? .available,
                  detail: awake.isOn ? awakeDetail : nil, startedAt: awake.startedAt, endsAt: awake.deadline),
            microphoneState,
            .init(control: .darkMode, isOn: dark, availability: failures[.darkMode] ?? .available),
            .init(control: .wifi, isOn: interface?.powerOn() ?? false,
                  availability: interface == nil ? .unavailable("No Wi-Fi interface") : failures[.wifi] ?? .available),
            .init(control: .hideDesktopIcons, isOn: Self.desktopPreference() == false,
                  availability: failures[.hideDesktopIcons] ?? .available),
            .init(control: .lockScreen, isOn: false, availability: failures[.lockScreen] ?? .available),
            .init(control: .cameraNotes, isOn: false)
        ]
        let ordered = settings.quickControls.compactMap { control in
            actual.first { $0.control == control }.map { state in
                var state = state
                state.lastError = lastError[control]
                return state
            }
        }
        if states != ordered { states = ordered }
    }

    private var sampleStates: [QuickControlState] {
        settings.quickControls.map { control in
            switch control {
            case .focus: .init(control: control, isOn: false, availability: .needsSetup("Choose a Focus shortcut in Settings"))
            case .keepAwake: .init(control: control, isOn: true, detail: "Until 3:40 PM",
                                   startedAt: now().addingTimeInterval(-18 * 60), endsAt: now().addingTimeInterval(42 * 60))
            case .muteMicrophone: .init(control: control, isOn: false, isLive: true)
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
        let retryingPermission: Bool
        if case .needsPermission = states.first(where: { $0.control == control })?.availability {
            retryingPermission = true
        } else { retryingPermission = false }
        defer {
            inFlight.remove(control)
            refresh()
            if retryingPermission, case .needsPermission = states.first(where: { $0.control == control })?.availability {
                openPermissionSettings(control)
            }
        }
        if control == .darkMode {
            permissionCheck?.cancel()
            permissionCheck = nil
        }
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
            guard privacy.microphoneMuteState != .unknown else { return }
            if !privacy.setMicrophoneMuted(!privacy.microphoneMuted) {
                recordError(control, "Could not change input mute")
            }
        case .darkMode:
            let wasDark = states.first { $0.control == .darkMode }?.isOn
            if let error = await toggleAppearance() {
                if error == -1743 {
                    failures[control] = .needsPermission("Allow NotchIsland to control System Events")
                } else { recordError(control, "Could not change appearance") }
            } else if let wasDark {
                // Show the new state at once; the theme notification confirms it a moment later.
                pendingAppearance = (dark: !wasDark, until: now().addingTimeInterval(2))
            }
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
        case .cameraNotes: break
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
        releaseRetryAt = nil
        releaseRetryCount = 0
        if awake.start(minutes: max(0, minutes)) {
            activityAPI.postInternal(.init(id: "keep-awake", title: "Keep Awake", subtitle: awakeDetail, symbol: "cup.and.saucer.fill",
                                           endsAt: awake.deadline))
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
            releaseRetryAt = nil
            releaseRetryCount = 0
            clearError(.keepAwake)
            clearAwakeActivity()
        } else {
            let delays: [TimeInterval] = [1, 5, 30, 60]
            releaseRetryAt = now().addingTimeInterval(delays[releaseRetryCount])
            releaseRetryCount = min(releaseRetryCount + 1, delays.count - 1)
            clearError(.keepAwake)
            lastError[.keepAwake] = "Could not release Keep Awake"
            scheduleExpiry()
        }
        refreshStatesAfterRelease()
    }

    private func refreshStatesAfterRelease() {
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
        guard let deadline = releaseRetryAt ?? awake.deadline else { return }
        let timer = Timer(timeInterval: max(0.01, deadline.timeIntervalSince(now())), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refresh()
                if self.awake.isOn, let deadline = self.releaseRetryAt ?? self.awake.deadline,
                   deadline > self.now() { self.scheduleExpiry() }
            }
        }
        timer.tolerance = 0.1
        expiryTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func stopObserving() {
        if let themeObserver { themeCenter.removeObserver(themeObserver) }
        themeObserver = nil
        for task in errorTimers.values { task.cancel() }
        errorTimers.removeAll()
        permissionCheck?.cancel()
        permissionCheck = nil
    }

    isolated deinit {
        stopObserving()
        expiryTimer?.invalidate()
        awake.stop()
    }

    public func stop() {
        stopObserving()
        releaseKeepAwake()
    }

    private func recheckAutomationPermission() {
        guard case .needsPermission = failures[.darkMode], permissionCheck == nil,
              !inFlight.contains(.darkMode) else { return }
        let check = automationAllowed
        permissionCheck = Task { [weak self] in
            let allowed = await Task.detached { check() }.value
            guard !Task.isCancelled, let self else { return }
            self.permissionCheck = nil
            if allowed {
                self.failures[.darkMode] = nil
                self.refresh()
            }
        }
    }

    nonisolated private static func hasAutomationPermission() -> Bool {
        let target = NSAppleEventDescriptor(bundleIdentifier: "com.apple.systemevents")
        guard let descriptor = target.aeDesc else { return false }
        return AEDeterminePermissionToAutomateTarget(descriptor, AEEventClass(typeWildCard),
            AEEventID(typeWildCard), false) == noErr
    }

    /// The live system appearance. `NSApp.effectiveAppearance` lags behind a change we just made (it updates
    /// only after the app processes the theme notification), which showed the old state after a tap.
    static func systemIsDark() -> Bool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        let style = CFPreferencesCopyAppValue("AppleInterfaceStyle" as CFString, kCFPreferencesAnyApplication) as? String
        return style == "Dark"
    }

    /// Asks System Events in a child process, off the main thread and given up after 5 s, so a slow or hung
    /// System Events can't freeze the island (Codex 0.9.0 sweep #11). nil on success, else the AppleScript error.
    nonisolated private static func changeAppearance() async -> Int? {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to not dark mode"]
            let errors = Pipe()
            process.standardOutput = FileHandle.nullDevice
            process.standardError = errors
            do { try process.run() } catch { return -1 }
            let deadline = DispatchTime.now() + 5
            let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: deadline, execute: watchdog)
            let data = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            watchdog.cancel()
            guard process.terminationStatus != 0 else { return nil }
            // osascript reports e.g. "execution error: Not authorized to send Apple events to System Events. (-1743)"
            let text = String(decoding: data, as: UTF8.self)
            if let open = text.lastIndex(of: "("), let close = text.lastIndex(of: ")"), open < close,
               let code = Int(text[text.index(after: open)..<close]) { return code }
            return -1
        }.value
    }

    private static func showPermissionSettings(_ control: QuickControl) {
        let destination = control == .focus
            ? "x-apple.systempreferences:com.apple.Focus-Settings.extension"
            : "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation"
        if let url = URL(string: destination) { NSWorkspace.shared.open(url) }
    }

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

    /// 0.10.0: runs one of the pinned Shortcuts tiles. False if the shortcut is missing or failed.
    public func runShortcut(_ name: String) async -> Bool {
        guard !sample else { return true }
        return await Self.run("/usr/bin/shortcuts", Self.shortcutArguments(name)).succeeded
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
