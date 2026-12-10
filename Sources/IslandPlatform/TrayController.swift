import AppKit
import IslandCore

public enum MenuBarTabState: Equatable {
    case noAccess
    case scanning
    case items([TrayItem], tucking: Bool, dividerPlaced: Bool)
}

@MainActor public protocol TrayHost: AnyObject {
    var geometry: NotchGeometry { get }
    var presentation: IslandPresentation { get }
    func close()
    func showTransient(_ event: TransientEvent)
}

protocol TrayScanning: Sendable {
    func scanItems(dividerID: String?, tucking: Bool, geometry: NotchGeometry) async -> MenuBarService.TrayScan?
    func activate(_ id: String) async -> Bool
}
extension MenuBarService: TrayScanning {}

@MainActor protocol TrayDivider: AnyObject {
    var statusItemID: String { get }
    var isTucking: Bool { get set }
    var frame: CGRect? { get }
    var onClickWhileTucking: (() -> Void)? { get set }
    func invalidate()
}
extension TuckDivider: TrayDivider {}

/// The Menu Bar tab's model: scans status items, opens them, owns the tuck divider (M3).
@MainActor @Observable
public final class TrayController {
    public private(set) var state: MenuBarTabState = .scanning
    public private(set) var tucking: Bool
    public private(set) var dividerPlaced: Bool

    @ObservationIgnored private let service: any TrayScanning
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let trusted: () -> Bool
    @ObservationIgnored private let makeDivider: () -> any TrayDivider
    @ObservationIgnored private var divider: (any TrayDivider)?
    @ObservationIgnored private weak var island: (any TrayHost)?
    /// Icons left of the divider at the moment tucking was switched on (a fresh scan taken *before* the
    /// divider widens). While tucking, this set alone decides what is "tucked": the 10,000 pt divider's own
    /// frame is meaningless then (Codex review M3 #2).
    @ObservationIgnored private var tuckedIDs: Set<String>
    /// Discards results of scans started before a newer one or before a tuck change (review #3).
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var watchdog: Timer?
    /// From Codex's scan (review M3 #4/#7): rows we only know from a previous scan can't be opened, and
    /// partial scans are retried a few times.
    @ObservationIgnored private var retainedIDs: Set<String> = []
    @ObservationIgnored private var retries = 0
    @ObservationIgnored private var pendingOpen: Task<Void, Never>?

    public convenience init() {
        self.init(service: MenuBarService(), defaults: .standard, trusted: { AXIsProcessTrusted() }, makeDivider: { TuckDivider() })
    }

    init(service: any TrayScanning, defaults d: UserDefaults, trusted: @escaping () -> Bool,
         makeDivider: @escaping () -> any TrayDivider) {
        self.service = service
        self.defaults = d
        self.trusted = trusted
        self.makeDivider = makeDivider
        tucking = d.bool(forKey: "TuckEnabled")
        dividerPlaced = d.bool(forKey: "TuckDividerPlaced")
        tuckedIDs = Set(d.stringArray(forKey: "TuckedIDs") ?? [])
    }

    public func attach(_ island: any TrayHost) {
        self.island = island
        // Never restore a tucked bar blindly: identities can change across launches (r2 #1), and without
        // Accessibility the tray can't show what's hidden (r1 #1). Start compact, then re-tuck from a fresh scan.
        let restore = tucking && trusted()
        if tucking { defaults.set(false, forKey: "TuckEnabled"); tucking = false }
        if divider == nil { divider = makeDivider() }
        divider?.onClickWhileTucking = { [weak self] in self?.showTuckedIcons() }
        if restore {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                MainActor.assumeIsolated { _ = self?.setTucking(true) }
            }
        }
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.tucking, !self.trusted() else { return }
                self.showTuckedIcons()   // permission revoked while tucked → give the icons back
            }
        }
        watchdog?.tolerance = 2
    }

    public func detach() {
        pendingOpen?.cancel()
        watchdog?.invalidate()
        watchdog = nil
        generation += 1
        divider?.invalidate()   // all icons return when there's no island to show them
        divider = nil
        island = nil
    }

    public func displayConfigurationChanged() {
        generation += 1
        pendingOpen?.cancel()
        retries = 0
        retainedIDs = []
        state = .scanning
        if case .expanded(_, .menuBar) = island?.presentation { refresh() }
    }

    // MARK: Scanning

    /// Called when the Menu Bar tab is shown (and after actions).
    @discardableResult public func refresh() -> Task<Void, Never>? {
        guard let island else { return nil }
        guard trusted() else { generation += 1; state = .noAccess; return nil }
        if case .items = state {} else { state = .scanning }
        generation += 1
        let gen = generation
        let g = island.geometry
        let dividerID = divider?.statusItemID
        let tuckingNow = tucking
        let remembered = tuckedIDs
        let placed = dividerPlaced
        return Task { @MainActor [weak self, service] in
            // While tucking, don't let the service classify by the (meaningless) wide divider frame.
            let scan = await service.scanItems(dividerID: dividerID, tucking: false, geometry: g)
            guard !Task.isCancelled, let self, gen == self.generation, self.island?.geometry == g else { return }
            guard self.trusted() else { self.state = .noAccess; return }
            guard let scan else { self.state = .noAccess; return }
            var items = scan.items
            self.retainedIDs = scan.retainedIDs
            if !scan.invalidatedIDs.isEmpty {   // those icons are gone or changed identity: forget them
                self.tuckedIDs.subtract(scan.invalidatedIDs)
                self.defaults.set(Array(self.tuckedIDs), forKey: "TuckedIDs")
            }
            if scan.needsRetry, self.retries < 1 {   // partial scans are normal here; one retry, not a loop
                self.retries += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in MainActor.assumeIsolated { _ = self?.refresh() } }
            } else if !scan.needsRetry {
                self.retries = 0
            }
            if tuckingNow {
                items = items.map { var i = $0; if remembered.contains(i.id) { i.placement = .tucked }; return i }
                    .sorted { Self.rank($0.placement) < Self.rank($1.placement) }
            }
            self.state = .items(items, tucking: tuckingNow, dividerPlaced: placed)
        }
    }

    private static func rank(_ p: TrayPlacement) -> Int { switch p { case .hiddenByMacOS: 0; case .tucked: 1; case .visible: 2 } }

    // MARK: Actions

    /// Closes the island and opens the item's real menu once the collapse has finished, so the menu is never
    /// covered (review decision #8 / Codex review #5). Failure → a short "Couldn't open <App>" notice.
    public func open(_ id: String) {
        if retainedIDs.contains(id) {   // last-known only: can't press it yet (r2 #5: same feedback as a failure)
            let owner: String? = if case let .items(items, _, _) = state { items.first { $0.id == id }?.owner } else { nil }
            island?.showTransient(.notice(title: "Couldn't open \(owner ?? "that item")", symbol: "exclamationmark.circle"))
            refresh(); return
        }
        let owner: String? = if case let .items(items, _, _) = state { items.first { $0.id == id }?.owner } else { nil }
        island?.close()
        pendingOpen?.cancel()
        pendingOpen = Task { @MainActor [weak self, service] in
            try? await Task.sleep(for: .milliseconds(380))   // collapse spring (0.28–0.34 s) has settled
            // Reopened meanwhile (or detached)? Then the menu would open under the island: drop it (r2 #5).
            guard !Task.isCancelled, let self, let island = self.island else { return }
            if case .expanded = island.presentation { return }
            let ok = await service.activate(id)
            if !ok {
                island.showTransient(.notice(title: "Couldn't open \(owner ?? "that item")", symbol: "exclamationmark.circle"))
                self.refresh()   // the element may be stale; rescan for next time
            }
        }
    }

    @discardableResult public func setTucking(_ on: Bool) -> Task<Void, Never>? {
        guard dividerPlaced, divider != nil, on != tucking else { return nil }
        guard on else { showTuckedIcons(); return nil }
        guard trusted(), let island else { return nil }
        generation += 1
        let gen = generation
        let g = island.geometry
        let dividerID = divider?.statusItemID
        return Task { @MainActor [weak self, service] in
            // Fresh pre-tuck snapshot, so the remembered set matches the current arrangement (review #2).
            // Only a complete inventory with the divider located may start tucking (Codex review M3 #7).
            let scan = await service.scanItems(dividerID: dividerID, tucking: false, geometry: g)
            guard !Task.isCancelled, let self, gen == self.generation, self.island?.geometry == g else { return }
            guard self.trusted() else { self.state = .noAccess; return }
            // Strict `canTuck` needs a *complete* inventory, which this Mac never produces: dozens of background
            // agents time out on AX and almost certainly own no status items (live check 2026-11-27:
            // items=24, complete=false). An icon we couldn't read stays reachable through macOS's « menu and
            // "Show Tucked Icons" always undoes tucking, so a located divider + a non-empty scan is enough.
            // Fresh rows only (no last-known ones) and the divider verified compact at a real position (r2 #3).
            let fresh = scan.map { s in s.items.filter { !s.retainedIDs.contains($0.id) } } ?? []
            // macOS reports the divider and icons on whichever menu bar is active: the MacBook's (right of the notch)
            // or an external display's (0.8.1, so the pill there can tuck too).
            guard let scan, scan.canTuck || !fresh.isEmpty, let frame = self.divider?.frame,
                  let tucked = Self.tuckedIDs(fresh, divider: frame, geometry: g) else {
                self.island?.showTransient(.notice(title: "Couldn't read the menu bar — try again", symbol: "exclamationmark.circle"))
                return
            }
            self.tuckedIDs = tucked
            self.defaults.set(Array(self.tuckedIDs), forKey: "TuckedIDs")
            self.writeTucking(true)
            self.refreshSoon()
        }
    }

    /// Icons left of a compact divider on the same menu bar, including items macOS already hid beside the notch
    /// (C1's precedence: tucking wins). On the notched bar only icons right of the notch count. nil when the
    /// divider isn't at a believable place.
    nonisolated static func tuckedIDs(_ items: [TrayItem], divider frame: CGRect, geometry g: NotchGeometry) -> Set<String>? {
        guard frame.width < 40 else { return nil }
        let onNotchBar = frame.midX >= g.screenFrame.minX && frame.midX <= g.screenFrame.maxX
            && frame.midY >= g.screenFrame.maxY - 44 && frame.midY <= g.screenFrame.maxY
        if onNotchBar, frame.minX <= g.notchRect.maxX { return nil }
        let sameBar = { (item: TrayItem) in abs(item.frame.midY - frame.midY) < 12 }
        return Set(items.filter { item in
            sameBar(item) && item.frame.maxX <= frame.minX + 1 && (!onNotchBar || item.frame.minX >= g.notchRect.maxX)
        }.map(\.id))
    }

    /// Always available (status menu too): turns tucking off so every icon returns.
    public func showTuckedIcons() {
        generation += 1
        writeTucking(false)
        refreshSoon()
    }

    private func writeTucking(_ on: Bool) {
        divider?.isTucking = on
        defaults.set(on, forKey: "TuckEnabled")
        tucking = on
    }

    private func refreshSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            MainActor.assumeIsolated { _ = self?.refresh() }
        }
    }

    /// "Place Divider": collapse the island so the divider is visible to ⌘-drag (review decision #3).
    public func placeDivider() {
        if tucking { showTuckedIcons() }
        island?.close()
    }

    public func confirmDividerPlaced() {
        dividerPlaced = true
        defaults.set(true, forKey: "TuckDividerPlaced")
        refresh()
    }

    public func resetDivider() {
        showTuckedIcons()
        dividerPlaced = false
        tuckedIDs.removeAll()
        defaults.set(false, forKey: "TuckDividerPlaced")
        defaults.removeObject(forKey: "TuckedIDs")
        refresh()
    }

    public func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
