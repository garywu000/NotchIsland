import CoreGraphics
import Testing
@testable import IslandCore

private let inside = CGPoint(x: 756, y: 965)
private let outside = CGPoint(x: 300, y: 500)
private let dwell: [IslandEffect] = [.schedule(.anticipation, after: 0.100), .schedule(.dwellOpen, after: 0.300)]

private func machine() throws -> IslandStateMachine {
    IslandStateMachine(geometry: try milestoneGeometry())
}

private func hoverOpen(_ m: inout IslandStateMachine) {
    _ = m.send(.pointerMoved(inside, time: 0, buttonsDown: false))
    _ = m.send(.timerFired(.anticipation))
    _ = m.send(.timerFired(.dwellOpen))
}

@Test func r1DwellStartsOnceOnSlowPointer() throws {
    var m = try machine()
    #expect(m.presentation == .idle)
    #expect(m.stretch == 0)
    #expect(!m.hasLiveActivity && !m.isFullScreen)
    #expect(m.compactStyle == .wings(leading: 67.5, trailing: 67.5))
    #expect(m.lastTab == .now)
    #expect(m.send(.pointerMoved(inside, time: 0, buttonsDown: false)) == dwell)
    #expect(m.presentation == .idle)
    #expect(m.send(.pointerMoved(CGPoint(x: 810, y: 965), time: 0.01, buttonsDown: false)).isEmpty)
}

@Test func r2FastEntryReschedulesSettleAndStoppedPointerStartsDwell() throws {
    var m = try machine()
    #expect(m.send(.pointerMoved(outside, time: 0, buttonsDown: false)).isEmpty)
    #expect(m.send(.pointerMoved(inside, time: 0.01, buttonsDown: false)) == [.schedule(.settle, after: 0.05)])
    #expect(m.send(.pointerMoved(CGPoint(x: 780, y: 965), time: 0.02, buttonsDown: false)) == [.schedule(.settle, after: 0.05)])
    #expect(m.send(.timerFired(.settle)) == dwell)
    #expect(m.send(.timerFired(.settle)).isEmpty)
}

@Test func r2SlowSampleCancelsSettle() throws {
    var m = try machine()
    _ = m.send(.pointerMoved(outside, time: 0, buttonsDown: false))
    _ = m.send(.pointerMoved(inside, time: 0.01, buttonsDown: false))
    #expect(m.send(.pointerMoved(CGPoint(x: 757, y: 965), time: 0.02, buttonsDown: false)) == [.cancel(.settle)] + dwell)
    #expect(m.send(.timerFired(.settle)).isEmpty)
}

@Test func r3AnticipationUsesLiveActivityAndGrownHitArea() throws {
    var m = try machine()
    _ = m.send(.activityChanged(isLive: true))
    _ = m.send(.pointerMoved(inside, time: 0, buttonsDown: false))
    #expect(m.send(.timerFired(.anticipation)).isEmpty)
    #expect(m.presentation == .anticipation(compactUnderneath: true))
    #expect(m.currentSpec.frame.height == 39)
    #expect(m.send(.pointerMoved(CGPoint(x: 756, y: 945), time: 0.1, buttonsDown: false)).isEmpty)
    #expect(m.presentation == .anticipation(compactUnderneath: true))
}

@Test func r4HoverOpensOnRememberedTabAndClearsPendingAnticipation() throws {
    var m = try machine()
    m.lastTab = .shelf
    _ = m.send(.pointerMoved(inside, time: 0, buttonsDown: false))
    #expect(m.send(.timerFired(.dwellOpen)) == [.cancel(.anticipation)])
    #expect(m.presentation == .expanded(.hover, .shelf))
    #expect(m.send(.timerFired(.anticipation)).isEmpty)
}

@Test func r5EarlyLeaveAndDragCancelOnlyRunningTimers() throws {
    var m = try machine()
    _ = m.send(.pointerMoved(inside, time: 0, buttonsDown: false))
    #expect(m.send(.pointerMoved(outside, time: 0.01, buttonsDown: false)) == [.cancel(.anticipation), .cancel(.dwellOpen)])
    #expect(m.presentation == .idle)
    #expect(m.send(.timerFired(.dwellOpen)).isEmpty)
    #expect(m.send(.pointerMoved(inside, time: 0.02, buttonsDown: true)).isEmpty)
    #expect(m.send(.pointerMoved(inside, time: 0.03, buttonsDown: false)) == dwell)
    _ = m.send(.timerFired(.anticipation))
    #expect(m.send(.pointerMoved(inside, time: 0.04, buttonsDown: true)) == [.cancel(.dwellOpen)])
    #expect(m.presentation == .idle)

    _ = m.send(.pointerMoved(outside, time: 0.05, buttonsDown: false))
    _ = m.send(.pointerMoved(inside, time: 0.06, buttonsDown: false))
    #expect(m.send(.pointerMoved(outside, time: 0.07, buttonsDown: false)) == [.cancel(.settle)])
    #expect(m.send(.timerFired(.settle)).isEmpty)
}

@Test func r6HoverCloseUsesHysteresisAndSingleGraceTimer() throws {
    var m = try machine()
    hoverOpen(&m)
    let margin = CGPoint(x: 510, y: 900)
    #expect(m.send(.pointerMoved(margin, time: 1, buttonsDown: false)).isEmpty)
    #expect(m.send(.pointerMoved(outside, time: 2, buttonsDown: false)) == [.schedule(.exitGrace, after: 0.24)])
    #expect(m.send(.pointerMoved(outside, time: 3, buttonsDown: false)).isEmpty)
    #expect(m.send(.pointerMoved(margin, time: 4, buttonsDown: false)) == [.cancel(.exitGrace)])
    #expect(m.send(.timerFired(.exitGrace)).isEmpty)
    #expect(m.presentation == .expanded(.hover, .now))
    #expect(m.send(.pointerMoved(outside, time: 5, buttonsDown: false)) == [.schedule(.exitGrace, after: 0.24)])
    #expect(m.send(.timerFired(.exitGrace)).isEmpty)
    #expect(m.presentation == .idle)
}

@Test func r7ClickOpensPinnedAndCancelsDwell() throws {
    var m = try machine()
    _ = m.send(.pointerMoved(inside, time: 0, buttonsDown: false))
    _ = m.send(.timerFired(.anticipation))
    #expect(m.send(.click(CGPoint(x: 756, y: 945))) == [.cancel(.dwellOpen), .haptic(.levelChange)])
    #expect(m.presentation == .expanded(.pinned, .now))
    #expect(m.send(.timerFired(.dwellOpen)).isEmpty)
    _ = m.send(.escape)
    #expect(m.send(.click(inside)) == [.haptic(.levelChange)])
}

@Test func r8BackgroundUpgradesWithoutHapticAndSelectionPreservesMode() throws {
    var m = try machine()
    hoverOpen(&m)
    #expect(m.send(.selectTab(.menuBar)).isEmpty)
    #expect(m.presentation == .expanded(.hover, .menuBar))
    #expect(m.lastTab == .menuBar)
    _ = m.send(.pointerMoved(outside, time: 1, buttonsDown: false))
    #expect(m.send(.backgroundTapped) == [.cancel(.exitGrace)])
    #expect(m.presentation == .expanded(.pinned, .menuBar))
    #expect(m.send(.backgroundTapped).isEmpty)
    #expect(m.send(.timerFired(.exitGrace)).isEmpty)
}

@Test func r9PinnedIgnoresPointerMoves() throws {
    var m = try machine()
    _ = m.send(.click(inside))
    #expect(m.send(.pointerMoved(outside, time: 0, buttonsDown: false)).isEmpty)
    #expect(m.send(.pointerMoved(inside, time: 1, buttonsDown: true)).isEmpty)
    #expect(m.presentation == .expanded(.pinned, .now))
}

@Test func r10CloseInputsWorkInBothModes() throws {
    for closeInput: IslandInput in [.click(outside), .collapseTapped, .escape] {
        var pinned = try machine()
        _ = pinned.send(.click(inside))
        #expect(pinned.send(closeInput).isEmpty)
        #expect(pinned.presentation == .idle)
        #expect(pinned.send(.click(outside)).isEmpty)

        var hovered = try machine()
        hoverOpen(&hovered)
        _ = hovered.send(.pointerMoved(outside, time: 1, buttonsDown: false))
        #expect(hovered.send(closeInput) == [.cancel(.exitGrace)])
        #expect(hovered.presentation == .idle)
    }
}

@Test func r11VerticalSwipeLocksStretchesAndCommitsOnce() throws {
    var m = try machine()
    #expect(m.send(.scroll(dx: 5, dy: 5, phase: .began)).isEmpty)
    #expect(m.stretch == 0)
    #expect(m.send(.scroll(dx: 0, dy: 10, phase: .changed)).isEmpty)
    let expected: CGFloat = 24 * (1 - 1 / (15 * 0.55 / 24 + 1))
    #expect(abs(m.stretch - expected) < 0.0001)
    #expect(m.currentSpec.frame.height == 32 + m.stretch)
    #expect(m.send(.scroll(dx: 100, dy: 25, phase: .changed)) == [.haptic(.alignment)])
    #expect(m.presentation == .expanded(.pinned, .now))
    #expect(m.stretch == 0)
    #expect(m.send(.scroll(dx: 0, dy: -100, phase: .changed)).isEmpty)
    #expect(m.presentation == .expanded(.pinned, .now))
    _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
    #expect(m.send(.scroll(dx: 0, dy: -40, phase: .began)) == [.haptic(.alignment)])
    #expect(m.presentation == .idle)
    #expect(m.send(.scroll(dx: 0, dy: 100, phase: .changed)).isEmpty)
    #expect(m.presentation == .idle)
}

@Test func r11UncommittedSwipeResetsOnEndOrCancellation() throws {
    for phase: ScrollPhase in [.ended, .cancelled] {
        var m = try machine()
        _ = m.send(.scroll(dx: 0, dy: 20, phase: .began))
        #expect(m.stretch > 0)
        #expect(m.send(.scroll(dx: 0, dy: 0, phase: phase)).isEmpty)
        #expect(m.stretch == 0)
        #expect(m.presentation == .idle)
        #expect(m.send(.scroll(dx: 0, dy: 100, phase: .changed)).isEmpty)
    }
}

@Test func r12HorizontalSwipeClampsAndRemembersTab() throws {
    var m = try machine()
    hoverOpen(&m)
    #expect(m.send(.scroll(dx: 40, dy: 0, phase: .began)).isEmpty)
    #expect(m.presentation == .expanded(.hover, .now))
    _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
    #expect(m.send(.scroll(dx: -10, dy: 0, phase: .began)).isEmpty)
    #expect(m.send(.scroll(dx: -30, dy: -100, phase: .changed)) == [.haptic(.alignment)])
    #expect(m.presentation == .expanded(.hover, .clipboard))
    #expect(m.lastTab == .clipboard)
    #expect(m.send(.scroll(dx: -100, dy: 0, phase: .changed)).isEmpty)
    #expect(m.presentation == .expanded(.hover, .clipboard))
    _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
    #expect(m.send(.scroll(dx: -40, dy: 0, phase: .began)) == [.haptic(.alignment)])
    #expect(m.presentation == .expanded(.hover, .shelf))
    _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
    #expect(m.send(.scroll(dx: -40, dy: 0, phase: .began)) == [.haptic(.alignment)])
    #expect(m.lastTab == .menuBar)
    _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
    #expect(m.send(.scroll(dx: -40, dy: 0, phase: .began)).isEmpty)
    #expect(m.lastTab == .menuBar)
    _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
    #expect(m.send(.scroll(dx: 40, dy: 0, phase: .began)) == [.haptic(.alignment)])
    #expect(m.lastTab == .shelf)
    _ = m.send(.escape)
    _ = m.send(.click(inside))
    #expect(m.presentation == .expanded(.pinned, .shelf))
    #expect(m.send(.selectTab(.now)).isEmpty)
    #expect(m.lastTab == .now)
    #expect(m.presentation == .expanded(.pinned, .now))
}

@Test func r13ActivityUpdatesRestAndDefersWhileAnticipatingOrExpanded() throws {
    var m = try machine()
    #expect(m.send(.activityChanged(isLive: true)).isEmpty)
    #expect(m.presentation == .compact)
    _ = m.send(.activityChanged(isLive: false))
    #expect(m.presentation == .idle)
    _ = m.send(.pointerMoved(inside, time: 0, buttonsDown: false))
    _ = m.send(.timerFired(.anticipation))
    _ = m.send(.activityChanged(isLive: true))
    #expect(m.presentation == .anticipation(compactUnderneath: false))
    #expect(m.hasLiveActivity)
    _ = m.send(.timerFired(.dwellOpen))
    #expect(m.presentation == .expanded(.hover, .now))
    _ = m.send(.escape)
    #expect(m.presentation == .compact)
    _ = m.send(.click(inside))
    _ = m.send(.activityChanged(isLive: false))
    #expect(m.presentation == .expanded(.pinned, .now))
    _ = m.send(.escape)
    #expect(m.presentation == .idle)
}

@Test func r14FullScreenSuppressesHoverClickAndSwipe() throws {
    var m = try machine()
    _ = m.send(.activityChanged(isLive: true))
    _ = m.send(.pointerMoved(inside, time: 0, buttonsDown: false))
    #expect(m.send(.fullScreenChanged(true)) == [.cancel(.anticipation), .cancel(.dwellOpen)])
    #expect(m.presentation == .idle)
    #expect(m.isFullScreen && m.hasLiveActivity)
    #expect(m.send(.pointerMoved(inside, time: 1, buttonsDown: false)).isEmpty)
    #expect(m.send(.timerFired(.dwellOpen)).isEmpty)
    #expect(m.send(.click(inside)).isEmpty)
    _ = m.send(.escape)
    #expect(m.presentation == .idle)
    #expect(m.send(.scroll(dx: 0, dy: 40, phase: .began)).isEmpty)
    #expect(m.presentation == .idle)
    _ = m.send(.collapseTapped)
    #expect(m.presentation == .idle)
    _ = m.send(.fullScreenChanged(false))
    #expect(m.presentation == .compact)
}

@Test func r14FullScreenCancelsFastSettleAndClosesPinnedIsland() throws {
    var m = try machine()
    _ = m.send(.pointerMoved(outside, time: 0, buttonsDown: false))
    _ = m.send(.pointerMoved(inside, time: 0.01, buttonsDown: false))
    #expect(m.send(.fullScreenChanged(true)) == [.cancel(.settle)])
    #expect(m.send(.timerFired(.settle)).isEmpty)
    _ = m.send(.click(inside))
    #expect(m.send(.fullScreenChanged(false)).isEmpty)
    _ = m.send(.togglePinned)
    #expect(m.presentation == .expanded(.pinned, .now))
    #expect(m.send(.fullScreenChanged(true)).isEmpty)
    #expect(m.presentation == .idle)
}

@Test func compactStyleUpdatesCurrentSpecAndCustomConfigDrivesTimers() throws {
    var config = InteractionConfig()
    config.anticipationDelay = 0.2
    config.hoverOpenDwell = 0.5
    var m = IslandStateMachine(geometry: try milestoneGeometry(), config: config)
    _ = m.send(.activityChanged(isLive: true))
    #expect(m.send(.compactStyleChanged(.chin)).isEmpty)
    #expect(m.presentation == .compact)
    #expect(m.currentSpec.frame.height == 54)
    #expect(m.send(.pointerMoved(CGPoint(x: 756, y: 930), time: 0, buttonsDown: false))
            == [.schedule(.anticipation, after: 0.2), .schedule(.dwellOpen, after: 0.5)])
}

// Regression (integration): a timestamp earlier than the previous sample must not read as infinite speed.
@Test func backwardsClockIsTreatedAsFirstSample() {
    let g = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                          leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                          rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), safeAreaTop: 32)!
    var m = IslandStateMachine(geometry: g)
    _ = m.send(.pointerMoved(CGPoint(x: 100, y: 100), time: 5, buttonsDown: false))
    let e = m.send(.pointerMoved(CGPoint(x: 756, y: 965), time: 1, buttonsDown: false))
    #expect(e.contains(.schedule(.dwellOpen, after: 0.3)))
}

// Regression (Codex review M1 #11): dragging out of a hover-opened island and releasing without
// moving again must still close it.
@Test func dragOutOfHoverIslandStillSchedulesClose() {
    let g = NotchGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982),
                          leftAuxRect: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                          rightAuxRect: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), safeAreaTop: 32)!
    var m = IslandStateMachine(geometry: g)
    _ = m.send(.pointerMoved(CGPoint(x: 756, y: 965), time: 1, buttonsDown: false))
    _ = m.send(.timerFired(.dwellOpen))
    let e = m.send(.pointerMoved(CGPoint(x: 100, y: 500), time: 2, buttonsDown: true))
    #expect(e.contains(.schedule(.exitGrace, after: 0.24)))
    _ = m.send(.timerFired(.exitGrace))
    #expect(m.presentation == .idle)
}

@Test func fileDragCancelsDwellAndResistsOtherInput() throws {
    var m = try machine()
    _ = m.send(.pointerMoved(inside, time: 0, buttonsDown: false))
    #expect(m.send(.fileDragApproached) == [.cancel(.anticipation), .cancel(.dwellOpen)])
    #expect(m.presentation == .dropTarget)
    _ = m.send(.transient(.volume(level: 0.5, muted: false)))
    _ = m.send(.timerFired(.dwellOpen))
    _ = m.send(.click(inside))
    _ = m.send(.pointerMoved(outside, time: 1, buttonsDown: true))
    _ = m.send(.activityChanged(isLive: true))
    #expect(m.presentation == .dropTarget)
    _ = m.send(.fileDragExited)
    #expect(m.presentation == .compact)
}

@Test func fileDropPinsShelfAndCancelledDragRestoresTab() throws {
    var m = try machine()
    _ = m.send(.click(inside))
    _ = m.send(.fileDragApproached)
    _ = m.send(.fileDragExited)
    #expect(m.presentation == .expanded(.pinned, .now))
    _ = m.send(.fileDragApproached)
    _ = m.send(.filesDropped)
    #expect(m.presentation == .expanded(.pinned, .shelf))
    #expect(m.lastTab == .shelf)
}

@Test func fileDragLayoutStaysInsideNotchWidth() throws {
    var m = try machine()
    let idle = m.currentSpec
    _ = m.send(.fileDragApproached)
    #expect(m.currentSpec.frame.width == idle.frame.width)
    #expect(m.currentSpec.frame.maxY == idle.frame.maxY)
    #expect(m.currentSpec.frame.height > idle.frame.height)
    #expect(m.currentSpec.earRadius == 0)
}

@Test func preferencesApplyLiveToDwellAndPopups() throws {
    var m = try machine()
    _ = m.send(.pointerMoved(inside, time: 0, buttonsDown: false))
    var settings = AppSettings()
    settings.hoverDelay = 0.7
    settings.setPopup(.brightness, enabled: false)
    #expect(m.send(.preferencesChanged(settings.interaction, disabledPopups: settings.disabledPopups)) == [.cancel(.anticipation), .cancel(.dwellOpen)])
    #expect(m.send(.pointerMoved(inside, time: 1, buttonsDown: false)) == [.schedule(.anticipation, after: 0.1), .schedule(.dwellOpen, after: 0.7)])
    _ = m.send(.transient(.brightness(level: 0.5)))
    #expect(m.currentTransient == nil)
    _ = m.send(.transient(.volume(level: 0.5, muted: false)))
    #expect(m.presentation == .transient(.volume))
    settings.setPopup(.volume, enabled: false)
    _ = m.send(.preferencesChanged(settings.interaction, disabledPopups: settings.disabledPopups))
    #expect(m.presentation == .idle)
    #expect(m.currentTransient == nil)
}

@Test func shortcutOpensOverPassiveHUDAndNeverDismissesADragIntoAnotherTab() throws {
    var m = try machine()
    _ = m.send(.selectTab(.shelf))
    _ = m.send(.transient(.timerFinished(label: "Tea")))
    #expect(m.send(.togglePinned) == [.cancel(.transientExpire)])
    #expect(m.presentation == .expanded(.pinned, .shelf))
    _ = m.send(.togglePinned)
    #expect(m.presentation == .idle)
    _ = m.send(.fileDragApproached)
    _ = m.send(.togglePinned)
    #expect(m.presentation == .dropTarget)
    _ = m.send(.fullScreenChanged(true))
    _ = m.send(.filesDropped)
    _ = m.send(.fileDragApproached)
    #expect(m.presentation == .idle)
}

@Test func floatingIslandSwipesThroughClipboardToShelf() {
    let g = NotchGeometry(floatingOn: CGRect(x: 0, y: 0, width: 1920, height: 1080), menuBarInset: 24)
    var m = IslandStateMachine(geometry: g)
    _ = m.send(.togglePinned)
    _ = m.send(.scroll(dx: -60, dy: 0, phase: .began))
    #expect(m.presentation == .expanded(.pinned, .clipboard))
    _ = m.send(.selectTab(.menuBar))   // 0.8.1: the pill has the Menu Bar tab, for tucked icons
    #expect(m.presentation == .expanded(.pinned, .menuBar))
}

@Test func cancelledDropRestoresHoverExitGrace() throws {
    var m = try machine()
    _ = m.send(.pointerMoved(inside, time: 0, buttonsDown: false))
    _ = m.send(.timerFired(.dwellOpen))
    #expect(m.presentation == .expanded(.hover, .now))
    _ = m.send(.fileDragApproached)
    _ = m.send(.pointerMoved(outside, time: 1, buttonsDown: true))
    #expect(m.send(.fileDragExited) == [.schedule(.exitGrace, after: 0.24)])
    #expect(m.presentation == .expanded(.hover, .now))
    _ = m.send(.timerFired(.exitGrace))
    #expect(m.presentation == .idle)
}

@Test func cancelledDropInsideRestoresHoverWithoutExitTimer() throws {
    var m = try machine()
    _ = m.send(.pointerMoved(inside, time: 0, buttonsDown: false))
    _ = m.send(.timerFired(.dwellOpen))
    _ = m.send(.pointerMoved(outside, time: 1, buttonsDown: true))
    #expect(m.send(.fileDragApproached) == [.cancel(.exitGrace)])
    _ = m.send(.pointerMoved(inside, time: 2, buttonsDown: true))
    #expect(m.send(.escape).isEmpty)
    #expect(m.presentation == .expanded(.hover, .now))
    _ = m.send(.timerFired(.exitGrace))
    #expect(m.presentation == .expanded(.hover, .now))
}

@Test func escapeDuringSwipeCannotReopenTheDismissedIsland() throws {
    var m = try machine()
    _ = m.send(.togglePinned)
    _ = m.send(.scroll(dx: 0, dy: 20, phase: .began))
    _ = m.send(.escape)
    _ = m.send(.scroll(dx: 0, dy: 30, phase: .changed))
    _ = m.send(.scroll(dx: 0, dy: 5, phase: .ended))
    #expect(m.presentation == .idle)
    #expect(m.stretch == 0)
    _ = m.send(.scroll(dx: 0, dy: 45, phase: .began))
    #expect(m.presentation == .expanded(.pinned, .now))
}

@Test func desktopPointerSamplesStillCancelDwellAndCarrySpeedOnReentry() throws {
    var m = try machine()
    #expect(m.send(.pointerMoved(inside, time: 0, buttonsDown: false)) == dwell)
    let exit = m.send(.pointerMoved(outside, time: 0.01, buttonsDown: false))
    #expect(exit.contains(.cancel(.dwellOpen)))
    #expect(m.send(.timerFired(.dwellOpen)).isEmpty)
    #expect(m.send(.pointerMoved(outside, time: 10, buttonsDown: false)).isEmpty)
    #expect(m.send(.pointerMoved(inside, time: 10.01, buttonsDown: false)) == [.schedule(.settle, after: 0.05)])
}
