import AppKit
import Carbon
import Foundation
import IslandCore

@MainActor
public final class InputSourceWatcher {
    private let stream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { stream.stream }
    private var observer: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?
    /// The source we last saw; only a *different* source is a switch.
    private var lastSourceID: String?
    private var lastActivation = Date.distantPast

    public init() {}

    public func start() {
        guard observer == nil else { return }
        lastSourceID = Self.currentSourceID()
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.lastActivation = Date() }
        }
        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        observer = DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.selectionChanged() }
        }
    }

    public func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        observer = nil
        activationObserver = nil
    }

    isolated deinit { stop(); stream.continuation.finish() }

    private func selectionChanged() {
        guard observer != nil, let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return }
        func property(_ key: CFString) -> AnyObject? {
            TISGetInputSourceProperty(source, key).map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() }
        }
        guard let name = property(kTISPropertyLocalizedName) as? String,
              let id = property(kTISPropertyInputSourceID) as? String else { return }
        let previous = lastSourceID
        lastSourceID = id
        guard Self.shouldAnnounce(newID: id, previousID: previous, sinceAppActivation: Date().timeIntervalSince(lastActivation)) else { return }
        let languages = property(kTISPropertyInputSourceLanguages) as? [String]
        stream.continuation.yield(.inputSource(name: name, shortName: Self.shortName(language: languages?.first, sourceID: id)))
    }

    /// Input methods (e.g. Pinyin) re-announce the *same* source whenever another app's text field gets
    /// focus, and macOS can switch sources by itself per app. Only a different source, not caused by an app
    /// switch in the last 0.5 s, is the user switching keyboards (user bug report, reproduced 2026-11-27).
    nonisolated static func shouldAnnounce(newID: String, previousID: String?, sinceAppActivation: TimeInterval) -> Bool {
        guard let previousID, newID != previousID else { return false }
        return sinceAppActivation >= 0.5
    }

    private static func currentSourceID() -> String? {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue(),
              let raw = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    nonisolated static func shortName(language: String?, sourceID: String) -> String {
        if let language, !language.isEmpty {
            let locale = Locale(identifier: language)
            if let code = locale.language.languageCode?.identifier, code != "und",
               let native = locale.localizedString(forLanguageCode: code), native != code, let first = native.first {
                return String(first)
            }
        }
        let id = sourceID.split(separator: ".").last ?? Substring(sourceID)
        return String(id.prefix(2))
    }
}
