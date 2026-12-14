import AppKit
import ApplicationServices
import IslandCore

/// Prototype: notices macOS notification banners as they appear and reports each one once, so the island can show it
/// too. It reads the banner through Accessibility (the permission the island already has): the app name, title and
/// body the banner itself shows, nothing from the notification database, and nothing is stored.
///
/// Cost: an Accessibility observer on the Notification Center process wakes it when a banner window appears; a light
/// check every 3 s backs that up (macOS doesn't always send the event). Off unless Settings turns it on.
@MainActor
public final class NotificationMirrorWatcher {
    private let stream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { stream.stream }

    /// Settings → apps to repeat (empty = all).
    public var apps: [String] = []
    /// Settings → close the macOS banner once the island has it (it stays in Notification Center). Never for calls.
    public var hidesBanners = false
    /// Debug: banners closed since launch, and the action names the last one offered (names only, no content).
    public private(set) var closedCount = 0
    public private(set) var lastBannerActions: [String] = []
    public private(set) var lastCloseMicroseconds = 0
    /// Debug: why the last close was skipped (no content).
    public private(set) var lastCloseSkip = ""
    public private(set) var lastChildError = 0

    private let isTrusted: () -> Bool
    private let notificationCenterPID: () -> pid_t?
    private var observer: AXObserver?
    private var observedPID: pid_t = 0
    private var poll: Timer?
    private var followUp: Task<Void, Never>?
    private(set) var pendingScan: Task<Void, Never>?
    /// Banners already reported (by Accessibility id), so a banner that stays on screen is shown once.
    private var seen: [String] = []
    // macOS can expose a banner before its text and controls arrive. Retry only the incomplete banners.
    private var retryUntil: [String: TimeInterval] = [:]
    /// The live banner elements, so the island's buttons can press the real ones.
    private var elements: [String: AXUIElement] = [:]
    /// Each live item's subrole: only temporary banners are ever closed, never alerts (calls, alarms) that wait for
    /// an answer (Codex review r2 #1).
    private var subroles: [String: String] = [:]
    /// One close at a time, so a burst of banners can't stack Accessibility calls on the UI thread (r2 #5).
    private var closeQueue: Task<Void, Never>?
    private var seeded = false
    public private(set) var lastScanMicroseconds = 0
    public private(set) var lastFound = 0
    /// How many banners were repeated since launch (debug; no content kept).
    public private(set) var reportedCount = 0
    /// Debug: Accessibility events received, and the last few distinct shapes of Notification Center's windows
    /// (roles, subroles and ids only — never any text), to see where a banner lives when one is missed.
    public private(set) var eventCount = 0
    public private(set) var shapes: [String] = []
    public var tracing = false

    public convenience init() {
        self.init(isTrusted: { AXIsProcessTrusted() }, notificationCenterPID: {
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first?.processIdentifier
        })
    }

    init(isTrusted: @escaping () -> Bool, notificationCenterPID: @escaping () -> pid_t?) {
        self.isTrusted = isTrusted
        self.notificationCenterPID = notificationCenterPID
    }

    public var isRunning: Bool { poll != nil }

    public func start() {
        guard poll == nil, isTrusted() else { return }
        seeded = false
        retryUntil.removeAll()
        if let pid = notificationCenterPID() { attach(to: pid) }
        // The AX events catch almost every banner; this is the fallback. Every 3 s (was 1.5) with a loose
        // tolerance still lands inside a banner's ~5 s on screen, at half the wakeups for both this app and
        // Notification Center (0.8.0 battery pass).
        let poll = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.queueScan() }
        }
        poll.tolerance = 0.75
        RunLoop.main.add(poll, forMode: .common)
        self.poll = poll
        queueScan()
    }

    public func stop() {
        poll?.invalidate(); poll = nil
        pendingScan?.cancel()
        pendingScan = nil
        followUp?.cancel()
        followUp = nil
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode) }
        observer = nil; observedPID = 0
        elements.removeAll()
        retryUntil.removeAll()
    }

    // MARK: Actions from the island

    /// Opens the notification the way clicking the macOS banner does.
    public func open(_ note: MirroredNotification) {
        guard let element = elements[note.id] else { activateApp(note); return }
        if let show = Self.actionNames(element).first(where: { MirroredNotificationParser.actionName($0) == "Show" }) {
            if AXUIElementPerformAction(element, show as CFString) == .success { return }
        }
        if AXUIElementPerformAction(element, kAXPressAction as CFString) != .success { activateApp(note) }
    }

    /// Presses one of the banner's own buttons (a call's Accept or Decline). Returns false if the banner is gone.
    @discardableResult
    public func perform(_ action: String, on note: MirroredNotification) -> Bool {
        guard let element = elements[note.id] else { return false }
        if Self.actionNames(element).contains(action) {
            return AXUIElementPerformAction(element, action as CFString) == .success
        }
        // Calls may draw Accept / Decline as buttons inside the banner instead of actions on it.
        for button in Self.descendants(of: element, role: kAXButtonRole as String, depth: 6)
        where Self.label(of: button) == MirroredNotificationParser.actionName(action) {
            return AXUIElementPerformAction(button, kAXPressAction as CFString) == .success
        }
        return false
    }

    /// Closes the macOS banner of a notification the island is showing (Settings → Hide the macOS banner).
    /// Only with positive evidence that it's safe (Codex review r1 #1, r2 #1): the item is a temporary banner (calls
    /// and alarms are persistent alerts), every Accessibility read succeeds, and two reads 0.6 s apart show no
    /// Accept, Answer or Decline. `isShown` must still be true when it closes, so a notification hidden behind the
    /// drop grid or gone from the island keeps its banner (r2 #2). macOS keeps it in Notification Center.
    public func closeBannerWhenSafe(_ note: MirroredNotification, isShown: @escaping @MainActor () -> Bool) {
        guard hidesBanners, !note.isCall else { lastCloseSkip = "call or off"; return }
        guard elements[note.id] != nil else { lastCloseSkip = "no element"; return }
        lastCloseSkip = "waiting"
        let previous = closeQueue
        closeQueue = Task { @MainActor [weak self] in
            await previous?.value
            for _ in 0..<2 {
                try? await Task.sleep(for: .milliseconds(600))
                guard let self else { return }
                guard self.hidesBanners, self.isRunning else { self.lastCloseSkip = "off"; return }
                guard isShown() else { self.lastCloseSkip = "not shown"; return }
                guard let element = self.elements[note.id] else { self.lastCloseSkip = "gone"; return }
                guard await self.bannerLooksSafe(element, id: note.id) else { return }
            }
            guard let self, let element = self.elements[note.id], isShown() else { return }
            let started = DispatchTime.now().uptimeNanoseconds
            if let close = Self.actionNames(element).first(where: { MirroredNotificationParser.isClose($0) }),
               AXUIElementPerformAction(element, close as CFString) == .success {
                self.closedCount += 1
            }
            self.lastCloseMicroseconds = Int((DispatchTime.now().uptimeNanoseconds - started) / 1000)
        }
    }

    /// Debug: whether the island said it showed the last notification.
    public func noteIslandAnswer(_ shown: Bool) { if !shown { lastCloseSkip = "island didn't show it" } }

    private func bannerLooksSafe(_ element: AXUIElement, id: String) async -> Bool {
        guard subroles[id]?.hasPrefix("AXNotificationCenterBanner") == true else { lastCloseSkip = "not a banner"; return false }
        let box = AXBox(element)
        let check = await Self.onWorker { () -> SafetyCheck in
            let element = box.element
            AXUIElementSetMessagingTimeout(element, 0.25)
            var raw: CFArray?
            guard AXUIElementCopyActionNames(element, &raw) == .success, let names = raw as? [String] else {
                return SafetyCheck(skip: "actions unreadable")
            }
            var error = 0
            guard let buttons = Self.strictDescendants(of: element, role: kAXButtonRole as String, depth: 6, error: &error) else {
                return SafetyCheck(skip: "children unreadable", actions: names, childError: error)
            }
            let labels = names + buttons.compactMap { Self.label(of: $0) }
            return SafetyCheck(skip: "", actions: names,
                               safe: !labels.contains { MirroredNotificationParser.isAccept($0) || MirroredNotificationParser.isDecline($0) })
        }
        if !check.actions.isEmpty { lastBannerActions = check.actions.map(MirroredNotificationParser.actionName) }
        if check.childError != 0 { lastChildError = check.childError }
        lastCloseSkip = check.skip
        return check.safe
    }

    // MARK: Worker

    /// Accessibility calls into Notification Center are synchronous IPC; a slow or stuck Notification Center used to
    /// stall the island's own UI. They run one at a time on this queue, with an overall budget per scan (Codex 0.9.0
    /// sweep #7). AXUIElement is a thread-safe CF type, carried across in a box.
    nonisolated private static let worker = DispatchQueue(label: "NotificationMirrorWatcher.ax", qos: .userInitiated)
    nonisolated private static let scanBudget: UInt64 = 400_000_000   // 0.4 s per scan, then the rest waits for the next
    private struct AXBox: @unchecked Sendable {
        let element: AXUIElement
        init(_ element: AXUIElement) { self.element = element }
    }
    private struct SafetyCheck: Sendable {
        var skip: String
        var actions: [String] = []
        var childError = 0
        var safe = false
    }
    private struct ScanResult: @unchecked Sendable {
        var found: [(String, AXUIElement)] = []
        var subroles: [String: String] = [:]
        var notes: [String: MirroredNotification] = [:]
        var read: Set<String> = []
        var shape: [String]? = nil
    }
    nonisolated private static func onWorker<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            worker.async { continuation.resume(returning: work()) }
        }
    }

    /// Like `descendants`, but nil if any read fails, so a timed-out read never counts as "no buttons".
    nonisolated private static func strictDescendants(of element: AXUIElement, role: String, depth: Int,
                                                      error: inout Int) -> [AXUIElement]? {
        guard depth > 0 else { return [] }
        var value: AnyObject?
        let result = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
        if result == .noValue || result == .attributeUnsupported { return [] }
        guard result == .success else { error = Int(result.rawValue); return nil }
        var out: [AXUIElement] = []
        for child in (value as? [AXUIElement]) ?? [] {
            if (attribute(child, kAXRoleAttribute) as? String) == role { out.append(child) }
            guard let more = strictDescendants(of: child, role: role, depth: depth - 1, error: &error) else { return nil }
            out += more
        }
        return out
    }

    private func activateApp(_ note: MirroredNotification) {
        let app = NSWorkspace.shared.runningApplications.first {
            note.matchesSource(name: $0.localizedName, bundleIdentifier: $0.bundleIdentifier)
        }
        app?.activate()
    }

    // MARK: Watching

    private func attach(to pid: pid_t) {
        guard pid != observedPID else { return }
        if let observer { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode) }
        observer = nil
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let watcher = Unmanaged<NotificationMirrorWatcher>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { watcher.eventCount += 1; watcher.queueScan() }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        let app = AXUIElementCreateApplication(pid)
        let me = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXLayoutChangedNotification] {
            AXObserverAddNotification(created, app, name as CFString, me)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
        observedPID = pid
    }

    /// Several events arrive for one banner: scan once, a moment later, when its texts are filled in.
    private var scanning = false
    private var rescan = false
    private func queueScan() {
        guard isRunning else { return }
        guard pendingScan == nil else { if scanning { rescan = true }; return }
        pendingScan = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            guard !Task.isCancelled, let self else { return }
            self.scanning = true
            await self.scan()
            self.scanning = false
            self.pendingScan = nil
            if self.rescan { self.rescan = false; self.queueScan() }
        }
    }

    private func scheduleFollowUp() {
        guard followUp == nil else { return }
        followUp = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            self?.followUp = nil
            self?.queueScan()
        }
    }

    private func scan() async {
        guard isRunning, isTrusted(), let pid = notificationCenterPID() else { return }
        attach(to: pid)   // Notification Center restarts now and then
        let started = DispatchTime.now().uptimeNanoseconds
        let seenNow = Set(seen), tracing = tracing
        let result = await Self.onWorker { () -> ScanResult in
            let deadline = DispatchTime.now().uptimeNanoseconds + Self.scanBudget
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 0.25)
            var result = ScanResult()
            for window in (Self.attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] {
                // Banners live in an AXSystemDialog window too (macOS 26), so windows aren't skipped by subrole; only
                // the open panel's history list is (see collect).
                Self.collect(window, depth: 0, deadline: deadline, into: &result.found, subroles: &result.subroles)
            }
            // Only items not reported yet are read (normally none or one).
            for (id, element) in result.found where !seenNow.contains(id) && !result.read.contains(id) {
                guard DispatchTime.now().uptimeNanoseconds < deadline else { break }
                result.read.insert(id)
                if let note = Self.read(element, id: id, deadline: deadline) { result.notes[id] = note }
            }
            if tracing { result.shape = Self.shapeLines(app) }
            return result
        }
        guard isRunning else { return }
        subroles = result.subroles
        lastFound = result.found.count
        elements = Dictionary(result.found, uniquingKeysWith: { a, _ in a })
        let running = NSWorkspace.shared.runningApplications
        // An item the budget left unread counts as not filled in yet: it gets the quick second look below.
        let notes = newNotifications(ids: result.found.map(\.0), now: ProcessInfo.processInfo.systemUptime) { id in
            guard var note = result.notes[id] else { return nil }
            note.bundleID = running.first { $0.localizedName == note.app }?.bundleIdentifier
            return note
        }
        lastScanMicroseconds = Int((DispatchTime.now().uptimeNanoseconds - started) / 1000)
        // A banner seen with its text not filled in yet gets a quick second look, instead of waiting for the next
        // 3 s poll, by which time it may be gone (Codex 0.8.0 r2 #4).
        if !retryUntil.isEmpty { scheduleFollowUp() }
        if let shape = result.shape { recordShape(shape) }
        for note in notes {
            reportedCount += 1
            stream.continuation.yield(.appNotification(note))
        }
    }

    func newNotifications(ids: [String], now: TimeInterval,
                          read: (String) -> MirroredNotification?) -> [MirroredNotification] {
        let current = Set(ids)
        retryUntil = retryUntil.filter { current.contains($0.key) }
        let arrivals = current.filter { !seen.contains($0) && retryUntil[$0] == nil }
        // A burst of unseen items at once is the Notification Center list opening.
        let suppressArrivals = !seeded || arrivals.count > 3
        seeded = true
        var notes: [MirroredNotification] = []
        for id in ids where !seen.contains(id) {
            if suppressArrivals, retryUntil[id] == nil {
                seen.append(id)
                continue
            }
            let note = read(id)
            let deadline = retryUntil[id] ?? now + 3
            if now < deadline, waitsForControls(note) {
                retryUntil[id] = deadline
                continue
            }
            retryUntil[id] = nil
            seen.append(id)
            if let note, MirroredNotificationParser.allows(note, apps: apps) { notes.append(note) }
        }
        if seen.count > 200 { seen.removeFirst(seen.count - 200) }
        return notes
    }

    private func waitsForControls(_ note: MirroredNotification?) -> Bool {
        guard let note else { return true }
        let faceTime = note.matchesSource(name: "FaceTime", bundleIdentifier: "com.apple.FaceTime")
        return faceTime && (!note.isCall || !note.actions.contains(where: MirroredNotificationParser.isDecline))
    }

    /// Finds notification items, skipping the widget area (calendar, weather…) without walking into it.
    nonisolated private static func collect(_ element: AXUIElement, depth: Int, deadline: UInt64,
                                            into found: inout [(String, AXUIElement)], subroles: inout [String: String]) {
        guard depth < 12, found.count < 12, DispatchTime.now().uptimeNanoseconds < deadline else { return }
        let id = attribute(element, kAXIdentifierAttribute) as? String
        if id?.hasPrefix("widget") == true { return }
        let subrole = attribute(element, kAXSubroleAttribute) as? String
        // The open Notification Center panel lists old notifications: those aren't new arrivals.
        if MirroredNotificationParser.isHistoryList(subrole: subrole, identifier: id) { return }
        if MirroredNotificationParser.isNotificationSubrole(subrole), let subrole {
            let key = id ?? fallbackID(element)
            found.append((key, element))
            subroles[key] = subrole
            return
        }
        for child in (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            collect(child, depth: depth + 1, deadline: deadline, into: &found, subroles: &subroles)
        }
    }

    nonisolated private static func fallbackID(_ element: AXUIElement) -> String {
        "desc:" + ((attribute(element, kAXDescriptionAttribute) as? String) ?? "\(CFHash(element))")
    }

    nonisolated private static func read(_ element: AXUIElement, id: String, deadline: UInt64) -> MirroredNotification? {
        var texts: [String: String] = [:]
        for text in descendants(of: element, role: kAXStaticTextRole as String, depth: 6, deadline: deadline) {
            guard let key = attribute(text, kAXIdentifierAttribute) as? String, texts[key] == nil,
                  let value = attribute(text, kAXValueAttribute) as? String else { continue }
            texts[key] = value
        }
        var actions = actionNames(element)
        // Buttons inside the banner (a call's Accept / Decline) count as its actions too.
        for button in descendants(of: element, role: kAXButtonRole as String, depth: 6, deadline: deadline) {
            if let name = label(of: button), MirroredNotificationParser.isAccept(name) || MirroredNotificationParser.isDecline(name) {
                actions.append(name)
            }
        }
        return MirroredNotificationParser.parse(id: id, description: attribute(element, kAXDescriptionAttribute) as? String,
                                                texts: texts, actions: actions)
    }

    nonisolated private static func shapeLines(_ app: AXUIElement) -> [String] {
        var lines: [String] = []
        func walk(_ e: AXUIElement, _ depth: Int) {
            guard depth < 16, lines.count < 300 else { return }
            let role = attribute(e, kAXRoleAttribute) as? String ?? "?"
            let sub = attribute(e, kAXSubroleAttribute) as? String ?? ""
            let id = attribute(e, kAXIdentifierAttribute) as? String ?? ""
            let acts = actionNames(e).count
            lines.append(String(repeating: " ", count: depth) + "\(role) \(sub) id=\(id.prefix(48)) acts=\(acts)")
            for child in (attribute(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] { walk(child, depth + 1) }
        }
        for window in (attribute(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] { walk(window, 0) }
        return lines
    }

    private func recordShape(_ walked: [String]) {
        let lines = ["\(Date().formatted(date: .omitted, time: .standard)) events=\(eventCount)"] + walked
        let shape = lines.dropFirst().joined(separator: "\n")
        if shapes.last.map({ $0.split(separator: "\n").dropFirst().joined(separator: "\n") }) != shape {
            shapes.append(lines.joined(separator: "\n"))
            if shapes.count > 6 { shapes.removeFirst() }
        }
    }

    // MARK: Accessibility helpers

    nonisolated private static func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    nonisolated private static func actionNames(_ element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return (names as? [String]) ?? []
    }

    nonisolated private static func label(of element: AXUIElement) -> String? {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute] {
            if let s = attribute(element, name) as? String, !s.isEmpty { return s }
        }
        return nil
    }

    nonisolated private static func descendants(of element: AXUIElement, role: String, depth: Int,
                                                deadline: UInt64 = .max) -> [AXUIElement] {
        guard depth > 0, DispatchTime.now().uptimeNanoseconds < deadline else { return [] }
        var out: [AXUIElement] = []
        for child in (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
            if (attribute(child, kAXRoleAttribute) as? String) == role { out.append(child) }
            out += descendants(of: child, role: role, depth: depth - 1, deadline: deadline)
        }
        return out
    }
}
