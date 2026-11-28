import Foundation

/// The versioned, portable portion of preferences. System permissions and login
/// item registration are queried live rather than persisted as claims of access.
public struct AppSettings: Codable, Sendable, Equatable {
    public var version = 1
    public var hoverDelay: Double = 0.3
    public var disabledPopups: Set<String> = []
    public var nowPlayingEnabled = true
    public var onboardingCompleted = false
    public var externalPillEnabled = false

    public init() {}

    public func shows(_ kind: TransientKind) -> Bool {
        !disabledPopups.contains(kind.rawValue)
    }

    public mutating func setPopup(_ kind: TransientKind, enabled: Bool) {
        if enabled { disabledPopups.remove(kind.rawValue) }
        else { disabledPopups.insert(kind.rawValue) }
    }

    public var interaction: InteractionConfig {
        var config = InteractionConfig()
        config.hoverOpenDwell = min(1, max(0.15, hoverDelay))
        config.anticipationDelay = min(config.anticipationDelay, config.hoverOpenDwell / 2)
        return config
    }

    public static func decode(_ data: Data) throws -> Self {
        let settings = try JSONDecoder().decode(Self.self, from: data)
        guard settings.version == 1 else { throw CocoaError(.fileReadCorruptFile) }
        return settings
    }
}
