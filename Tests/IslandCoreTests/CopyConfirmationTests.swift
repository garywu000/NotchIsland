import Foundation
import Testing
@testable import IslandCore

@Suite("⌘C copy confirmation")
struct CopyConfirmationTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func onlyPlainCommandC() {
        func copy(_ c: String?, cmd: Bool = true, shift: Bool = false, opt: Bool = false, ctrl: Bool = false, rep: Bool = false) -> Bool {
            CopyDetector.isCopyShortcut(characters: c, command: cmd, shift: shift, option: opt, control: ctrl, isRepeat: rep)
        }
        #expect(copy("c"))
        #expect(copy("C"))   // Caps Lock on
        #expect(!copy("c", cmd: false))
        #expect(!copy("c", shift: true))
        #expect(!copy("c", opt: true))
        #expect(!copy("c", ctrl: true))
        #expect(!copy("c", rep: true))
        #expect(!copy("v"))
        #expect(!copy(nil))
    }

    @Test func clipboardChangeAfterShortcutConfirms() {
        var d = CopyDetector()
        d.copyPressed(changeCount: 5, at: t0)
        let r1 = d.check(changeCount: 5, at: t0.addingTimeInterval(0.05))
        #expect(!r1)
        #expect(d.isWaiting)
        let r2 = d.check(changeCount: 6, at: t0.addingTimeInterval(0.1))
        #expect(r2)
        #expect(!d.isWaiting)
        // Once only.
        let r3 = d.check(changeCount: 7, at: t0.addingTimeInterval(0.2))
        #expect(!r3)
    }

    @Test func nothingCopiedShowsNothing() {
        var d = CopyDetector()
        d.copyPressed(changeCount: 5, at: t0)
        let r4 = d.check(changeCount: 5, at: t0.addingTimeInterval(1.01))
        #expect(!r4)
        #expect(!d.isWaiting)
        let r5 = d.check(changeCount: 6, at: t0.addingTimeInterval(1.2))
        #expect(!r5)
    }

    @Test func lateChangeDoesNotCount() {
        var d = CopyDetector()
        d.copyPressed(changeCount: 5, at: t0)
        let r6 = d.check(changeCount: 6, at: t0.addingTimeInterval(1.5))
        #expect(!r6)
        #expect(!d.isWaiting)
    }

    @Test func clipboardChangeWithoutShortcutShowsNothing() {
        var d = CopyDetector()
        let r7 = d.check(changeCount: 9, at: t0)
        #expect(!r7)
    }

    @Test func pressingAgainRestartsTheWait() {
        var d = CopyDetector()
        d.copyPressed(changeCount: 5, at: t0)
        d.copyPressed(changeCount: 5, at: t0.addingTimeInterval(0.9))
        let r8 = d.check(changeCount: 6, at: t0.addingTimeInterval(1.5))
        #expect(r8)
    }

    /// ⌘C, the clipboard changes, then a click lands before the next check: the copy still counts.
    @Test func aQuickSecondGestureKeepsTheFirstBaseline() {
        var d = CopyDetector()
        d.copyPressed(changeCount: 5, at: t0)
        d.copyPressed(changeCount: 6, at: t0.addingTimeInterval(0.03))
        let confirmed = d.check(changeCount: 6, at: t0.addingTimeInterval(0.05))
        #expect(confirmed)
    }

    @Test func popupIsASmallQuietBloom() {
        let kind = TransientEvent.copied(sequence: 1).kind
        #expect(kind == .copied)
        #expect(kind.extraHeight == 6)
        #expect(kind.islandWidth < TransientKind.bluetooth.islandWidth)
        #expect(!kind.acceptsClicks)
        #expect(TransientKind.allCases.allSatisfy { $0 == .copied || $0.tier > kind.tier })
        #expect(TransientKind.duration(for: kind) == 1.0)
    }

    @Test func neverCutsAnotherPopupShort() throws {
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        _ = machine.send(.transient(.volume(level: 0.5, muted: false)))
        _ = machine.send(.transient(.copied(sequence: 1)))
        #expect(machine.currentTransient?.kind == .volume)
    }

    @Test func copyingAgainReplaysInPlace() throws {
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        _ = machine.send(.transient(.copied(sequence: 1)))
        _ = machine.send(.transient(.copied(sequence: 2)))
        #expect(machine.currentTransient == .copied(sequence: 2))
        #expect(machine.presentation == .transient(.copied))
    }

    @Test func canBeTurnedOff() {
        var settings = AppSettings()
        #expect(settings.shows(.copied))
        settings.setPopup(.copied, enabled: false)
        #expect(!settings.shows(.copied))
    }
}
