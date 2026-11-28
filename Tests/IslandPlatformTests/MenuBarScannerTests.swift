import IslandCore
import Synchronization
import AppKit
import ApplicationServices
import Testing
@testable import IslandPlatform

@Test func identifiesUnavailableBackgroundProcesses() {
    #expect(MenuBarScanner.isUnavailableBackgroundProcess(policy: .prohibited, error: .cannotComplete))
    #expect(MenuBarScanner.isUnavailableBackgroundProcess(policy: .prohibited, error: .invalidUIElement))
    #expect(!MenuBarScanner.isUnavailableBackgroundProcess(policy: .regular, error: .cannotComplete))
    #expect(!MenuBarScanner.isUnavailableBackgroundProcess(policy: .accessory, error: .cannotComplete))
    #expect(!MenuBarScanner.isUnavailableBackgroundProcess(policy: .prohibited, error: .apiDisabled))
    #expect(!MenuBarScanner.isUnavailableBackgroundProcess(policy: .prohibited, error: .success))
}

@Test func menuBarIdentifiersPreferStableAXIdentity() {
    let owner = "com.example.app"
    let first = MenuBarScanner.statusItemID(owner: owner, identifier: "status", title: "old", index: 0)
    #expect(first == MenuBarScanner.statusItemID(owner: owner, identifier: "status", title: "new", index: 2))
    let title = MenuBarScanner.statusItemID(owner: owner, identifier: nil, title: "Menu", index: 1)
    #expect(title == MenuBarScanner.statusItemID(owner: owner, identifier: nil, title: "Menu", index: 5))
    #expect(first != title)
    #expect(MenuBarScanner.statusItemID(owner: owner, identifier: nil, title: nil, index: 0)
            != MenuBarScanner.statusItemID(owner: owner, identifier: nil, title: nil, index: 1))
}

@Test func menuBarActivationFallsBackOnlyAfterPressFails() {
    var actions: [String] = []
    #expect(MenuBarService.performActivation { action in
        actions.append(action)
        return .success
    })
    #expect(actions == [kAXPressAction])
    actions.removeAll()
    #expect(MenuBarService.performActivation { action in
        actions.append(action)
        return action == kAXShowMenuAction ? .success : .actionUnsupported
    })
    #expect(actions == [kAXPressAction, kAXShowMenuAction])
    actions.removeAll()
    #expect(!MenuBarService.performActivation { action in
        actions.append(action)
        return .cannotComplete
    })
    #expect(actions == [kAXPressAction, kAXShowMenuAction])
}

@Test func menuBarUnknownIDCannotBeActivated() async {
    let service = MenuBarService()
    #expect(await !service.activate("missing"))
}

@Test func menuBarServiceExcludesOwnItemsAndClearsStaleActions() async throws {
    let trusted = Mutex(true)
    let scanCount = Mutex(0)
    let geometry = try #require(NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1500, height: 1000),
                                              leftAuxRect: CGRect(x: 0, y: 970, width: 650, height: 30),
                                              rightAuxRect: CGRect(x: 850, y: 970, width: 650, height: 30),
                                              safeAreaTop: 30))
    let service = MenuBarService(scan: {
        let count = scanCount.withLock { count in count += 1; return count }
        func entry(_ id: String, x: CGFloat, own: Bool = false, overflow: Bool = false,
                   title: String = "", pid: pid_t = 1) -> MenuBarScanner.StatusItem {
            .init(item: .init(id: id, owner: overflow ? "MenuBarAgent" : "App",
                              frame: CGRect(x: x, y: 970, width: 8, height: 30), isOverflowButton: overflow),
                  element: AXUIElementCreateApplication(pid), title: title, bundleID: "example.app", isOwn: own)
        }
        return .init(items: [
            entry("hidden", x: 870), entry("overflow", x: 900, overflow: true),
            entry("divider", x: 920, own: true, title: "│"), entry("own", x: 950, own: true),
            entry("visible", x: 980, title: "Menu", pid: 42)
        ].filter { count == 1 || $0.item.id != "visible" })
    }, isTrusted: { trusted.withLock { $0 } }, perform: { element, action in
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid == 42, action == kAXShowMenuAction else {
            return .actionUnsupported
        }
        return .success
    })
    let items = try #require(await service.items(dividerID: "divider", tucking: true, geometry: geometry))
    #expect(items.map(\.id) == ["hidden", "visible"])
    #expect(items.map(\.placement) == [.tucked, .visible])
    #expect(items.last?.title == "Menu")
    #expect(items.last?.bundleID == "example.app")
    #expect(await service.activate("visible"))
    #expect(await !service.activate("divider"))
    #expect(await !service.activate("overflow"))

    let next = try #require(await service.items(dividerID: "divider", tucking: false, geometry: geometry))
    #expect(next.map(\.placement) == [.hiddenByMacOS])
    #expect(await !service.activate("visible"))
    trusted.withLock { $0 = false }
    #expect(await service.items(dividerID: "divider", tucking: true, geometry: geometry) == nil)
    trusted.withLock { $0 = true }
    #expect(await !service.activate("hidden"))
}
