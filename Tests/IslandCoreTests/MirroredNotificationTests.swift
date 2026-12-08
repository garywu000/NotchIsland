import Foundation
import Testing
@testable import IslandCore

@Suite struct MirroredNotificationTests {
    @Test func textsWinAndDescriptionGivesTheApp() {
        let note = MirroredNotificationParser.parse(
            id: "A", description: "Messages, Sam, Dinner, at 7, ok?",
            texts: ["title": "Sam", "body": "Dinner, at 7, ok?"], actions: ["AXPress", "Name:Reply\nTarget:0x0\nSelector:(null)"])
        #expect(note == MirroredNotification(id: "A", app: "Messages", title: "Sam", body: "Dinner, at 7, ok?"))
        #expect(note?.isCall == false)   // Reply and Show stay on the macOS banner
    }

    @Test func descriptionAloneStillParses() {
        let note = MirroredNotificationParser.parse(id: "B", description: "WeChat, Lee, hi, there", texts: [:], actions: [])
        #expect(note?.app == "WeChat")
        #expect(note?.title == "Lee")
        #expect(note?.body == "hi, there")
    }

    @Test func subtitleJoinsTheBody() {
        let note = MirroredNotificationParser.parse(id: "C", description: "Mail, Ana, Invoice, Attached",
                                                    texts: ["title": "Ana", "subtitle": "Invoice", "body": "Attached"], actions: [])
        #expect(note?.body == "Invoice · Attached")
    }

    @Test func callsGetDeclineThenAccept() {
        let note = MirroredNotificationParser.parse(id: "D", description: "FaceTime, Sam, FaceTime Video", texts: [:],
                                                    actions: ["AXPress", "Name:Accept\nTarget:0x0\nSelector:(null)", "Name:Decline\nTarget:0x0\nSelector:(null)"])
        #expect(note?.isCall == true)
        #expect(note?.actions.map(MirroredNotificationParser.actionName) == ["Decline", "Accept"])
        #expect(TransientEvent.appNotification(note!).duration == 30)
        #expect(TransientEvent.appNotification(MirroredNotification(id: "x", app: "a", title: "", body: "")).duration == 6)
    }

    @Test func emptyBannerIsIgnored() {
        #expect(MirroredNotificationParser.parse(id: "E", description: nil, texts: [:], actions: []) == nil)
    }

    @Test func appFilter() {
        let wechat = MirroredNotification(id: "1", app: "Weixin", bundleID: "com.tencent.xinWeChat", title: "t", body: "b")
        #expect(MirroredNotificationParser.allows(wechat, apps: []))
        #expect(MirroredNotificationParser.allows(wechat, apps: ["WeChat"]))   // either edition's name
        #expect(MirroredNotificationParser.allows(wechat, apps: [" com.tencent.xinwechat "]))
        #expect(!MirroredNotificationParser.allows(wechat, apps: ["Messages"]))
        let call = MirroredNotification(id: "2", app: "FaceTime", title: "Sam", body: "", actions: ["Accept"])
        #expect(MirroredNotificationParser.allows(call, apps: ["Messages"]))   // calls always come through
    }

    @Test func offByDefaultAndToggledLikeOtherPopups() throws {
        var settings = AppSettings()
        #expect(!settings.shows(.notification))
        settings.setPopup(.notification, enabled: true)
        #expect(settings.mirrorNotifications && settings.shows(.notification))
        settings.mirrorNotificationApps = ["WeChat"]
        let decoded = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        #expect(decoded.mirrorNotifications && decoded.mirrorNotificationApps == ["WeChat"])
    }

    @Test func opensTheMatchingAppWhenTheBannerIsGone() {
        let known = MirroredNotification(id: "1", app: "Messages", bundleID: "com.apple.MobileSMS", title: "", body: "")
        #expect(known.matchesSource(name: "Messages", bundleIdentifier: "com.apple.MobileSMS"))
        #expect(!known.matchesSource(name: "Messages", bundleIdentifier: "com.example.messages"))
        let byName = MirroredNotification(id: "2", app: "Sample", title: "", body: "")
        #expect(byName.matchesSource(name: "Sample", bundleIdentifier: "com.example.sample"))
        #expect(!byName.matchesSource(name: "Other app", bundleIdentifier: nil))
    }

    @Test(arguments: [false, true])
    func sameAppGroupsPreviewsAndKeepsTheHoveredTarget(hovered: Bool) throws {
        let first = MirroredNotification(id: "1", app: "Messages", bundleID: "com.apple.MobileSMS", title: "First", body: "")
        let second = MirroredNotification(id: "2", app: "Messages", bundleID: "com.apple.MobileSMS", title: "Second", body: "")
        let third = MirroredNotification(id: "3", app: "Messages", bundleID: "com.apple.MobileSMS", title: "Third", body: "")
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        _ = machine.send(.transient(.appNotification(first)))
        if hovered { _ = machine.send(.transientHover(true)) }
        let effects = machine.send(.transient(.appNotification(second)))
        #expect(effects == (hovered ? [] : [.schedule(.transientExpire, after: 6)]))
        _ = machine.send(.transient(.appNotification(third)))
        guard case let .appNotification(displayed) = machine.currentTransient else {
            Issue.record("Expected a grouped preview.")
            return
        }
        #expect(displayed.id == (hovered ? first.id : third.id))
        #expect(displayed.additionalCount == 2)
    }

    @Test func duplicateIDsAndDifferentSourcesDoNotAddToTheGroup() throws {
        let first = MirroredNotification(id: "1", app: "Messages", bundleID: "com.apple.MobileSMS", title: "", body: "First")
        let otherApp = MirroredNotification(id: "2", app: "Messages", bundleID: "com.example.messages", title: "", body: "Other app")
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        _ = machine.send(.transient(.appNotification(first)))
        #expect(machine.send(.transient(.appNotification(first))).isEmpty)
        #expect(machine.currentTransient == .appNotification(first))
        _ = machine.send(.transient(.appNotification(otherApp)))
        #expect(machine.currentTransient == .appNotification(otherApp))
    }

    @Test func ringingCallsReplaceMessagesAndKeepTheirControls() throws {
        let message = TransientEvent.appNotification(.init(id: "1", app: "Messages", title: "", body: "Sample"))
        let call = TransientEvent.appNotification(.init(id: "2", app: "FaceTime", title: "Sample call", body: "", actions: ["Decline", "Accept"]))
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        _ = machine.send(.transient(message))
        _ = machine.send(.transientHover(true))
        #expect(machine.send(.transient(call)) == [.schedule(.transientExpire, after: 30)])
        #expect(machine.currentTransient == call)

        let nextMessage = TransientEvent.appNotification(.init(id: "3", app: "Messages", title: "", body: "New sample"))
        #expect(machine.send(.transient(nextMessage)).isEmpty)
        #expect(machine.currentTransient == call)
        _ = machine.send(.timerFired(.transientExpire))
        #expect(machine.currentTransient == nil)
    }

    @Test(arguments: [false, true], [false, true])
    func disablingPreviewDismissesBannerAndRejectsNewOnes(isCall: Bool, expanded: Bool) throws {
        let banner = MirroredNotification(id: "sample", app: isCall ? "FaceTime" : "Messages",
                                          title: "Sample Contact", body: isCall ? "FaceTime Audio" : "See you at 7!",
                                          actions: isCall ? ["Decline", "Accept"] : [])
        let event = TransientEvent.appNotification(banner)
        var settings = AppSettings()
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        if expanded { _ = machine.send(.togglePinned) }
        let restingPresentation = machine.presentation

        settings.setPopup(.notification, enabled: true)
        _ = machine.send(.preferencesChanged(settings.interaction, disabledPopups: settings.interactionDisabledPopups))
        _ = machine.send(.transient(event))
        #expect(machine.currentTransient == event)

        settings.setPopup(.notification, enabled: false)
        let effects = machine.send(.preferencesChanged(settings.interaction, disabledPopups: settings.interactionDisabledPopups))
        #expect(effects.contains(.cancel(.transientExpire)))
        #expect(machine.currentTransient == nil)
        #expect(machine.presentation == restingPresentation)
        #expect(machine.send(.transient(event)).isEmpty)
        #expect(machine.currentTransient == nil)
    }
}
