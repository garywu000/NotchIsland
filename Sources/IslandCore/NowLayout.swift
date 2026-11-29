import Foundation

/// How the agents card is laid out in the Now tab: one grouped card, active agents as rows, and
/// finished ones folded into a single summary row once they would crowd the active ones.
public struct AgentGroupLayout: Equatable, Sendable {
    /// Rows drawn individually, most urgent first.
    public var rows: [AgentSession]
    /// Finished sessions folded into one summary row (empty when nothing is folded).
    public var folded: [AgentSession]
    /// Sessions not shown at all (only when more than `maxRows` agents are active).
    public var hiddenCount: Int

    /// Active agents drawn as rows; more than this become the "N more agents" footer.
    public static let maxRows = 3

    /// `expandFinished` is the user's tap on the summary line: every finished agent is listed.
    public init(sessions: [AgentSession], expandFinished: Bool = false) {
        let ordered = sessions.sorted {
            (Self.rank($0.state), $1.updatedAt) < (Self.rank($1.state), $0.updatedAt)
        }
        let active = ordered.filter { !$0.state.isFinished }
        let finished = ordered.filter { $0.state.isFinished }

        // Active agents are capped on their own; results never count as overflow.
        rows = Array(active.prefix(Self.maxRows))
        hiddenCount = active.count - rows.count
        if finished.count == 1 || (expandFinished && !finished.isEmpty) {
            rows += finished   // one result, or the user asked to see each one
            folded = []
        } else {
            folded = finished   // two or more results share one line
        }
    }

    /// Lines the card occupies (rows, the summary row, the "more" footer).
    public var lineCount: Int { rows.count + (folded.isEmpty ? 0 : 1) + (hiddenCount > 0 ? 1 : 0) }

    static func rank(_ s: AgentState) -> Int {
        switch s { case .needsInput: 0; case .working: 1; case .failed: 2; case .done: 3 }
    }
}

/// When the Now tab is busy, the player gives up its tall layout so everything fits the card
/// without scrolling.
public enum NowTabDensity {
    /// Other lines that compete with the player: the in-use row, timers, events, script
    /// activities and each line of the agents card.
    public static func condensePlayer(otherLines: Int) -> Bool { otherLines >= 2 }
}
