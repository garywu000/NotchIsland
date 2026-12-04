import Foundation

/// Every word the M9a pop-ups say, in one tested place (design review #12).
public enum SystemAlertCopy {
    public enum Tint: Sendable, Equatable { case orange, yellow, red }
    public enum Action: Sendable, Equatable { case details, show, quit }

    /// The stuck-app title split so a long app name truncates and the reason never does (visual QA #2).
    public static let stuckAppReason = " is using high CPU"

    /// A long app name takes the whole title line and the reason moves to the subtitle (visual QA r2 #2).
    public static func stuckNameOnly(_ app: AlertApp) -> Bool { app.name.count > 16 }

    public static func title(_ alert: SystemAlert) -> String {
        switch alert {
        case let .thermal(level, _): level == .critical ? "Your Mac is very hot" : "Your Mac is running hot"
        case let .memory(pressure, _): pressure == .critical ? "Memory is critically low" : "Memory is running low"
        case let .stuckApp(app, _): stuckNameOnly(app) ? app.name : app.name + stuckAppReason
        }
    }

    public static func subtitle(_ alert: SystemAlert) -> String {
        switch alert {
        case let .thermal(_, top): top.map { "\($0.name) is using the most power" } ?? "Apps may slow while it cools"
        case let .memory(_, top): top.map { "\($0.name) is using the most" } ?? "Quit apps you’re not using"
        case let .stuckApp(app, percent):
            stuckNameOnly(app) ? "High CPU · \(percent)% for 2+ min" : "\(percent)% CPU for over 2 min"
        }
    }

    /// One short line for the 28 pt banner shown while the island is open.
    public static func banner(_ alert: SystemAlert) -> String {
        switch alert {
        case let .thermal(level, top):
            (level == .critical ? "Mac very hot" : "Mac running hot") + (top.map { " · \($0.name)" } ?? "")
        case let .memory(pressure, top):
            (pressure == .critical ? "Memory critically low" : "Low memory") + (top.map { " · \($0.name)" } ?? "")
        case let .stuckApp(app, percent): "\(app.name) · \(percent)% CPU"
        }
    }

    public static func symbol(_ alert: SystemAlert) -> String {
        switch alert {
        case .thermal: "thermometer.high"
        case .memory: "memorychip"
        case .stuckApp: "flame.fill"
        }
    }

    public static func tint(_ alert: SystemAlert) -> Tint {
        switch alert {
        case let .thermal(level, _): level == .critical ? .red : .orange
        case let .memory(pressure, _): pressure == .critical ? .red : .yellow
        case .stuckApp: .orange
        }
    }

    /// The app a Quit button would act on: never the frontmost app (design review #3).
    public static func quitTarget(_ alert: SystemAlert) -> AlertApp? {
        switch alert {
        case .thermal: nil
        case let .memory(_, top): top.flatMap { $0.isFrontmost ? nil : $0 }
        case let .stuckApp(app, _): app.isFrontmost ? nil : app
        }
    }

    /// Buttons left to right: the safe action first, Quit (if any) last; the close button is separate.
    public static func actions(_ alert: SystemAlert) -> [Action] {
        let safe: Action = if case .stuckApp = alert { .show } else { .details }
        return quitTarget(alert) == nil ? [safe] : [safe, .quit]
    }

    public static func label(_ action: Action) -> String {
        switch action { case .details: "Details"; case .show: "Show"; case .quit: "Quit" }
    }

    public static func accessibilityLabel(_ action: Action, alert: SystemAlert) -> String {
        switch action {
        case .details: return "Open Activity Monitor"
        case .show: if case let .stuckApp(app, _) = alert { return "Show \(app.name)" }; return "Show"
        case .quit: return quitTarget(alert).map { "Quit \($0.name)" } ?? "Quit"
        }
    }

    public static func announcement(_ alert: SystemAlert) -> String { "\(title(alert)). \(subtitle(alert))" }

    /// Fits the 272 pt notice; the app is brought forward too, so a Save sheet explains itself.
    /// A long name would push "didn’t quit" out of the pill, so it falls back to "The app".
    public static func didNotQuit(_ app: AlertApp) -> String {
        (app.name.count > 24 ? "The app" : app.name) + " didn’t quit"
    }

    /// Desktop labels are kept short enough to sit beside the dots in the 224 pt pill.
    public static let spaceLabelMaxLength = 10

    // MARK: Caps Lock and desktops

    public static func capsLock(on: Bool) -> String { on ? "Caps Lock On" : "Caps Lock Off" }

    /// The pill's text: a label replaces "Desktop N" (the dots already show the number).
    public static func space(index: Int, label: String?) -> String {
        if let label = label?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty { return label }
        return "Desktop \(index)"
    }

    public static func spaceAnnouncement(index: Int, label: String?) -> String {
        let trimmed = label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "Desktop \(index)" : "Desktop \(index), \(trimmed)"
    }

    /// Up to 6 desktops show dots (they fit beside "Desktop 6" in the 224 pt pill); more show "n / count".
    public static func spaceUsesDots(count: Int) -> Bool { (1...6).contains(count) }
}
