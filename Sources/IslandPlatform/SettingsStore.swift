import Foundation
import IslandCore

@MainActor @Observable
public final class SettingsStore {
    public var value: AppSettings {
        didSet {
            guard oldValue != value else { return }
            save()
            publishDropActions()
            onChange?(value)
        }
    }
    public private(set) var error: String?
    @ObservationIgnored public var onChange: ((AppSettings) -> Void)?
    @ObservationIgnored private let file: URL

    public init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("NotchIsland/settings.json")) {
        self.file = file
        if FileManager.default.fileExists(atPath: file.path) {
            do {
                let (settings, migrated) = try AppSettings.decodeWithMigration(Data(contentsOf: file))
                value = settings
                if migrated { save() }
            } catch {
                value = .init()
                self.error = "Settings could not be loaded: \(error.localizedDescription)"
            }
        } else { value = .init() }
        publishDropActions()
    }

    private func publishDropActions() {
        let directory = file.deletingLastPathComponent()
        let lines = value.dropActions.filter { $0.enabled && $0.unattendedIssue == nil }
            .map { "\($0.id)\t\($0.title)\n" }.joined()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(lines.utf8).write(to: directory.appendingPathComponent("actions.txt"), options: .atomic)
        } catch { self.error = "Actions could not be published: \(error.localizedDescription)" }
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(value).write(to: file, options: .atomic)
            error = nil
        } catch { self.error = "Settings could not be saved: \(error.localizedDescription)" }
    }
}
