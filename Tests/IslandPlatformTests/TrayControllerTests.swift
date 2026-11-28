import AppKit
import IslandCore
import Testing
@testable import IslandPlatform

private actor TrayTestService: TrayScanning {
    func scanItems(dividerID: String?, tucking: Bool, geometry: NotchGeometry) -> MenuBarService.TrayScan? {
        let item = TrayItem(id: "clock", owner: "Clock", bundleID: nil, title: "Clock",
                            frame: CGRect(x: 870, y: 950, width: 20, height: 32), placement: .visible)
        return .init(items: [item], isComplete: true, retainedIDs: [], invalidatedIDs: [], canTuck: true)
    }
    func activate(_ id: String) -> Bool { true }
}

@MainActor private final class TestDivider: TrayDivider {
    let statusItemID = "divider"
    var isTucking = false
    var frame: CGRect? = CGRect(x: 920, y: 950, width: 14, height: 32)
    var onClickWhileTucking: (() -> Void)?
    func invalidate() { isTucking = false }
}

@MainActor private final class TestTrayHost: TrayHost {
    let geometry = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                                 leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                                 rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), safeAreaTop: 32)!
    var presentation = IslandPresentation.idle
    func close() { presentation = .idle }
    func showTransient(_ event: TransientEvent) {}
}

@MainActor @Test func trayRevalidatesPendingTuckAfterDisplayOrPermissionChanges() async {
    let name = "NotchIsland.TrayTests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: name)!
    defer { defaults.removePersistentDomain(forName: name) }
    defaults.set(true, forKey: "TuckDividerPlaced")
    let host = TestTrayHost(), divider = TestDivider()
    var trusted = true
    let tray = TrayController(service: TrayTestService(), defaults: defaults, trusted: { trusted }, makeDivider: { divider })
    tray.attach(host)
    defer { tray.detach() }

    let stale = tray.setTucking(true)
    tray.displayConfigurationChanged()
    await stale?.value
    #expect(!divider.isTucking)

    let revoked = tray.setTucking(true)
    trusted = false
    await revoked?.value
    #expect(!divider.isTucking)
    #expect(tray.state == .noAccess)

    trusted = true
    await tray.setTucking(true)?.value
    #expect(divider.isTucking)
    #expect(defaults.stringArray(forKey: "TuckedIDs") == ["clock"])
    divider.onClickWhileTucking?()
    #expect(!tray.tucking && !divider.isTucking)
}
