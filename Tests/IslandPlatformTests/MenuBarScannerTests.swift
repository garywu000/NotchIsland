import IslandCore
import Synchronization
import AppKit
import ApplicationServices
import Testing
@testable import IslandPlatform

@Test func canceledLayoutScanSkipsInventoryAndNextScanCanRun() async throws {
    let reads = Mutex(0)
    let scanner = MenuBarScanner(collectStatusItems: {
        reads.withLock { $0 += 1 }
        return nil
    })
    let geometry = try #require(NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1500, height: 1000),
                                              leftAuxRect: CGRect(x: 0, y: 970, width: 650, height: 30),
                                              rightAuxRect: CGRect(x: 850, y: 970, width: 650, height: 30),
                                              safeAreaTop: 30))
    let gate = AsyncStream<Void>.makeStream()
    let scan = Task {
        for await _ in gate.stream { break }
        return await scanner.scan(geometry: geometry)
    }
    scan.cancel()
    gate.continuation.finish()
    #expect(await scan.value == nil)
    #expect(reads.withLock { $0 } == 0)
    _ = await scanner.scan(geometry: geometry)
    #expect(reads.withLock { $0 } == 1)
}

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
            entry("hidden", x: 870, pid: 11), entry("overflow", x: 900, overflow: true, pid: 12),
            entry("divider", x: 920, own: true, title: "│", pid: 13), entry("own", x: 950, own: true, pid: 14),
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

private func statusEntry(_ baseID: String, pid: pid_t, x: CGFloat = 870, stable: Bool = true,
                         own: Bool = false, readable: Bool = true) -> MenuBarScanner.StatusItem {
    .init(item: .init(id: baseID, owner: "App",
                      frame: readable ? CGRect(x: x, y: 970, width: 8, height: 30) : .null,
                      isOverflowButton: false),
          element: AXUIElementCreateApplication(pid), title: baseID, bundleID: "example.app",
          isOwn: own, hasStableIdentifier: stable)
}

@Test func fallbackIdentitiesFollowLiveReferencesAndInvalidateChangedGroups() throws {
    var tracker = MenuBarScanner.IdentityTracker()
    let first = statusEntry("same-title", pid: 101, stable: false)
    let second = statusEntry("same-title", pid: 102, stable: false)
    let initial = tracker.resolve(.init(items: [first, second]))
    let firstID = try #require(initial.items.first { CFEqual($0.element, first.element) }?.item.id)
    let secondID = try #require(initial.items.first { CFEqual($0.element, second.element) }?.item.id)
    #expect(firstID != secondID)
    #expect(firstID != first.item.id)
    let reordered = tracker.resolve(.init(items: [second, first]))
    #expect(reordered.items.map(\.item.id) == [secondID, firstID])
    #expect(reordered.invalidatedIDs.isEmpty)
    let removed = tracker.resolve(.init(items: [second]))
    #expect(removed.invalidatedIDs == [firstID, secondID])
    #expect(![firstID, secondID].contains(try #require(removed.items.first?.item.id)))
    var restarted = MenuBarScanner.IdentityTracker()
    #expect(restarted.resolve(.init(items: [second])).items.first?.item.id != removed.items.first?.item.id)
}

@Test func duplicateStableIdentifiersNeverReclaimTheOldDurableID() throws {
    var tracker = MenuBarScanner.IdentityTracker()
    let first = statusEntry("stable", pid: 201)
    let second = statusEntry("stable", pid: 202, readable: false)
    #expect(tracker.resolve(.init(items: [first])).items.first?.item.id == "stable")
    let duplicate = tracker.resolve(.init(items: [first, second], unreadableFrameCount: 1))
    #expect(!duplicate.isComplete)
    #expect(duplicate.invalidatedIDs.contains("stable"))
    #expect(Set(duplicate.items.map(\.item.id)).count == 2)
    #expect(!duplicate.items.contains { $0.item.id == "stable" })
    let surviving = tracker.resolve(.init(items: [first]))
    #expect(surviving.invalidatedIDs.contains("stable"))
    #expect(surviving.items.first?.item.id != "stable")
    #expect(duplicate.items.allSatisfy { surviving.invalidatedIDs.contains($0.item.id) })
}

@Test func indistinguishableAXReferencesCannotBeActivated() {
    var tracker = MenuBarScanner.IdentityTracker()
    let first = statusEntry("duplicate", pid: 301, stable: false)
    let ambiguous = tracker.resolve(.init(items: [first, first]))
    #expect(!ambiguous.isComplete)
    #expect(Set(ambiguous.items.map(\.item.id)).count == 2)
    #expect(ambiguous.items.allSatisfy { !$0.isActivatable })
}

@Test func menuBarPartialInventoryRetainsUnreadableRowsAndRetries() async throws {
    let trusted = Mutex(true)
    let scanCount = Mutex(0)
    let geometry = try #require(NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1500, height: 1000),
                                              leftAuxRect: CGRect(x: 0, y: 970, width: 650, height: 30),
                                              rightAuxRect: CGRect(x: 850, y: 970, width: 650, height: 30),
                                              safeAreaTop: 30))
    let service = MenuBarService(scan: {
        let count = scanCount.withLock { count in count += 1; return count }
        let divider = statusEntry("divider", pid: 401, x: 920, own: true)
        let tucked = statusEntry("tucked", pid: 402, readable: count != 3)
        let removed = statusEntry("removed", pid: 403, x: 980)
        switch count {
        case 1: return .init(items: [divider, tucked, removed], unavailablePIDs: [])
        case 2: return .init(items: [divider], incompleteAppCount: 1, unavailablePIDs: [402])
        case 3: return .init(items: [divider, tucked], unreadableFrameCount: 1, unavailablePIDs: [])
        default: return .init(items: [divider, tucked], unavailablePIDs: [])
        }
    }, isTrusted: { trusted.withLock { $0 } }, perform: { _, _ in .success })

    let initial = try #require(await service.scanItems(dividerID: "divider", tucking: true, geometry: geometry))
    #expect(initial.isComplete && initial.canTuck && !initial.needsRetry)
    #expect(initial.items.map(\.id) == ["tucked", "removed"])
    #expect(initial.items.first?.placement == .tucked)
    #expect(await service.activate("tucked"))

    let timedOut = try #require(await service.scanItems(dividerID: "divider", tucking: true, geometry: geometry))
    #expect(!timedOut.isComplete && !timedOut.canTuck && timedOut.needsRetry)
    #expect(timedOut.items.map(\.id) == ["tucked"])
    #expect(timedOut.items.first?.placement == .tucked)
    #expect(timedOut.retainedIDs == ["tucked"])
    #expect(timedOut.invalidatedIDs.contains("removed"))
    #expect(await !service.activate("tucked"))
    #expect(await !service.activate("removed"))

    let unreadable = try #require(await service.scanItems(dividerID: "divider", tucking: true, geometry: geometry))
    #expect(!unreadable.isComplete && unreadable.needsRetry)
    #expect(unreadable.retainedIDs == ["tucked"])
    #expect(await !service.activate("tucked"))

    let recovered = try #require(await service.scanItems(dividerID: "divider", tucking: true, geometry: geometry))
    #expect(recovered.isComplete && recovered.canTuck)
    #expect(recovered.retainedIDs.isEmpty)
    #expect(recovered.items.map(\.id) == ["tucked"])
    #expect(await service.activate("tucked"))

    trusted.withLock { $0 = false }
    #expect(await service.scanItems(dividerID: "divider", tucking: true, geometry: geometry) == nil)
    trusted.withLock { $0 = true }
    #expect(await !service.activate("tucked"))
}

@Test func menuBarDoesNotAllowTuckingWithoutAReadableDivider() async throws {
    let geometry = try #require(NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1500, height: 1000),
                                              leftAuxRect: CGRect(x: 0, y: 970, width: 650, height: 30),
                                              rightAuxRect: CGRect(x: 850, y: 970, width: 650, height: 30),
                                              safeAreaTop: 30))
    let service = MenuBarService(scan: { .init(items: [statusEntry("item", pid: 501)]) },
                                 isTrusted: { true }, perform: { _, _ in .success })
    let missing = try #require(await service.scanItems(dividerID: "divider", tucking: false, geometry: geometry))
    #expect(!missing.isComplete && !missing.canTuck && missing.needsRetry)
    let noDividerRequested = try #require(await service.scanItems(dividerID: nil, tucking: false, geometry: geometry))
    #expect(noDividerRequested.isComplete && !noDividerRequested.canTuck)
    let tuckedWithoutDivider = try #require(await service.scanItems(dividerID: nil, tucking: true, geometry: geometry))
    #expect(!tuckedWithoutDivider.isComplete && tuckedWithoutDivider.needsRetry)
}
