import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance 0.7.0 — MirroredNotification & Parser")
struct MirroredNotification070AcceptanceTests {

    // MARK: - Init, Defaults, and Equatable

    @Test func initializerDefaultsAndEquatable() {
        let base = MirroredNotification(
            id: "n-1",
            app: "Calendar",
            title: "Standup",
            body: "Starts in 5 minutes"
        )

        #expect(base.id == "n-1")
        #expect(base.app == "Calendar")
        #expect(base.bundleID == nil)
        #expect(base.title == "Standup")
        #expect(base.body == "Starts in 5 minutes")
        #expect(base.actions.isEmpty)
        #expect(base.additionalCount == 0)
        #expect(base.senders.isEmpty)

        let identical = MirroredNotification(
            id: "n-1",
            app: "Calendar",
            bundleID: nil,
            title: "Standup",
            body: "Starts in 5 minutes",
            actions: []
        )
        #expect(base == identical)

        let differentID = MirroredNotification(
            id: "n-2",
            app: "Calendar",
            title: "Standup",
            body: "Starts in 5 minutes"
        )
        #expect(base != differentID)

        let differentActions = MirroredNotification(
            id: "n-1",
            app: "Calendar",
            title: "Standup",
            body: "Starts in 5 minutes",
            actions: ["Close"]
        )
        #expect(base != differentActions)
    }

    // MARK: - isCall

    @Test func isCallDetectsAcceptAndAnswerWordsCaseInsensitively() {
        let callActionSets: [[String]] = [
            ["Accept"],
            ["Answer"],
            ["accept"],
            ["ANSWER"],
            ["Decline", "Accept"],
            ["Mute", "Answer", "Decline"],
        ]

        for (index, actions) in callActionSets.enumerated() {
            let notification = MirroredNotification(
                id: "call-\(index)",
                app: "FaceTime",
                bundleID: "com.apple.FaceTime",
                title: "Alex",
                body: "Incoming Call",
                actions: actions
            )
            #expect(notification.isCall, "Expected isCall == true for actions \(actions)")
        }

        let nonCallActionSets: [[String]] = [
            [],
            [""],
            ["Close"],
            ["Reply", "Mark as Read"],
            ["Decline"],
            ["Dismiss", "Snooze"],
        ]

        for (index, actions) in nonCallActionSets.enumerated() {
            let notification = MirroredNotification(
                id: "noncall-\(index)",
                app: "Messages",
                bundleID: "com.apple.MobileSMS",
                title: "Alex",
                body: "Hello",
                actions: actions
            )
            #expect(!notification.isCall, "Expected isCall == false for actions \(actions)")
        }
    }

    // MARK: - isChat

    @Test func isChatMatchesAllDocumentedBundleIDs() {
        let chatBundleIDs = [
            "com.apple.MobileSMS",
            "com.tencent.xinWeChat",
            "net.whatsapp.WhatsApp",
            "ru.keepcoder.Telegram",
            "com.tinyspeck.slackmacgap",
            "com.hnc.Discord",
            "com.microsoft.teams2",
            "com.apple.mail",
        ]

        for (index, bundleID) in chatBundleIDs.enumerated() {
            let notification = MirroredNotification(
                id: "bundle-\(index)",
                app: "Unrecognized Client",
                bundleID: bundleID,
                title: "Sam",
                body: "Hi"
            )
            #expect(notification.isChat, "Expected isChat == true for bundleID \(bundleID)")
        }
    }

    @Test func isChatMatchesAllDocumentedAppNamesCaseInsensitively() {
        let chatAppNames = [
            "messages",
            "Messages",
            "MESSAGES",
            "wechat",
            "WeChat",
            "weixin",
            "WeiXin",
            "微信",
            "whatsapp",
            "WhatsApp",
            "telegram",
            "Telegram",
            "signal",
            "SIGNAL",
            "slack",
            "Slack",
            "discord",
            "Discord",
            "microsoft teams",
            "Microsoft Teams",
            "MICROSOFT TEAMS",
            "teams",
            "Teams",
            "mail",
            "Mail",
            "messenger",
            "Messenger",
            "qq",
            "QQ",
            "line",
            "LINE",
        ]

        for (index, appName) in chatAppNames.enumerated() {
            let withoutBundle = MirroredNotification(
                id: "app-nil-\(index)",
                app: appName,
                bundleID: nil,
                title: "Sam",
                body: "Hi"
            )
            #expect(withoutBundle.isChat, "Expected isChat == true for app \(appName) with nil bundleID")

            let withOtherBundle = MirroredNotification(
                id: "app-other-\(index)",
                app: appName,
                bundleID: "com.example.unknown",
                title: "Sam",
                body: "Hi"
            )
            #expect(withOtherBundle.isChat, "Expected isChat == true for app \(appName) with non-chat bundleID")
        }
    }

    @Test func isChatRejectsNonChatAppsEmptyNamesAndNearMisses() {
        let nonChatCases: [(app: String, bundleID: String?)] = [
            ("Calendar", "com.apple.iCal"),
            ("Reminders", "com.apple.reminders"),
            ("Xcode", "com.apple.dt.Xcode"),
            ("Safari", "com.apple.Safari"),
            ("", nil),
            ("", ""),
            ("Messaging", nil),
            ("Mailbox", nil),
            ("Email", nil),
            ("Team", nil),
            ("Online", nil),
            ("Slackware", nil),
            ("Custom", "com.apple.MobileSMS.extra"),
        ]

        for (index, item) in nonChatCases.enumerated() {
            let notification = MirroredNotification(
                id: "nonchat-\(index)",
                app: item.app,
                bundleID: item.bundleID,
                title: "Alice",
                body: "Update"
            )
            #expect(!notification.isChat, "Expected isChat == false for app='\(item.app)' bundleID=\(String(describing: item.bundleID))")
        }
    }

    // MARK: - peopleCount & groupLabel

    @Test func peopleCountAndGroupLabelForSingleAndEmptyTitleNotifications() {
        let chatWithTitle = MirroredNotification(
            id: "1",
            app: "Messages",
            bundleID: "com.apple.MobileSMS",
            title: "Alice",
            body: "Hey"
        )
        #expect(chatWithTitle.peopleCount == 1)
        #expect(chatWithTitle.groupLabel == "Messages")

        let chatWithEmptyTitle = MirroredNotification(
            id: "2",
            app: "Messages",
            bundleID: "com.apple.MobileSMS",
            title: "",
            body: "New message"
        )
        #expect(chatWithEmptyTitle.peopleCount == 0)
        #expect(chatWithEmptyTitle.groupLabel == "Messages")

        let nonChatWithTitle = MirroredNotification(
            id: "3",
            app: "Calendar",
            bundleID: "com.apple.iCal",
            title: "Design Review",
            body: "Room 4B"
        )
        #expect(nonChatWithTitle.peopleCount == 0)
        #expect(nonChatWithTitle.groupLabel == "Calendar")
    }

    @Test func peopleCountAndGroupLabelAfterGroupingChatAndNonChatApps() throws {
        // Chat app: same sender twice -> 1 person, plain app label
        let first = MirroredNotification(
            id: "m1",
            app: "Slack",
            bundleID: "com.tinyspeck.slackmacgap",
            title: "Alice",
            body: "One"
        )
        let secondSame = MirroredNotification(
            id: "m2",
            app: "Slack",
            bundleID: "com.tinyspeck.slackmacgap",
            title: "Alice",
            body: "Two"
        )
        let groupedSame = try #require(first.grouping(secondSame, keepCurrent: false))
        #expect(groupedSame.additionalCount == 1)
        #expect(groupedSame.senders == ["Alice"])
        #expect(groupedSame.peopleCount == 1)
        #expect(groupedSame.groupLabel == "Slack")

        // Chat app: second distinct sender -> 2 people
        let thirdBob = MirroredNotification(
            id: "m3",
            app: "Slack",
            bundleID: "com.tinyspeck.slackmacgap",
            title: "Bob",
            body: "Three"
        )
        let groupedTwo = try #require(groupedSame.grouping(thirdBob, keepCurrent: false))
        #expect(groupedTwo.additionalCount == 2)
        #expect(groupedTwo.senders == ["Alice", "Bob"])
        #expect(groupedTwo.peopleCount == 2)
        #expect(groupedTwo.groupLabel == "Slack · 2 people")

        // Chat app: third distinct sender -> 3 people
        let fourthCara = MirroredNotification(
            id: "m4",
            app: "Slack",
            bundleID: "com.tinyspeck.slackmacgap",
            title: "Cara",
            body: "Four"
        )
        let groupedThree = try #require(groupedTwo.grouping(fourthCara, keepCurrent: true))
        #expect(groupedThree.additionalCount == 3)
        #expect(groupedThree.senders == ["Alice", "Bob", "Cara"])
        #expect(groupedThree.peopleCount == 3)
        #expect(groupedThree.groupLabel == "Slack · 3 people")

        // Non-chat app with distinct titles still reports peopleCount 0 and plain app label
        let cal1 = MirroredNotification(
            id: "c1",
            app: "Calendar",
            bundleID: "com.apple.iCal",
            title: "Meeting A",
            body: "10:00"
        )
        let cal2 = MirroredNotification(
            id: "c2",
            app: "Calendar",
            bundleID: "com.apple.iCal",
            title: "Meeting B",
            body: "11:00"
        )
        let calGrouped = try #require(cal1.grouping(cal2, keepCurrent: false))
        #expect(calGrouped.additionalCount == 1)
        #expect(calGrouped.senders == ["Meeting A", "Meeting B"])
        #expect(calGrouped.peopleCount == 0)
        #expect(calGrouped.groupLabel == "Calendar")
    }

    // MARK: - grouping(_:keepCurrent:) Rules & Edge Cases

    @Test func groupingRejectsCallsMismatchedBundleIDsMismatchedAppsAndEmptyApp() {
        let regular = MirroredNotification(
            id: "1",
            app: "Messages",
            bundleID: "com.apple.MobileSMS",
            title: "Alice",
            body: "Hi"
        )
        let incomingCall = MirroredNotification(
            id: "2",
            app: "Messages",
            bundleID: "com.apple.MobileSMS",
            title: "Alice",
            body: "Calling",
            actions: ["Decline", "Accept"]
        )

        // Either side being a call returns nil
        #expect(regular.grouping(incomingCall, keepCurrent: true) == nil)
        #expect(regular.grouping(incomingCall, keepCurrent: false) == nil)
        #expect(incomingCall.grouping(regular, keepCurrent: true) == nil)
        #expect(incomingCall.grouping(regular, keepCurrent: false) == nil)
        #expect(incomingCall.grouping(incomingCall, keepCurrent: false) == nil)

        // Differing non-nil bundleIDs return nil even if app names match
        let otherBundleSameApp = MirroredNotification(
            id: "3",
            app: "Messages",
            bundleID: "com.example.Messages",
            title: "Bob",
            body: "Hey"
        )
        #expect(regular.grouping(otherBundleSameApp, keepCurrent: false) == nil)

        // One nil bundleID vs non-nil bundleID returns nil even if app names match
        let nilBundleSameApp = MirroredNotification(
            id: "4",
            app: "Messages",
            bundleID: nil,
            title: "Bob",
            body: "Hey"
        )
        #expect(regular.grouping(nilBundleSameApp, keepCurrent: false) == nil)
        #expect(nilBundleSameApp.grouping(regular, keepCurrent: false) == nil)

        // Both nil bundleID with different app names return nil
        let nilBundleOtherApp = MirroredNotification(
            id: "5",
            app: "Slack",
            bundleID: nil,
            title: "Bob",
            body: "Hey"
        )
        #expect(nilBundleSameApp.grouping(nilBundleOtherApp, keepCurrent: false) == nil)

        // Both nil bundleID and empty app name return nil (app name must be non-empty)
        let emptyAppA = MirroredNotification(id: "6", app: "", bundleID: nil, title: "A", body: "1")
        let emptyAppB = MirroredNotification(id: "7", app: "", bundleID: nil, title: "B", body: "2")
        #expect(emptyAppA.grouping(emptyAppB, keepCurrent: false) == nil)
        #expect(emptyAppA.grouping(emptyAppB, keepCurrent: true) == nil)
    }

    @Test func groupingMatchesBySameBundleIDOrSameNonEmptyAppWhenBundleIDNil() throws {
        // Same bundleID matches even when localized app names differ
        let weChatEN = MirroredNotification(
            id: "w1",
            app: "WeChat",
            bundleID: "com.tencent.xinWeChat",
            title: "Alice",
            body: "Hi"
        )
        let weChatZH = MirroredNotification(
            id: "w2",
            app: "微信",
            bundleID: "com.tencent.xinWeChat",
            title: "Bob",
            body: "你好"
        )
        let keepFirst = try #require(weChatEN.grouping(weChatZH, keepCurrent: true))
        #expect(keepFirst.id == "w1")
        #expect(keepFirst.app == "WeChat")
        #expect(keepFirst.title == "Alice")
        #expect(keepFirst.body == "Hi")
        #expect(keepFirst.additionalCount == 1)
        #expect(keepFirst.senders == ["Alice", "Bob"])

        let takeIncoming = try #require(weChatEN.grouping(weChatZH, keepCurrent: false))
        #expect(takeIncoming.id == "w2")
        #expect(takeIncoming.app == "微信")
        #expect(takeIncoming.title == "Bob")
        #expect(takeIncoming.body == "你好")
        #expect(takeIncoming.additionalCount == 1)
        #expect(takeIncoming.senders == ["Alice", "Bob"])

        // Both nil bundleID with same non-empty app name match
        let noBundle1 = MirroredNotification(id: "s1", app: "Signal", bundleID: nil, title: "A", body: "1", actions: ["Close"])
        let noBundle2 = MirroredNotification(id: "s2", app: "Signal", bundleID: nil, title: "B", body: "2", actions: ["Reply"])
        let merged = try #require(noBundle1.grouping(noBundle2, keepCurrent: false))
        #expect(merged.id == "s2")
        #expect(merged.actions == ["Reply"])
        #expect(merged.additionalCount == 1)
        #expect(merged.senders == ["A", "B"])

        // Value semantics: original values remain unchanged
        #expect(noBundle1.additionalCount == 0)
        #expect(noBundle1.senders.isEmpty)
        #expect(noBundle2.additionalCount == 0)
        #expect(noBundle2.senders.isEmpty)
    }

    @Test func groupingHandlesEmptyTitlesAndPreservesOldestFirstUniqueSenders() throws {
        // Both titles empty -> senders remains empty, peopleCount remains 0
        let empty1 = MirroredNotification(id: "e1", app: "Messages", bundleID: "com.apple.MobileSMS", title: "", body: "a")
        let empty2 = MirroredNotification(id: "e2", app: "Messages", bundleID: "com.apple.MobileSMS", title: "", body: "b")
        let bothEmpty = try #require(empty1.grouping(empty2, keepCurrent: false))
        #expect(bothEmpty.additionalCount == 1)
        #expect(bothEmpty.senders.isEmpty)
        #expect(bothEmpty.peopleCount == 0)

        // Empty title followed by non-empty title -> senders contains only incoming title
        let withBob = try #require(bothEmpty.grouping(
            MirroredNotification(id: "e3", app: "Messages", bundleID: "com.apple.MobileSMS", title: "Bob", body: "c"),
            keepCurrent: false
        ))
        #expect(withBob.senders == ["Bob"])
        #expect(withBob.peopleCount == 1)

        // Non-empty title followed by empty title with keepCurrent == false:
        // senders is non-empty ["Alice"], so peopleCount uses senders.count (1) even though current title is ""
        let alice = MirroredNotification(id: "a1", app: "Messages", bundleID: "com.apple.MobileSMS", title: "Alice", body: "hi")
        let blankIncoming = MirroredNotification(id: "a2", app: "Messages", bundleID: "com.apple.MobileSMS", title: "", body: "attachment")
        let aliceThenBlank = try #require(alice.grouping(blankIncoming, keepCurrent: false))
        #expect(aliceThenBlank.title == "")
        #expect(aliceThenBlank.senders == ["Alice"])
        #expect(aliceThenBlank.peopleCount == 1)

        // Duplicate sender later does not reorder existing senders
        let withCara = try #require(aliceThenBlank.grouping(
            MirroredNotification(id: "a3", app: "Messages", bundleID: "com.apple.MobileSMS", title: "Cara", body: "yo"),
            keepCurrent: false
        ))
        let repeatAlice = try #require(withCara.grouping(
            MirroredNotification(id: "a4", app: "Messages", bundleID: "com.apple.MobileSMS", title: "Alice", body: "again"),
            keepCurrent: false
        ))
        #expect(repeatAlice.senders == ["Alice", "Cara"])
        #expect(repeatAlice.additionalCount == 3)
        #expect(repeatAlice.peopleCount == 2)
    }

    @Test func groupingCapsAdditionalCountAndSendersAt100() throws {
        var current = MirroredNotification(
            id: "0",
            app: "Messages",
            bundleID: "com.apple.MobileSMS",
            title: "Sender 0",
            body: "msg 0"
        )

        // 99 groupings bring senders to 100 ("Sender 0" ... "Sender 99") and additionalCount to 99
        for i in 1...99 {
            let next = MirroredNotification(
                id: "\(i)",
                app: "Messages",
                bundleID: "com.apple.MobileSMS",
                title: "Sender \(i)",
                body: "msg \(i)"
            )
            current = try #require(current.grouping(next, keepCurrent: false))
        }

        #expect(current.additionalCount == 99)
        #expect(current.senders.count == 100)
        #expect(current.senders.first == "Sender 0")
        #expect(current.senders.last == "Sender 99")
        #expect(current.peopleCount == 100)
        #expect(current.groupLabel == "Messages · 100 people")

        // 100th grouping: additionalCount reaches cap 100; senders stays capped at 100
        let hundredth = MirroredNotification(
            id: "100",
            app: "Messages",
            bundleID: "com.apple.MobileSMS",
            title: "Sender 100",
            body: "msg 100"
        )
        current = try #require(current.grouping(hundredth, keepCurrent: false))
        #expect(current.additionalCount == 100)
        #expect(current.senders.count == 100)
        #expect(!current.senders.contains("Sender 100"))

        // Additional groupings beyond 100 remain capped at 100 for both fields
        for i in 101...105 {
            let extra = MirroredNotification(
                id: "\(i)",
                app: "Messages",
                bundleID: "com.apple.MobileSMS",
                title: "Sender \(i)",
                body: "msg \(i)"
            )
            current = try #require(current.grouping(extra, keepCurrent: true))
        }
        #expect(current.additionalCount == 100)
        #expect(current.senders.count == 100)
        #expect(current.peopleCount == 100)
    }

    // MARK: - MirroredNotificationParser.isClose

    @Test func parserIsCloseMatchesExactLocalizedAndRawAXNames() {
        let validActions = [
            "close",
            "Close",
            "CLOSE",
            "clear",
            "Clear",
            "CLEAR",
            "dismiss",
            "Dismiss",
            "DISMISS",
            "关闭",
            "清除",
            "Name:Close\nTarget:0x0\nSelector:(null)",
            "Name:CLOSE\nTarget:0x0\nSelector:(null)",
            "Name:Clear\nTarget:0x1234abcd\nSelector:clearAction:",
            "Name:Dismiss\nTarget:0x0\nSelector:(null)",
            "Name:关闭\nTarget:0x0\nSelector:(null)",
            "Name:清除\nTarget:0x0\nSelector:(null)",
        ]

        for action in validActions {
            #expect(MirroredNotificationParser.isClose(action), "Expected isClose == true for \(action.debugDescription)")
        }
    }

    @Test func parserIsCloseRejectsNonCloseEmptyPartialAndMisleadingSelectorActions() {
        let invalidActions = [
            "",
            " ",
            "\n",
            "Accept",
            "Answer",
            "Decline",
            "Reply",
            "Mark as Read",
            "Options",
            "Close All",
            "Clear All",
            "Dismiss Notification",
            "Closed",
            "Closing",
            "关闭全部",
            "清除通知",
            "Name:Reply\nTarget:0x0\nSelector:(null)",
            "Name:Accept\nTarget:0x0\nSelector:close:",
            "Name:Options\nTarget:0x0\nSelector:dismiss:",
            "Name:Close All\nTarget:0x0\nSelector:(null)",
            "Name:\nTarget:0x0\nSelector:(null)",
        ]

        for action in invalidActions {
            #expect(!MirroredNotificationParser.isClose(action), "Expected isClose == false for \(action.debugDescription)")
        }
    }

    // MARK: - Concurrency

    @Test func notificationAndParserAPIsAreSafeUnderConcurrentUse() async {
        let ok = await withTaskGroup(of: Bool.self) { group in
            for i in 0..<16 {
                group.addTask {
                    let a = MirroredNotification(
                        id: "a-\(i)",
                        app: "Messages",
                        bundleID: "com.apple.MobileSMS",
                        title: "Alice",
                        body: "Hello"
                    )
                    let b = MirroredNotification(
                        id: "b-\(i)",
                        app: "Messages",
                        bundleID: "com.apple.MobileSMS",
                        title: "Bob",
                        body: "World"
                    )
                    guard let grouped = a.grouping(b, keepCurrent: false) else { return false }
                    return grouped.isChat
                        && !grouped.isCall
                        && grouped.additionalCount == 1
                        && grouped.senders == ["Alice", "Bob"]
                        && grouped.peopleCount == 2
                        && grouped.groupLabel == "Messages · 2 people"
                        && MirroredNotificationParser.isClose("Name:Close\nTarget:0x0\nSelector:(null)")
                        && !MirroredNotificationParser.isClose("Name:Reply\nTarget:0x0\nSelector:close:")
                }
            }

            var allPassed = true
            for await result in group {
                allPassed = allPassed && result
            }
            return allPassed
        }
        #expect(ok)
    }
}
