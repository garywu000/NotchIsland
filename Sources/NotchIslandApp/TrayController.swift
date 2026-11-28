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

    init() {
        let d = UserDefaults.standard
        tucking = d.bool(forKey: "TuckEnabled")
        dividerPlaced = d.bool(forKey: "TuckDividerPlaced")
        tuckedIDs = Set(d.stringArray(forKey: "TuckedIDs") ?? [])
    }

    func attach(_ island: IslandController) {
        self.island = island
        // Never come back up tucked without Accessibility: the tray couldn't show what's hidden (review #1).
        if tucking, !AXIsProcessTrusted() { writeTucking(false) }
        if divider == nil { divider = TuckDivider() }
        watchdog?.invalidate()
        watchdog = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.tucking, !AXIsProcessTrusted() else { return }
                self.showTuckedIcons()   // permission revoked while tucked → give the icons back
            }
        }
    }

    func detach() {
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
            let scanned = await service.items(dividerID: dividerID, tucking: false, geometry: g)
            guard let self, gen == self.generation else { return }   // stale: a newer scan or tuck change won
            guard var items = scanned else { self.state = .noAccess; return }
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
        let owner: String? = if case let .items(items, _, _) = state { items.first { $0.id == id }?.owner } else { nil }
        island?.close()
        Task { @MainActor [weak self, service] in
            try? await Task.sleep(for: .milliseconds(380))   // collapse spring (0.28–0.34 s) has settled
            let ok = await service.activate(id)
            if !ok {
                self?.island?.showTransient(.notice(title: "Couldn't open \(owner ?? "that item")", symbol: "exclamationmark.circle"))
                self?.refresh()   // the element may be stale; rescan for next time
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
            guard let items = await service.items(dividerID: dividerID, tucking: false, geometry: g),
                  let self, gen == self.generation, let frame = self.divider?.frame else { return }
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

    func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
