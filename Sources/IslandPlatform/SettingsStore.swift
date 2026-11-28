import Foundation
import IslandCore

@MainActor @Observable
public final class SettingsStore {
    public var value: AppSettings {
        didSet {
            guard oldValue != value else { return }
            save()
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
            do { value = try AppSettings.decode(Data(contentsOf: file)) }
            catch { value = .init(); self.error = "Settings could not be loaded: \(error.localizedDescription)" }
        } else { value = .init() }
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
