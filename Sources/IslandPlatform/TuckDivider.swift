import AppKit

@MainActor
public final class TuckDivider {
    nonisolated static let dividerTitle = "│"
    private static let compactLength: CGFloat = 14   // grabbable with ⌘-drag (Gemini design review #3)
    private static let tuckedLength: CGFloat = 10_000
    private static let preferenceKey = "TuckEnabled"

    private var item: NSStatusItem?
    public let statusItemID: String
    /// Called when the user clicks the divider while tucking: the wide divider *is* the visible bar area, so
    /// clicking it always gives the icons back (Codex review M3 r2 #2).
    public var onClickWhileTucking: (() -> Void)?

    public init(autosaveName: String = "NotchIslandDivider") {
        let owner = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        statusItemID = MenuBarScanner.statusItemID(owner: owner, identifier: autosaveName, title: nil, index: 0)
        let item = NSStatusBar.system.statusItem(withLength: Self.compactLength)
        item.autosaveName = autosaveName
        item.button?.title = Self.dividerTitle
        item.button?.font = .systemFont(ofSize: 13, weight: .light)
        item.button?.toolTip = "NotchIsland divider — ⌘-drag to choose what gets tucked"
        item.button?.setAccessibilityIdentifier(autosaveName)
        item.button?.target = self
        item.button?.action = #selector(clicked)
        self.item = item
        item.length = isTucking ? Self.tuckedLength : Self.compactLength
    }

    public var isTucking: Bool {
        get { UserDefaults.standard.bool(forKey: Self.preferenceKey) }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.preferenceKey)
            item?.length = newValue ? Self.tuckedLength : Self.compactLength
        }
    }

    public var frame: CGRect? { item?.button?.window?.frame }

    @objc private func clicked() {
        if isTucking { onClickWhileTucking?() }
    }

    public func invalidate() {
        guard let item else { return }
        NSStatusBar.system.removeStatusItem(item)
        self.item = nil
    }

    isolated deinit { invalidate() }
}
