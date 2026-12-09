import Foundation
import Testing
@testable import IslandCore

@Suite struct NotificationGroupingTests {
    private func message(_ id: String, from person: String, app: String = "Messages",
                         bundle: String? = "com.apple.MobileSMS") -> MirroredNotification {
        MirroredNotification(id: id, app: app, bundleID: bundle, title: person, body: "hi")
    }

    @Test func oneRowNamesThePeopleInIt() {
        var row = message("1", from: "Sam")
        #expect(row.groupLabel == "Messages")
        row = row.grouping(message("2", from: "Sam"), keepCurrent: false)!
        #expect(row.additionalCount == 1)
        #expect(row.peopleCount == 1)
        #expect(row.groupLabel == "Messages")      // one person: the title already names them
        row = row.grouping(message("3", from: "Lee"), keepCurrent: false)!
        row = row.grouping(message("4", from: "Ana"), keepCurrent: false)!
        #expect(row.additionalCount == 3)
        #expect(row.senders == ["Sam", "Lee", "Ana"])
        #expect(row.groupLabel == "Messages · 3 people")
        #expect(row.title == "Ana")                // the newest preview shows
    }

    @Test func hoveringKeepsThePreviewButStillCounts() {
        let row = message("1", from: "Sam").grouping(message("2", from: "Lee"), keepCurrent: true)!
        #expect(row.title == "Sam")
        #expect(row.peopleCount == 2)
    }

    @Test func nonChatAppsDontCallTitlesPeople() {
        let a = MirroredNotification(id: "1", app: "Reminders", bundleID: "com.apple.reminders", title: "Bins", body: "")
        let b = MirroredNotification(id: "2", app: "Reminders", bundleID: "com.apple.reminders", title: "Call mum", body: "")
        let row = a.grouping(b, keepCurrent: false)!
        #expect(row.additionalCount == 1)
        #expect(row.peopleCount == 0)
        #expect(row.groupLabel == "Reminders")
    }

    @Test func otherAppsAndCallsDontGroup() {
        #expect(message("1", from: "Sam").grouping(message("2", from: "Sam", app: "WeChat", bundle: "com.tencent.xinWeChat"),
                                                   keepCurrent: false) == nil)
        let call = MirroredNotification(id: "3", app: "FaceTime", bundleID: "com.apple.FaceTime", title: "Sam",
                                        body: "", actions: ["Decline", "Accept"])
        #expect(call.grouping(call, keepCurrent: false) == nil)
    }

    @Test func closeActionIsFoundInEitherLanguage() {
        #expect(MirroredNotificationParser.isClose("Name:Close\nTarget:0x0\nSelector:(null)"))
        #expect(MirroredNotificationParser.isClose("Name:关闭\nTarget:0x0\nSelector:(null)"))
        #expect(!MirroredNotificationParser.isClose("Name:Show\nTarget:0x0\nSelector:(null)"))
        #expect(!MirroredNotificationParser.isClose("Decline"))
    }

    @Test func settingsKeepTheNewSwitches() throws {
        var s = AppSettings()
        #expect(s.hideSystemBanners == false)
        #expect(s.deviceBatteries == true)
        s.hideSystemBanners = true
        s.deviceBatteries = false
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.hideSystemBanners && !back.deviceBatteries)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(!old.hideSystemBanners && old.deviceBatteries)
    }

    @Test func callWordsMatchWholeWords() {   // Codex review r1 #7
        #expect(MirroredNotificationParser.isAccept("Answer Call"))
        #expect(MirroredNotificationParser.isAccept("Name:Accept\nTarget:0x0\nSelector:(null)"))
        #expect(MirroredNotificationParser.isAccept("接听"))
        #expect(!MirroredNotificationParser.isAccept("View unanswered messages"))
        #expect(!MirroredNotificationParser.isDecline("Rejection notice"))
        let note = MirroredNotification(id: "1", app: "Mail", title: "Sam", body: "", actions: ["View unanswered messages"])
        #expect(!note.isCall)
    }
}
