import AppIntents
import AppKit
import Foundation
import IslandCore

// 0.10.0: profiles and messages from Shortcuts, and profiles that follow a macOS Focus (System Settings → Focus →
// a Focus → Focus Filters → Notch Island). No intent opens a window.

/// A profile as Shortcuts and Focus filters see it. "Default" is the look you have with no profile on.
struct IslandProfileEntity: AppEntity, Identifiable {
    static let defaultID = "default"
    let id: String
    let name: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Notch Island Profile"
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
    static let defaultQuery = IslandProfileQuery()

    static let standard = IslandProfileEntity(id: defaultID, name: "Default")

    /// Nil for Default.
    var profileID: UUID? { id == Self.defaultID ? nil : UUID(uuidString: id) }

    @MainActor static func all(in settings: AppSettings) -> [IslandProfileEntity] {
        [standard] + settings.profiles.map { IslandProfileEntity(id: $0.id.uuidString, name: $0.name) }
    }
}

struct IslandProfileQuery: EntityQuery, EntityStringQuery {
    func entities(for identifiers: [String]) async throws -> [IslandProfileEntity] {
        let all = try await IslandProfileQuery.current()
        return identifiers.compactMap { id in all.first { $0.id == id } }
    }

    func suggestedEntities() async throws -> [IslandProfileEntity] { try await IslandProfileQuery.current() }

    func entities(matching string: String) async throws -> [IslandProfileEntity] {
        let key = string.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return try await IslandProfileQuery.current().filter { $0.name.lowercased().contains(key) }
    }

    @MainActor private static func current() async throws -> [IslandProfileEntity] {
        let hub = try await IslandIntents.readyHub()
        return IslandProfileEntity.all(in: hub.settings)
    }
}

enum ProfileIntentError: Error, CustomLocalizedStringResourceConvertible {
    case missing(String)
    var localizedStringResource: LocalizedStringResource {
        switch self {
        case let .missing(name): "There's no Notch Island profile called \(name) anymore."
        }
    }
}

struct SetIslandProfile: AppIntent {
    static let title: LocalizedStringResource = "Set Notch Island Profile"
    static let description = IntentDescription("Switches Notch Island to one of your profiles, or back to Default.")
    static let openAppWhenRun = false

    @Parameter(title: "Profile")
    var profile: IslandProfileEntity

    static var parameterSummary: some ParameterSummary { Summary("Switch Notch Island to \(\.$profile)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        let hub = try await IslandIntents.readyHub()
        guard hub.switchProfile(to: profile.profileID) else { throw ProfileIntentError.missing(profile.name) }
        return .result()
    }
}

/// Picks a profile while a Focus is on. macOS runs it again with no profile when the Focus ends, which goes back
/// to Default.
struct IslandFocusFilter: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Notch Island Profile"
    static let description: IntentDescription? = IntentDescription("Switch Notch Island to a profile while this Focus is on.")

    @Parameter(title: "Profile")
    var profile: IslandProfileEntity?

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(profile?.name ?? "Default")", subtitle: "Notch Island profile")
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        let hub = try await IslandIntents.readyHub()
        // A profile deleted since the Focus was set up falls back to Default rather than failing the Focus.
        if !hub.switchProfile(to: profile?.profileID) { hub.switchProfile(to: nil) }
        return .result()
    }
}

struct ShowOnIsland: AppIntent {
    static let title: LocalizedStringResource = "Show on Notch Island"
    static let description = IntentDescription("Shows a short message in Notch Island for a few seconds.")
    static let openAppWhenRun = false

    @Parameter(title: "Message")
    var message: String

    @Parameter(title: "SF Symbol", description: "The name of an SF Symbol, like bell.fill or checkmark.circle.fill.",
               default: "bell.fill")
    var symbol: String

    static var parameterSummary: some ParameterSummary { Summary("Show \(\.$message) on Notch Island") { \.$symbol } }

    @MainActor
    func perform() async throws -> some IntentResult {
        let hub = try await IslandIntents.readyHub()
        let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .result() }
        let name = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        hub.island?.showTransient(.notice(title: String(text.prefix(80)), symbol: valid ? name : "bell.fill"))
        return .result()
    }
}
