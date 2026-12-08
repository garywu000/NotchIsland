import Foundation

public struct FolderWatch: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID
    public var folder: String
    public var actionID: String
    public var enabled: Bool
    public var includeSubfolders: Bool

    public init(folder: String, actionID: String, enabled: Bool = true, includeSubfolders: Bool = false) {
        id = UUID()
        self.folder = folder
        self.actionID = actionID
        self.enabled = enabled
        self.includeSubfolders = includeSubfolders
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        folder = try container.decode(String.self, forKey: .folder)
        actionID = try container.decode(String.self, forKey: .actionID)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        includeSubfolders = try container.decodeIfPresent(Bool.self, forKey: .includeSubfolders) ?? false
    }
}

public enum FolderWatchRules {
    private static let downloadSuffixes = [".crdownload", ".part", ".download", ".opdownload"]
    private static let temporary = downloadSuffixes + [".partial", ".tmp", ".icloud"]

    public static func downloadDestination(for name: String) -> String? {
        let lowercase = name.lowercased()
        guard !name.hasPrefix("."), let suffix = downloadSuffixes.first(where: lowercase.hasSuffix) else { return nil }
        return String(name.dropLast(suffix.count))
    }

    public static func isCandidate(_ name: String) -> Bool {
        let lowercase = name.lowercased()
        return !name.isEmpty && !name.hasPrefix(".") && !name.hasPrefix("~$")
            && !temporary.contains(where: lowercase.hasSuffix)
    }

    public static func isReady(sizes: [Int64], stableSamples: Int = 2) -> Bool {
        guard stableSamples > 0, sizes.count >= stableSamples, let size = sizes.last, size > 0 else { return false }
        return sizes.suffix(stableSamples).allSatisfy { $0 == size }
    }
}
