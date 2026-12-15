import AppIntents
import Foundation
import IslandCore

// Siri, Spotlight and Shortcuts control the island's timer. Everything Siri says comes from
// IslandCore.TimerSpeech so the copy is tested in one place. No intent opens a window.

/// Where the intents find the running app. Set at launch; intents wait briefly for it on a cold start.
@MainActor
enum IslandIntents {
    static weak var hub: ActivityHub?

    static func readyHub() async throws -> ActivityHub {
        for _ in 0..<20 {   // up to ~2 s while the app finishes launching
            if let hub { return hub }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw IslandIntentError.notReady
    }
}

enum IslandIntentError: Error, CustomLocalizedStringResourceConvertible {
    case notReady, invalidDuration

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .notReady: LocalizedStringResource(stringLiteral: TimerSpeech.notReady)
        case .invalidDuration: LocalizedStringResource(stringLiteral: TimerSpeech.invalidDuration)
        }
    }
}

/// Common lengths, so one sentence works: "Start a 10 minute timer in Notch Island".
/// (A shortcut phrase can only carry a fixed set of values; any other length is asked for.)
enum TimerPreset: Int, AppEnum {
    case one = 1, two = 2, three = 3, four = 4, five = 5, ten = 10, fifteen = 15, twenty = 20,
         twentyFive = 25, thirty = 30, fortyFive = 45, sixty = 60

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Timer Length"
    static let caseDisplayRepresentations: [TimerPreset: DisplayRepresentation] = [
        .one: DisplayRepresentation(title: "1 minute", synonyms: ["one minute", "a minute", "1 min", "1-minute", "sixty seconds"]),
        .two: DisplayRepresentation(title: "2 minutes", synonyms: ["two minutes", "2 minute", "two minute", "2 min", "2-minute"]),
        .three: DisplayRepresentation(title: "3 minutes", synonyms: ["three minutes", "3 minute", "three minute", "3 min", "3-minute"]),
        .four: DisplayRepresentation(title: "4 minutes", synonyms: ["four minutes", "4 minute", "four minute", "4 min", "4-minute"]),
        .five: DisplayRepresentation(title: "5 minutes", synonyms: ["five minutes", "5 minute", "five minute", "5 min", "5-minute"]),
        .ten: DisplayRepresentation(title: "10 minutes", synonyms: ["ten minutes", "10 minute", "ten minute", "10 min", "10-minute"]),
        .fifteen: DisplayRepresentation(title: "15 minutes", synonyms: ["fifteen minutes", "15 minute", "fifteen minute", "15 min", "15-minute", "a quarter hour", "quarter of an hour"]),
        .twenty: DisplayRepresentation(title: "20 minutes", synonyms: ["twenty minutes", "20 minute", "twenty minute", "20 min", "20-minute"]),
        .twentyFive: DisplayRepresentation(title: "25 minutes", synonyms: ["twenty-five minutes", "25 minute", "twenty-five minute", "25 min", "25-minute"]),
        .thirty: DisplayRepresentation(title: "30 minutes", synonyms: ["thirty minutes", "30 minute", "thirty minute", "30 min", "30-minute", "half an hour", "half hour", "a half hour"]),
        .fortyFive: DisplayRepresentation(title: "45 minutes", synonyms: ["forty-five minutes", "45 minute", "forty-five minute", "45 min", "45-minute"]),
        .sixty: DisplayRepresentation(title: "1 hour", synonyms: ["one hour", "an hour", "60 minutes", "sixty minutes", "1-hour"]),
    ]
}


struct StartIslandTimer: AppIntent {
    static let title: LocalizedStringResource = "Start Timer"
    static let description = IntentDescription("Starts a countdown in Notch Island.")
    static let openAppWhenRun = false

    @Parameter(title: "Length")
    var preset: TimerPreset?

    @Parameter(title: "Duration", requestValueDialog: "For how long?")
    var duration: Measurement<UnitDuration>?

    @Parameter(title: "Name")
    var name: String?

    /// Shortcuts automations can replace a running timer without being asked.
    @Parameter(title: "Replace Existing Timer", default: false)
    var replaceExisting: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Start a \(\.$duration) timer named \(\.$name)") {
            \.$preset
            \.$replaceExisting
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let hub = try await IslandIntents.readyHub()
        let seconds: TimeInterval
        if let duration {
            seconds = duration.converted(to: .seconds).value
        } else if let preset {
            seconds = TimeInterval(preset.rawValue * 60)
        } else {
            seconds = try await $duration.requestValue("For how long?").converted(to: .seconds).value
        }
        guard TimerSpeech.isValid(seconds) else { throw IslandIntentError.invalidDuration }

        // A timer that has just run out finishes first (its sound and pop-up), rather than being replaced.
        hub.reconcileTimer()
        // Ask before replacing. The answer must be about the timer that's still there: another Shortcut can
        // start one while Siri waits, so ask again if it changed (Codex review r1 #1).
        while !replaceExisting, let current = hub.currentTimer, current.remaining(at: .now) > 0 {
            let replace = IntentChoiceOption(title: "Replace")
            let keep = IntentChoiceOption(title: "Keep")   // an answer, not a cancel: the Shortcut goes on
            let prompt = TimerSpeech.replacePrompt(current: current, at: .now, newDuration: seconds)
            // Errors (cancelled, can't ask in an unattended Shortcut) propagate: only "Keep" means keep.
            let choice = try await requestChoice(between: [replace, keep], dialog: IntentDialog(stringLiteral: prompt))
            guard choice == replace else {
                return .result(dialog: IntentDialog(stringLiteral: TimerSpeech.kept(label: current.label)))
            }
            hub.reconcileTimer()
            if hub.currentTimer?.id == current.id { break }   // still the one the user agreed to replace
        }
        let label = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        hub.startTimer(seconds, label: label)
        return .result(dialog: IntentDialog(stringLiteral: TimerSpeech.started(duration: seconds, label: label)))
    }
}

struct PauseIslandTimer: AppIntent {
    static let title: LocalizedStringResource = "Pause Timer"
    static let description = IntentDescription("Pauses the Notch Island timer.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let hub = try await IslandIntents.readyHub()
        guard let timer = hub.currentTimer else { return .result(dialog: IntentDialog(stringLiteral: TimerSpeech.noTimer)) }
        if timer.isPaused { return .result(dialog: IntentDialog(stringLiteral: TimerSpeech.alreadyPaused)) }
        hub.pauseResumeTimer()
        guard let paused = hub.currentTimer, paused.isPaused else {   // it was due: finishing beat the pause
            return .result(dialog: IntentDialog(stringLiteral: TimerSpeech.noTimer))
        }
        return .result(dialog: IntentDialog(stringLiteral: TimerSpeech.paused(remaining: paused.remaining(at: .now), label: paused.label)))
    }
}

struct ResumeIslandTimer: AppIntent {
    static let title: LocalizedStringResource = "Resume Timer"
    static let description = IntentDescription("Resumes a paused Notch Island timer.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let hub = try await IslandIntents.readyHub()
        guard let timer = hub.currentTimer else { return .result(dialog: IntentDialog(stringLiteral: TimerSpeech.noTimer)) }
        guard timer.isPaused else { return .result(dialog: IntentDialog(stringLiteral: TimerSpeech.alreadyRunning)) }
        hub.pauseResumeTimer()
        let left = hub.currentTimer?.remaining(at: .now) ?? 0
        return .result(dialog: IntentDialog(stringLiteral: TimerSpeech.resumed(remaining: left, label: timer.label)))
    }
}

struct CancelIslandTimer: AppIntent {
    static let title: LocalizedStringResource = "Cancel Timer"
    static let description = IntentDescription("Cancels the Notch Island timer.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let hub = try await IslandIntents.readyHub()
        guard let timer = hub.currentTimer else { return .result(dialog: IntentDialog(stringLiteral: TimerSpeech.noTimer)) }
        hub.cancelTimer()
        return .result(dialog: IntentDialog(stringLiteral: TimerSpeech.cancelled(label: timer.label)))
    }
}

struct IslandTimerStatus: AppIntent {
    static let title: LocalizedStringResource = "Check Timer"
    static let description = IntentDescription("Says how much time is left on the Notch Island timer.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let hub = try await IslandIntents.readyHub()
        return .result(dialog: IntentDialog(stringLiteral: TimerSpeech.status(hub.currentTimer, at: .now)))
    }
}

struct IslandShortcuts: AppShortcutsProvider {
    static let shortcutTileColor: ShortcutTileColor = .orange

    @AppShortcutsBuilder
    static var appShortcuts: [AppShortcut] {
        // Siri matches these templates (with the app's name) rather than free speech, so they cover the ways
        // people actually ask: "use Notch Island to set a timer for 1 minute", "set a 5 minute Notch Island timer"…
        AppShortcut(intent: StartIslandTimer(), phrases: [
            "Use \(.applicationName) to set a timer for \(\.$preset)",
            "Use \(.applicationName) to start a timer for \(\.$preset)",
            "Use \(.applicationName) to set a \(\.$preset) timer",
            "Set a timer for \(\.$preset) in \(.applicationName)",
            "Set a timer for \(\.$preset) with \(.applicationName)",
            "Start a timer for \(\.$preset) in \(.applicationName)",
            "Start a \(\.$preset) timer in \(.applicationName)",
            "Set a \(\.$preset) timer in \(.applicationName)",
            "Start a \(\.$preset) \(.applicationName) timer",
            "Set a \(\.$preset) \(.applicationName) timer",
            "\(.applicationName) timer for \(\.$preset)",
            "Ask \(.applicationName) to set a timer for \(\.$preset)",
            "Use \(.applicationName) to set a timer",
            "Use \(.applicationName) to start a timer",
            "Start a timer in \(.applicationName)",
            "Set a timer in \(.applicationName)",
            "Start a \(.applicationName) timer",
            "Set a \(.applicationName) timer",
        ], shortTitle: "Start Timer", systemImageName: "timer")
        AppShortcut(intent: PauseIslandTimer(), phrases: [
            "Pause my \(.applicationName) timer",
            "Pause the timer in \(.applicationName)",
        ], shortTitle: "Pause Timer", systemImageName: "pause.circle")
        AppShortcut(intent: ResumeIslandTimer(), phrases: [
            "Resume my \(.applicationName) timer",
            "Resume the timer in \(.applicationName)",
        ], shortTitle: "Resume Timer", systemImageName: "play.circle")
        AppShortcut(intent: CancelIslandTimer(), phrases: [
            "Cancel my \(.applicationName) timer",
            "Stop my \(.applicationName) timer",
            "Cancel the timer in \(.applicationName)",
            "Cancel the \(.applicationName) timer",
        ], shortTitle: "Cancel Timer", systemImageName: "xmark.circle")
        AppShortcut(intent: IslandTimerStatus(), phrases: [
            "How much time is left in \(.applicationName)",
            "Check my \(.applicationName) timer",
            "How long is left on my \(.applicationName) timer",
            "How much time is left on my \(.applicationName) timer",
        ], shortTitle: "Check Timer", systemImageName: "hourglass")
        AppShortcut(intent: SetIslandProfile(), phrases: [
            "Switch \(.applicationName) to \(\.$profile)",
            "Use the \(\.$profile) profile in \(.applicationName)",
            "Switch \(.applicationName) profile",
        ], shortTitle: "Set Profile", systemImageName: "person.crop.square")
    }
}
