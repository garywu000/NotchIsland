import AppKit
import IslandCore

@MainActor @Observable public final class CameraNotesStore {
    public private(set) var notes: [CameraNote] = []
    public var activeNoteID: UUID?
    public var scratchText: String?
    public private(set) var scratchTitle = "Pasted Text"
    public private(set) var lastError: String?
    @ObservationIgnored private let file: URL
    nonisolated public static let maximumImportBytes = 256 * 1024

    public init(file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("NotchIsland/camera-notes.json")) {
        self.file = file
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        do { notes = try JSONDecoder().decode([CameraNote].self, from: Data(contentsOf: file)) }
        catch {
            let quarantine = file.appendingPathExtension("corrupt-" + UUID().uuidString)
            do { try FileManager.default.moveItem(at: file, to: quarantine); lastError = "Damaged notes were quarantined." }
            catch { lastError = "Could not quarantine damaged notes: \(error.localizedDescription)" }
        }
    }

    public var activeNote: CameraNote? { notes.first { $0.id == activeNoteID } }
    @discardableResult public func create(title: String, body: String) -> CameraNote {
        let note = CameraNote(title: Self.normalizedTitle(title), body: body)
        notes.insert(note, at: 0)
        activeNoteID = note.id
        scratchText = nil
        save()
        return note
    }
    public func update(_ note: CameraNote) {
        guard let index = notes.firstIndex(where: { $0.id == note.id }) else { return }
        var updated = note
        updated.title = Self.normalizedTitle(updated.title)
        updated.updatedAt = .now
        notes[index] = updated
        activeNoteID = updated.id
        scratchText = nil
        save()
    }
    public func delete(_ id: UUID) {
        notes.removeAll { $0.id == id }
        if activeNoteID == id { activeNoteID = notes.first?.id }
        save()
    }
    public func importFile(at url: URL) throws -> CameraNote {
        let note = try Self.readImport(at: url)
        try addImportedNotes([note])
        return note
    }

    nonisolated static func readImport(at url: URL) throws -> CameraNote {
        guard ["txt", "md"].contains(url.pathExtension.lowercased()) else { throw CocoaError(.fileReadUnsupportedScheme) }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try DropActionDocuments.openRegularFile(url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: Self.maximumImportBytes + 1) ?? Data()
        guard data.count <= Self.maximumImportBytes else { throw CocoaError(.fileReadTooLarge) }
        guard let body = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
        return CameraNote(title: normalizedTitle(url.deletingPathExtension().lastPathComponent), body: body)
    }

    /// Save the whole drop before publishing any of its notes to the UI.
    func addImportedNotes(_ imported: [CameraNote]) throws {
        let next = imported + notes
        do {
            try write(next)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
            throw error
        }
        notes = next
        activeNoteID = imported.first?.id
        scratchText = nil
    }
    @discardableResult public func loadFromClipboard() -> Bool {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return false }
        selectScratch(text, title: "Pasted Text")
        return true
    }
    public func selectScratch(_ text: String, title: String) {
        scratchTitle = title
        scratchText = text
        activeNoteID = nil
    }
    nonisolated private static func normalizedTitle(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled" : title
    }
    private func write(_ snapshot: [CameraNote]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: file, options: .atomic)
    }

    private func save() {
        do {
            try write(notes)
            lastError = nil
        } catch { lastError = error.localizedDescription }
    }
}
