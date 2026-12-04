import Foundation

public enum AppUninstaller {
    /// Checked before anything is disconnected, so a copy that can't be trashed (on the disk image, in macOS's
    /// temporary translocated copy, or in a folder this user can't change) is left fully working.
    public static func checkMovable(
        bundleURL: URL = Bundle.main.bundleURL,
        isReadOnlyVolume: (URL) -> Bool = { (try? $0.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false },
        isWritable: (String) -> Bool = { FileManager.default.isWritableFile(atPath: $0) }
    ) throws {
        guard bundleURL.isFileURL, bundleURL.pathExtension.lowercased() == "app" else {
            throw failure("The running copy of Notch Island has no .app bundle to move to the Trash.")
        }
        if bundleURL.path.contains("/AppTranslocation/") || isReadOnlyVolume(bundleURL) {
            throw failure("Notch Island is running from the disk image or a temporary copy, so there is nothing installed to remove. Quit it and drag the installed copy to the Trash instead.")
        }
        guard isWritable(bundleURL.deletingLastPathComponent().path) else {
            throw failure("You don’t have permission to change the folder Notch Island is in. Drag it to the Trash in Finder instead.")
        }
    }

    public static func moveToTrash(
        bundleURL: URL = Bundle.main.bundleURL,
        trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) throws {
        guard bundleURL.isFileURL, bundleURL.pathExtension.lowercased() == "app" else {
            throw failure("The running copy of Notch Island has no .app bundle to move to the Trash.")
        }
        try trash(bundleURL)
    }

    static func failure(_ message: String) -> CocoaError {
        CocoaError(.fileWriteNoPermission, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
