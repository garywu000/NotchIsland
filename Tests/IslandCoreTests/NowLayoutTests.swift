import Foundation
import Testing
@testable import IslandCore

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func s(_ id: String, _ state: AgentState, updated: TimeInterval = 0) -> AgentSession {
    AgentSession(id: id, kind: .claude, project: id, state: state, startedAt: now.addingTimeInterval(-600),
                 updatedAt: now.addingTimeInterval(-updated),
                 finishedAt: state.isFinished ? now.addingTimeInterval(-updated) : nil)
}

@Test func groupOneFinishedStaysARow() {
    let layout = AgentGroupLayout(sessions: [s("done", .done), s("work", .working)])
    #expect(layout.rows.map(\.id) == ["work", "done"])
    #expect(layout.folded.isEmpty && layout.hiddenCount == 0 && layout.lineCount == 2)
}

@Test func groupFoldsTwoFinishedBehindActive() {
    let layout = AgentGroupLayout(sessions: [s("a", .done, updated: 50), s("b", .failed, updated: 10),
                                             s("need", .needsInput), s("work", .working)])
    #expect(layout.rows.map(\.id) == ["need", "work"])
    #expect(layout.folded.map(\.id) == ["b", "a"])   // failed before done
    #expect(layout.lineCount == 3)
}

@Test func groupExpandRevealsEveryFinished() {
    let sessions = [s("a", .done, updated: 9), s("b", .done, updated: 1), s("w1", .working), s("w2", .working)]
    let folded = AgentGroupLayout(sessions: sessions)
    let expanded = AgentGroupLayout(sessions: sessions, expandFinished: true)
    #expect(Set(expanded.rows.map(\.id)).isSuperset(of: folded.folded.map(\.id)))
    #expect(expanded.rows.count == 4 && expanded.hiddenCount == 0 && expanded.folded.isEmpty)
}

@Test func groupOnlyFinishedFolds() {
    let layout = AgentGroupLayout(sessions: [s("a", .done, updated: 5), s("b", .done, updated: 1)])
    #expect(layout.rows.isEmpty && layout.folded.map(\.id) == ["b", "a"] && layout.lineCount == 1)
}

@Test func groupFullActiveStillShowsAFailure() {
    let sessions = (1...3).map { s("w\($0)", .working) } + [s("f", .failed)]
    let layout = AgentGroupLayout(sessions: sessions)
    #expect(layout.rows.map(\.id).contains("f") && layout.hiddenCount == 0)
}

@Test func groupCapsActiveAndCountsTheRest() {
    let sessions = (1...4).map { s("w\($0)", .working, updated: TimeInterval($0)) } + [s("d", .done)]
    let layout = AgentGroupLayout(sessions: sessions)
    #expect(layout.rows.count == AgentGroupLayout.maxRows + 1)   // three active + the single result
    #expect(layout.hiddenCount == 1 && layout.folded.isEmpty && layout.lineCount == 5)
}

@Test func playerCondensesFromTwoOtherLines() {
    #expect(!NowTabDensity.condensePlayer(otherLines: 0))
    #expect(!NowTabDensity.condensePlayer(otherLines: 1))
    #expect(NowTabDensity.condensePlayer(otherLines: 2))
}
