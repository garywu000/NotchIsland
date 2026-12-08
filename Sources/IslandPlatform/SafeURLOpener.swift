import AppKit
import IslandCore

@MainActor
public enum SafeURLOpener {
    enum Action: Equatable {
        case browser(URL)
        case reveal(URL)
        case nativeMeeting(URL)
    }

    static func activityAction(for url: URL) -> Action? {
        guard ExternalActivityRequest.isAllowedOpenURL(url) else { return nil }
        return url.isFileURL ? .reveal(url) : .browser(url)
    }

    public static func openActivity(_ url: URL) {
        guard let action = activityAction(for: url) else { return }
        _ = perform(action)
    }

    public static func openMeeting(_ url: URL, calendar: CalendarService) {
        for action in meetingActions(for: url, nativeTarget: calendar.nativeJoinURL) {
            if perform(action) { return }
        }
    }

    static func meetingActions(for url: URL, nativeTarget: (URL) -> URL) -> [Action] {
        guard let web = CalendarService.webJoinURL(for: url) else { return [] }
        let native = nativeTarget(web)
        if native != web, ["zoommtg", "msteams"].contains(native.scheme?.lowercased() ?? "") {
            return [.nativeMeeting(native), .browser(web)]
        }
        return [.browser(web)]
    }

    private static func perform(_ action: Action) -> Bool {
        switch action {
        case .reveal(let url):
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return true
        case .browser(let url):
            guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
                  url.host?.isEmpty == false,
                  let browser = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) else { return false }
            NSWorkspace.shared.open([url], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
            return true
        case .nativeMeeting(let url):
            return NSWorkspace.shared.open(url)
        }
    }
}
