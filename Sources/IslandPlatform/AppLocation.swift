import AppKit

/// Offers to move the app into Applications when it was opened from the disk image, Downloads, or macOS's
/// temporary copy of a downloaded app (App Translocation). Running from there is why an app can't be found,
/// updated or deleted later.
@MainActor
public enum AppLocation {
    /// Pure decision, for tests: only those three places, never a development build or an installed copy.
    public nonisolated static func shouldOfferMove(path: String, isOnReadOnlyVolume: Bool, home: String) -> Bool {
        let installed = ["/Applications/", home + "/Applications/"]
        if installed.contains(where: { path.hasPrefix($0) }) { return false }
        if path.contains("/AppTranslocation/") { return true }
        if isOnReadOnlyVolume, path.hasPrefix("/Volumes/") { return true }
        return path.hasPrefix(home + "/Downloads/")
    }

    public struct BundleInfo: Equatable, Sendable {
        public var identifier: String?
        public var version: String?   // CFBundleShortVersionString
        public var build: String?     // CFBundleVersion
        public init(identifier: String?, version: String?, build: String?) {
            self.identifier = identifier; self.version = version; self.build = build
        }
        init(_ bundle: Bundle?) {
            self.init(identifier: bundle?.bundleIdentifier,
                      version: bundle?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                      build: bundle?.object(forInfoDictionaryKey: "CFBundleVersion") as? String)
        }
    }

    public enum Existing: Equatable, Sendable {
        case none
        case older            // safe to offer a replacement
        case sameOrNewer      // offer to open the installed copy instead
        case otherApp         // something else has that name: never touch it
    }

    /// Pure, for tests: what is already at the destination compared with the running copy.
    public nonisolated static func compare(running: BundleInfo, installed: BundleInfo?) -> Existing {
        guard let installed else { return .none }
        guard let id = installed.identifier, id == running.identifier else { return .otherApp }
        let order = (installed.version ?? "0").compare(running.version ?? "0", options: .numeric)
        if order != .orderedSame { return order == .orderedAscending ? .older : .sameOrNewer }
        let build = (installed.build ?? "0").compare(running.build ?? "0", options: .numeric)
        return build == .orderedAscending ? .older : .sameOrNewer
    }

    private static let suppressKey = "SuppressMoveToApplications"

    /// `handOff` runs right before the new copy launches (release hotkeys, save state); `resume` undoes it when
    /// the launch fails, so this copy keeps working.
    public static func offerMoveIfNeeded(bundle: Bundle = .main, handOff: @escaping @MainActor () -> Void = {},
                                         resume: @escaping @MainActor () -> Void = {}) {
        let url = bundle.bundleURL
        let readOnly = (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) ?? false
        guard url.pathExtension == "app",
              shouldOfferMove(path: url.path, isOnReadOnlyVolume: readOnly, home: NSHomeDirectory()),
              !UserDefaults.standard.bool(forKey: suppressKey) else { return }

        let destination = URL(fileURLWithPath: "/Applications").appendingPathComponent(url.lastPathComponent)
        let fm = FileManager.default
        let installedInfo = fm.fileExists(atPath: destination.path) ? BundleInfo(Bundle(url: destination)) : nil
        let running = BundleInfo(bundle)
        let existing = compare(running: running, installed: installedInfo)

        NSApp.activate()
        let alert = NSAlert()
        switch existing {
        case .otherApp:
            return   // a different app owns that name; leave both alone
        case .sameOrNewer:
            alert.messageText = "Notch Island is already in Applications"
            alert.informativeText = "That copy is the same version or newer (\(installedInfo?.version ?? "unknown")). Open it instead of this one?"
            alert.addButton(withTitle: "Open Installed Copy")
        case .older:
            alert.messageText = "Update Notch Island in Applications?"
            alert.informativeText = "Applications has an older version (\(installedInfo?.version ?? "unknown")). It goes to the Trash once this version (\(running.version ?? "new")) is running from Applications."
            alert.addButton(withTitle: "Replace and Reopen")
        case .none:
            alert.messageText = "Move Notch Island to Applications?"
            alert.informativeText = "Running it from here makes it hard to find, update or delete later. Notch Island will copy itself there and reopen."
            alert.addButton(withTitle: "Move to Applications")
        }
        alert.addButton(withTitle: "Not Now")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don’t ask again"
        let answer = alert.runModal()
        if alert.suppressionButton?.state == .on { UserDefaults.standard.set(true, forKey: suppressKey) }
        guard answer == .alertFirstButtonReturn else { return }

        if existing == .sameOrNewer {
            launch(destination, handOff: handOff, resume: resume, onSuccess: {}, onFailure: { _ in })
            return
        }

        // Something else (Finder, an installer) may have changed Applications while the prompt was open.
        let installedNow = fm.fileExists(atPath: destination.path) ? BundleInfo(Bundle(url: destination)) : nil
        guard installedNow == installedInfo else {
            showFailure(CocoaError(.fileWriteFileExists, userInfo: [
                NSLocalizedDescriptionKey: "The copy in Applications changed while this was open. Nothing was moved.",
            ]))
            return
        }

        // Stage a full copy next to the destination first, so nothing installed is touched if copying fails.
        var backup: URL?
        do {
            let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
            let staged = staging.appendingPathComponent(url.lastPathComponent)
            try fm.copyItem(at: url, to: staged)
            if existing == .older {
                let old = staging.appendingPathComponent("previous-" + url.lastPathComponent)
                try fm.moveItem(at: destination, to: old)
                backup = old
            }
            do { try fm.moveItem(at: staged, to: destination) } catch {
                if let backup { try? fm.moveItem(at: backup, to: destination) }
                throw error
            }
        } catch {
            showFailure(error)
            return
        }

        launch(destination, handOff: handOff, resume: resume, onSuccess: {
            // Only now is it safe to let go of the old copies; both go to the Trash, so they can be restored.
            if let backup { try? fm.trashItem(at: backup, resultingItemURL: nil) }
            if !readOnly, !url.path.contains("/AppTranslocation/") { try? fm.trashItem(at: url, resultingItemURL: nil) }
        }, onFailure: { error in
            // Put things back the way they were and keep running from here. Only the copy made here is
            // removed (it goes to the Trash, never deleted outright).
            if BundleInfo(Bundle(url: destination)) == running { try? fm.trashItem(at: destination, resultingItemURL: nil) }
            if let backup, !fm.fileExists(atPath: destination.path) { try? fm.moveItem(at: backup, to: destination) }
            showFailure(error)
        })
    }

    private static func launch(_ app: URL, handOff: @escaping @MainActor () -> Void, resume: @escaping @MainActor () -> Void,
                               onSuccess: @escaping @MainActor () -> Void, onFailure: @escaping @MainActor (Error) -> Void) {
        handOff()
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: app, configuration: config) { running, error in
            let failure: Error? = running == nil ? (error ?? CocoaError(.executableLoad)) : nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let failure {
                        resume()
                        onFailure(failure)
                    } else {
                        onSuccess()
                        NSApp.terminate(nil)
                    }
                }
            }
        }
    }

    private static func showFailure(_ error: Error) {
        let failure = NSAlert()
        failure.messageText = "Couldn’t move Notch Island"
        failure.informativeText = "\(error.localizedDescription)\n\nDrag Notch Island into Applications in Finder instead. This copy keeps running."
        failure.runModal()
    }
}
