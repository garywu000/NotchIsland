import CoreGraphics
import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance 0.8.0 — TabOrder & IslandStateMachine")
struct TabOrderAndStateMachineAcceptanceTests {

    private let allStandardTabs: [ExpandedTab] = [.now, .clipboard, .shelf, .menuBar]
    private let floatingTabs: [ExpandedTab] = [.now, .clipboard, .shelf]

    private func swipeLeft(_ machine: inout IslandStateMachine) -> [IslandEffect] {
        let e1 = machine.send(.scroll(dx: -40, dy: 0, phase: .began))
        let e2 = machine.send(.scroll(dx: 0, dy: 0, phase: .ended))
        return e1 + e2
    }

    private func swipeRight(_ machine: inout IslandStateMachine) -> [IslandEffect] {
        let e1 = machine.send(.scroll(dx: 40, dy: 0, phase: .began))
        let e2 = machine.send(.scroll(dx: 0, dy: 0, phase: .ended))
        return e1 + e2
    }

    // MARK: - TabOrder.ordered(_:by:)

    @Test func orderedEmptyOrderPreservesDefaultOrderWithNowFirst() {
        #expect(TabOrder.ordered(allStandardTabs, by: []) == [.now, .clipboard, .shelf, .menuBar])
        #expect(TabOrder.ordered([.shelf, .now, .menuBar, .clipboard], by: []) == [.now, .shelf, .menuBar, .clipboard])
    }

    @Test func orderedFullAndPartialCustomOrdersSortNamedFirstAndKeepUnnamedRelativeOrder() {
        #expect(
            TabOrder.ordered(allStandardTabs, by: ["menuBar", "shelf", "clipboard"])
                == [.now, .menuBar, .shelf, .clipboard]
        )
        #expect(
            TabOrder.ordered(allStandardTabs, by: ["menuBar"])
                == [.now, .menuBar, .clipboard, .shelf]
        )
        #expect(
            TabOrder.ordered(allStandardTabs, by: ["shelf"])
                == [.now, .shelf, .clipboard, .menuBar]
        )
    }

    @Test func orderedKeepsNowFirstEvenWhenNowAppearsLaterInOrder() {
        #expect(
            TabOrder.ordered(allStandardTabs, by: ["menuBar", "now", "shelf", "clipboard"])
                == [.now, .menuBar, .shelf, .clipboard]
        )
        #expect(
            TabOrder.ordered([.clipboard, .menuBar, .now, .shelf], by: ["shelf", "now"])
                == [.now, .shelf, .clipboard, .menuBar]
        )
    }

    @Test func orderedNeverAddsNowOrOtherMissingTabs() {
        let withoutNow: [ExpandedTab] = [.clipboard, .shelf, .menuBar]
        #expect(
            TabOrder.ordered(withoutNow, by: ["now", "menuBar", "notes", "shelf"])
                == [.menuBar, .shelf, .clipboard]
        )
        #expect(
            TabOrder.ordered(floatingTabs, by: ["menuBar", "shelf", "clipboard"])
                == [.now, .shelf, .clipboard]
        )
    }

    @Test func orderedIgnoresUnknownEmptyAndDuplicateEntriesInOrder() {
        #expect(
            TabOrder.ordered(allStandardTabs, by: ["unknown", "", "menuBar", "futureTab", "shelf"])
                == [.now, .menuBar, .shelf, .clipboard]
        )
        let withDuplicate = TabOrder.ordered(allStandardTabs, by: ["shelf", "shelf", "unknown"])
        #expect(withDuplicate == [.now, .shelf, .clipboard, .menuBar])
        #expect(withDuplicate.count == allStandardTabs.count)
    }

    @Test func orderedHandlesEmptySingleAndExtraTabCases() {
        #expect(TabOrder.ordered([], by: ["now", "shelf", "menuBar"]).isEmpty)
        #expect(TabOrder.ordered([.now], by: ["menuBar", "now"]) == [.now])
        #expect(TabOrder.ordered([.shelf], by: ["menuBar", "now"]) == [.shelf])
        #expect(
            TabOrder.ordered([.now, .notes, .audio, .mirror, .shelf], by: ["mirror", "shelf"])
                == [.now, .mirror, .shelf, .notes, .audio]
        )
    }

    @Test func orderedIsIdempotent() {
        let order = ["menuBar", "unknown", "shelf"]
        let once = TabOrder.ordered(allStandardTabs, by: order)
        let twice = TabOrder.ordered(once, by: order)
        #expect(once == twice)
    }

    // MARK: - TabOrder.moving(_:to:in:order:)

    @Test func movingReordersMovableTabsAndClampsOutOfRangeIndices() {
        // Default movable list: ["clipboard", "shelf", "menuBar"]
        #expect(TabOrder.moving(.menuBar, to: 0, in: allStandardTabs, order: []) == ["menuBar", "clipboard", "shelf"])
        #expect(TabOrder.moving(.menuBar, to: 1, in: allStandardTabs, order: []) == ["clipboard", "menuBar", "shelf"])
        #expect(TabOrder.moving(.clipboard, to: 1, in: allStandardTabs, order: []) == ["shelf", "clipboard", "menuBar"])
        #expect(TabOrder.moving(.clipboard, to: 2, in: allStandardTabs, order: []) == ["shelf", "menuBar", "clipboard"])

        // Clamping negative and oversized indices
        #expect(TabOrder.moving(.menuBar, to: -10, in: allStandardTabs, order: []) == ["menuBar", "clipboard", "shelf"])
        #expect(TabOrder.moving(.clipboard, to: 99, in: allStandardTabs, order: []) == ["shelf", "menuBar", "clipboard"])
        #expect(TabOrder.moving(.shelf, to: 3, in: allStandardTabs, order: []) == ["clipboard", "menuBar", "shelf"])
    }

    @Test func movingStartsFromCurrentOrderedListAndFeedsBackIntoOrdered() {
        let current = ["menuBar", "shelf", "clipboard"]
        let updated = TabOrder.moving(.clipboard, to: 0, in: allStandardTabs, order: current)
        #expect(updated == ["clipboard", "menuBar", "shelf"])
        #expect(!updated.contains("now"))
        #expect(TabOrder.ordered(allStandardTabs, by: updated) == [.now, .clipboard, .menuBar, .shelf])
    }

    @Test func movingNowOrMissingTabReturnsCurrentMovableOrderWithoutNow() {
        let order = ["now", "menuBar", "unknown", "shelf"]
        let expected = ["menuBar", "shelf", "clipboard"]

        #expect(TabOrder.moving(.now, to: 2, in: allStandardTabs, order: order) == expected)
        #expect(TabOrder.moving(.notes, to: 0, in: allStandardTabs, order: order) == expected)
        #expect(TabOrder.moving(.menuBar, to: 0, in: floatingTabs, order: order) == ["shelf", "clipboard"])
        #expect(!expected.contains("now"))
    }

    @Test func movingBoundaryEmptySingleAndIdempotentSameIndex() {
        #expect(TabOrder.moving(.shelf, to: 0, in: [], order: []).isEmpty)
        #expect(TabOrder.moving(.now, to: 0, in: [.now], order: []).isEmpty)
        #expect(TabOrder.moving(.shelf, to: 0, in: [.now, .shelf], order: []) == ["shelf"])
        #expect(TabOrder.moving(.shelf, to: 5, in: [.now, .shelf], order: []) == ["shelf"])
        #expect(TabOrder.moving(.shelf, to: -1, in: [.now, .shelf], order: []) == ["shelf"])

        // Moving a tab to its current index leaves order unchanged
        let initial = ["menuBar", "clipboard", "shelf"]
        #expect(TabOrder.moving(.clipboard, to: 1, in: allStandardTabs, order: initial) == initial)
    }

    // MARK: - InteractionConfig & IslandStateMachine

    @Test func interactionConfigDefaultsTabOrderEmptyAndAppSettingsCopiesIt() {
        #expect(InteractionConfig().tabOrder.isEmpty)

        var settings = AppSettings()
        #expect(settings.interaction.tabOrder.isEmpty)

        settings.tabOrder = ["menuBar", "shelf", "clipboard"]
        #expect(settings.interaction.tabOrder == ["menuBar", "shelf", "clipboard"])
    }

    @Test func stateMachineStandardTabsAppliesOrderHiddenTabsAndNeverHidesNow() throws {
        var settings = AppSettings()
        settings.tabOrder = ["menuBar", "now", "unknown", "shelf"]
        settings.hiddenStandardTabs = ["clipboard", "now"]

        let machine = IslandStateMachine(geometry: try milestoneGeometry(), config: settings.interaction)
        #expect(machine.standardTabs == [.now, .menuBar, .shelf])

        // 0.8.1 contract change: the floating pill has the Menu Bar tab too, in the same custom order
        let floating = NotchGeometry(floatingOn: CGRect(x: 0, y: 0, width: 1440, height: 900), menuBarInset: 24)
        let floatingMachine = IslandStateMachine(geometry: floating, config: settings.interaction)
        #expect(floatingMachine.standardTabs == [.now, .menuBar, .shelf])
    }

    @Test func horizontalTabSwipesFollowCustomTabOrderAndClampAtEnds() throws {
        var config = InteractionConfig()
        config.tabOrder = ["menuBar", "shelf", "clipboard"]
        var machine = IslandStateMachine(geometry: try milestoneGeometry(), config: config)
        #expect(machine.standardTabs == [.now, .menuBar, .shelf, .clipboard])

        _ = machine.send(.togglePinned)
        #expect(machine.presentation == .expanded(.pinned, .now))

        // Clamped at left end (.now)
        #expect(swipeRight(&machine).isEmpty)
        #expect(machine.presentation == .expanded(.pinned, .now))

        // Step forward through custom order
        #expect(swipeLeft(&machine) == [.haptic(.alignment)])
        #expect(machine.presentation == .expanded(.pinned, .menuBar))

        #expect(swipeLeft(&machine) == [.haptic(.alignment)])
        #expect(machine.presentation == .expanded(.pinned, .shelf))

        #expect(swipeLeft(&machine) == [.haptic(.alignment)])
        #expect(machine.presentation == .expanded(.pinned, .clipboard))

        // Clamped at right end (.clipboard)
        #expect(swipeLeft(&machine).isEmpty)
        #expect(machine.presentation == .expanded(.pinned, .clipboard))

        // Step backward through custom order
        #expect(swipeRight(&machine) == [.haptic(.alignment)])
        #expect(machine.presentation == .expanded(.pinned, .shelf))

        #expect(swipeRight(&machine) == [.haptic(.alignment)])
        #expect(machine.presentation == .expanded(.pinned, .menuBar))

        #expect(swipeRight(&machine) == [.haptic(.alignment)])
        #expect(machine.presentation == .expanded(.pinned, .now))
    }

    @Test func horizontalTabSwipesSkipHiddenTabsInCustomOrderAndClampWhenOnlyNowVisible() throws {
        var settings = AppSettings()
        settings.tabOrder = ["menuBar", "shelf", "clipboard"]
        settings.hiddenStandardTabs = ["shelf"]

        var machine = IslandStateMachine(geometry: try milestoneGeometry(), config: settings.interaction)
        #expect(machine.standardTabs == [.now, .menuBar, .clipboard])

        _ = machine.send(.togglePinned)
        #expect(swipeLeft(&machine) == [.haptic(.alignment)])
        #expect(machine.presentation == .expanded(.pinned, .menuBar))
        #expect(swipeLeft(&machine) == [.haptic(.alignment)])
        #expect(machine.presentation == .expanded(.pinned, .clipboard))
        #expect(swipeLeft(&machine).isEmpty)
        #expect(swipeRight(&machine) == [.haptic(.alignment)])
        #expect(machine.presentation == .expanded(.pinned, .menuBar))

        // Hide all movable tabs -> only .now remains, swiping in either direction is a no-op
        settings.hiddenStandardTabs = ["clipboard", "shelf", "menuBar", "now"]
        _ = machine.send(.preferencesChanged(settings.interaction, disabledPopups: []))
        #expect(machine.standardTabs == [.now])
        #expect(machine.presentation == .expanded(.pinned, .now))
        #expect(swipeLeft(&machine).isEmpty)
        #expect(swipeRight(&machine).isEmpty)
        #expect(machine.presentation == .expanded(.pinned, .now))
    }

    @Test func preferencesChangedUpdatesTabOrderLiveForSubsequentSwipes() throws {
        var settings = AppSettings()
        settings.tabOrder = ["menuBar", "shelf", "clipboard"]
        var machine = IslandStateMachine(geometry: try milestoneGeometry(), config: settings.interaction)

        _ = machine.send(.togglePinned)
        _ = swipeLeft(&machine)
        #expect(machine.presentation == .expanded(.pinned, .menuBar))

        // Reorder so .menuBar now sits between .shelf and .clipboard
        settings.tabOrder = ["shelf", "menuBar", "clipboard"]
        _ = machine.send(.preferencesChanged(settings.interaction, disabledPopups: []))
        #expect(machine.standardTabs == [.now, .shelf, .menuBar, .clipboard])
        #expect(machine.presentation == .expanded(.pinned, .menuBar))

        #expect(swipeRight(&machine) == [.haptic(.alignment)])
        #expect(machine.presentation == .expanded(.pinned, .shelf))

        #expect(swipeLeft(&machine) == [.haptic(.alignment)])
        #expect(machine.presentation == .expanded(.pinned, .menuBar))

        #expect(swipeLeft(&machine) == [.haptic(.alignment)])
        #expect(machine.presentation == .expanded(.pinned, .clipboard))
    }
}
