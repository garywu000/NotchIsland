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
    /// Icons that were left of the divider when tucking was switched on. While tucking, the 10,000 pt
    /// divider pushes them off the bar and its own frame is no longer meaningful, so the set is the source
    /// of truth for what is "tucked" (both Codex and Claude flagged the wide-divider frame).
    @ObservationIgnored private var tuckedIDs: Set<String>

    init() {
        let d = UserDefaults.standard
        tucking = d.bool(forKey: "TuckEnabled")
        dividerPlaced = d.bool(forKey: "TuckDividerPlaced")
        tuckedIDs = Set(d.stringArray(forKey: "TuckedIDs") ?? [])
    }

    func attach(_ island: IslandController) {
        self.island = island
        if divider == nil { divider = TuckDivider() }
    }

    func detach() {
        divider?.invalidate()   // all icons return when there's no island to show them
        divider = nil
        island = nil
    }

    /// Called when the Menu Bar tab is shown (and after actions).
    func refresh() {
        guard let island else { return }
        guard AXIsProcessTrusted() else { state = .noAccess; return }
        if case .items = state {} else { state = .scanning }
        let g = island.geometry
        let dividerID = divider?.statusItemID
        Task { @MainActor [weak self, service] in
            guard let self else { return }
            guard var items = await service.items(dividerID: dividerID, tucking: self.tucking, geometry: g) else {
                self.state = .noAccess; return
            }
            if self.tucking {
                items = items.map { var i = $0; if self.tuckedIDs.contains(i.id) { i.placement = .tucked }; return i }
                    .sorted { Self.rank($0.placement) < Self.rank($1.placement) }
            }
            self.state = .items(items, tucking: self.tucking, dividerPlaced: self.dividerPlaced)
        }
    }

    private static func rank(_ p: TrayPlacement) -> Int { switch p { case .hiddenByMacOS: 0; case .tucked: 1; case .visible: 2 } }

    /// Closes the island first so the item's menu isn't covered, then presses it (review decision #8).
    func open(_ id: String) {
        island?.close()
        Task { @MainActor [weak self, service] in
            try? await Task.sleep(for: .milliseconds(120))
            let ok = await service.activate(id)
            if !ok { NSSound.beep() }   // macOS's own "can't do that" feedback; no fake pop-up kind
        }
    }

    func setTucking(_ on: Bool) {
        guard dividerPlaced, let divider else { return }
        if on, case let .items(items, _, _) = state, let frame = divider.frame {
            // Remember what's left of the divider *before* it widens.
            tuckedIDs = Set(items.filter { $0.placement == .visible && $0.frame.maxX <= frame.minX + 1 }.map(\.id))
            UserDefaults.standard.set(Array(tuckedIDs), forKey: "TuckedIDs")
        }
        divider.isTucking = on
        tucking = on
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// "Place Divider": collapse the island so the divider is visible to ⌘-drag (review decision #3).
    func placeDivider() {
        if tucking { setTucking(false) }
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
