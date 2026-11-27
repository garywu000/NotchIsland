import Carbon
import Foundation
import IslandCore

@MainActor
public final class InputSourceWatcher {
    private let stream = AsyncStream<TransientEvent>.makeStream()
    public var events: AsyncStream<TransientEvent> { stream.stream }
    private var observer: NSObjectProtocol?

    public init() {}

    public func start() {
        guard observer == nil else { return }
        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        observer = DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.selectionChanged() }
        }
    }

    public func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
    }

    isolated deinit { stop(); stream.continuation.finish() }

    private func selectionChanged() {
        guard observer != nil, let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else { return }
        func property(_ key: CFString) -> AnyObject? {
            TISGetInputSourceProperty(source, key).map { Unmanaged<AnyObject>.fromOpaque($0).takeUnretainedValue() }
        }
        guard let name = property(kTISPropertyLocalizedName) as? String,
              let id = property(kTISPropertyInputSourceID) as? String else { return }
        let languages = property(kTISPropertyInputSourceLanguages) as? [String]
        stream.continuation.yield(.inputSource(name: name, shortName: Self.shortName(language: languages?.first, sourceID: id)))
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
