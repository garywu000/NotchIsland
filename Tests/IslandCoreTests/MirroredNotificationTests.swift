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
