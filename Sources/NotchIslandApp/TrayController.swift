import AppKit
import IslandCore
import IslandPlatform

/// The Menu Bar tab's model: scans status items, opens them, owns the tuck divider (M3).
@MainActor @Observable
final class TrayController {
    private(set) var state: MenuBarTabState = .scanning
    private(set) var tucking: Bool
    private(set) var dividerPlaced: Bool

    @ObservationIgnored private let service = MenuBarService()
    @ObservationIgnored private var divider: TuckDivider?
    @ObservationIgnored weak var island: IslandController?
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

    init() {
        let d = UserDefaults.standard
        tucking = d.bool(forKey: "TuckEnabled")
        dividerPlaced = d.bool(forKey: "TuckDividerPlaced")
        tuckedIDs = Set(d.stringArray(forKey: "TuckedIDs") ?? [])
    }

    func attach(_ island: IslandController) {
        self.island = island
        // Never restore a tucked bar blindly: identities can change across launches (r2 #1), and without
        // Accessibility the tray can't show what's hidden (r1 #1). Start compact, then re-tuck from a fresh scan.
        let restore = tucking && AXIsProcessTrusted()
        if tucking { UserDefaults.standard.set(false, forKey: "TuckEnabled"); tucking = false }
        if divider == nil { divider = TuckDivider() }
        divider?.onClickWhileTucking = { [weak self] in self?.showTuckedIcons() }
        if restore {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                MainActor.assumeIsolated { self?.setTucking(true) }
            }
        }
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.tucking, !AXIsProcessTrusted() else { return }
                self.showTuckedIcons()   // permission revoked while tucked → give the icons back
            }
        }
    }

    func detach() {
        pendingOpen?.cancel()
        watchdog?.invalidate()
        watchdog = nil
        generation += 1
        divider?.invalidate()   // all icons return when there's no island to show them
        divider = nil
        island = nil
    }

    // MARK: Scanning

    /// Called when the Menu Bar tab is shown (and after actions).
    func refresh() {
        guard let island else { return }
        guard AXIsProcessTrusted() else { state = .noAccess; return }
        if case .items = state {} else { state = .scanning }
        generation += 1
        let gen = generation
        let g = island.geometry
        let dividerID = divider?.statusItemID
        let tuckingNow = tucking
        let remembered = tuckedIDs
        let placed = dividerPlaced
        Task { @MainActor [weak self, service] in
            // While tucking, don't let the service classify by the (meaningless) wide divider frame.
            let scan = await service.scanItems(dividerID: dividerID, tucking: false, geometry: g)
            guard let self, gen == self.generation else { return }   // stale: a newer scan or tuck change won
            guard let scan else { self.state = .noAccess; return }
            var items = scan.items
            self.retainedIDs = scan.retainedIDs
            if !scan.invalidatedIDs.isEmpty {   // those icons are gone or changed identity: forget them
                self.tuckedIDs.subtract(scan.invalidatedIDs)
                UserDefaults.standard.set(Array(self.tuckedIDs), forKey: "TuckedIDs")
            }
            if scan.needsRetry, self.retries < 1 {   // partial scans are normal here; one retry, not a loop
                self.retries += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in MainActor.assumeIsolated { self?.refresh() } }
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
    func open(_ id: String) {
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
            guard !Task.isCancelled, let self, let island = self.island, !island.presentation.isExpanded else { return }
            let ok = await service.activate(id)
            if !ok {
                island.showTransient(.notice(title: "Couldn't open \(owner ?? "that item")", symbol: "exclamationmark.circle"))
                self.refresh()   // the element may be stale; rescan for next time
            }
        }
    }

    func setTucking(_ on: Bool) {
        guard dividerPlaced, divider != nil, on != tucking else { return }
        guard on else { showTuckedIcons(); return }
        guard AXIsProcessTrusted(), let island else { return }
        generation += 1
        let gen = generation
        let g = island.geometry
        let dividerID = divider?.statusItemID
        Task { @MainActor [weak self, service] in
            // Fresh pre-tuck snapshot, so the remembered set matches the current arrangement (review #2).
            // Only a complete inventory with the divider located may start tucking (Codex review M3 #7).
            let scan = await service.scanItems(dividerID: dividerID, tucking: false, geometry: g)
            guard let self, gen == self.generation else { return }
            // Strict `canTuck` needs a *complete* inventory, which this Mac never produces: dozens of background
            // agents time out on AX and almost certainly own no status items (live check 2026-11-27:
            // items=24, complete=false). An icon we couldn't read stays reachable through macOS's « menu and
            // "Show Tucked Icons" always undoes tucking, so a located divider + a non-empty scan is enough.
            // Fresh rows only (no last-known ones) and the divider verified compact at a real position (r2 #3).
            let fresh = scan.map { s in s.items.filter { !s.retainedIDs.contains($0.id) } } ?? []
            guard let scan, scan.canTuck || !fresh.isEmpty, let frame = self.divider?.frame,
                  frame.width < 40, frame.minX > g.notchRect.maxX else {
                self.island?.showTransient(.notice(title: "Couldn't read the menu bar — try again", symbol: "exclamationmark.circle"))
                return
            }
            _ = scan
            let items = fresh
            // Everything right of the notch and left of the divider, including items macOS already hid there
            // (C1's precedence: tucking wins).
            self.tuckedIDs = Set(items.filter { $0.frame.maxX <= frame.minX + 1 && $0.frame.minX >= g.notchRect.maxX }.map(\.id))
            UserDefaults.standard.set(Array(self.tuckedIDs), forKey: "TuckedIDs")
            self.writeTucking(true)
            self.refreshSoon()
        }
    }

    /// Always available (status menu too): turns tucking off so every icon returns.
    func showTuckedIcons() {
        generation += 1
        writeTucking(false)
        refreshSoon()
    }

    private func writeTucking(_ on: Bool) {
        divider?.isTucking = on
        UserDefaults.standard.set(on, forKey: "TuckEnabled")
        tucking = on
    }

    private func refreshSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// "Place Divider": collapse the island so the divider is visible to ⌘-drag (review decision #3).
    func placeDivider() {
        if tucking { showTuckedIcons() }
        island?.close()
    }

    func confirmDividerPlaced() {
        dividerPlaced = true
        UserDefaults.standard.set(true, forKey: "TuckDividerPlaced")
        refresh()
    }

    func resetDivider() {
        showTuckedIcons()
        dividerPlaced = false
        tuckedIDs.removeAll()
        UserDefaults.standard.set(false, forKey: "TuckDividerPlaced")
        UserDefaults.standard.removeObject(forKey: "TuckedIDs")
        refresh()
    }

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
