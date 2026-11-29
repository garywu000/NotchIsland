import Foundation
import CoreGraphics
import Testing
@testable import IslandCore

struct M7CoreTests {
    @Test func tabRowReservesSymmetricUtilitySpace() {
        let side = IslandLayout.tabRowSideReservation
        let rowWidth: CGFloat = 480
        let primary = CGRect(x: side, y: 0, width: rowWidth - 2 * side, height: IslandLayout.tabUtilityHeight)
        #expect(primary.midX == rowWidth / 2)
        #expect(primary.width >= 240)
        #expect(side >= IslandLayout.tabUtilityInset + IslandLayout.tabUtilityWidth + IslandLayout.tabUtilitySpacing + IslandLayout.promotedNotesWidth)
        #expect(IslandLayout.tabUtilityWidth >= 26 && IslandLayout.tabUtilityHeight >= 26)
        #expect(ExpandedTab.visibleTabs == [.now, .clipboard, .shelf, .menuBar])
    }
    @Test func meetingPromotionAndCooldown() {
        let now = Date(timeIntervalSince1970: 1000)
        let event = CalendarEventInfo(id: "meeting", title: "Call", start: now.addingTimeInterval(300), end: now.addingTimeInterval(3600), calendarColor: RGB(r: 1, g: 1, b: 1), joinURL: URL(string: "https://meet.google.com/abc"), notes: "Agenda")
        var detector = MeetingDetector()
        #expect(detector.evaluate(event: nil, privacy: .none, now: now, uptime: 0) == .none)
        #expect(detector.evaluate(event: event, privacy: .none, now: now, uptime: 1).source == .calendar(event))
        #expect(detector.evaluate(event: event, privacy: .none, now: now.addingTimeInterval(600), uptime: 2).isActive)
        var local = event; local.joinURL = nil
        #expect(detector.evaluate(event: local, privacy: .none, now: now, uptime: 3) == .none)
        let app = CaptureApp(pid: 42, bundleID: "us.zoom.xos", name: "Zoom")
        #expect(detector.evaluate(event: nil, privacy: .init(microphoneApps: [app]), now: now, uptime: 4).source == .activeCall(app: app))
        #expect(detector.evaluate(event: nil, privacy: .none, now: now, uptime: 33).isActive)
        #expect(detector.evaluate(event: nil, privacy: .none, now: now, uptime: 34) == .none)
        #expect(detector.evaluate(event: nil, privacy: .init(microphoneInUseUnattributed: true, cameraOn: true), now: now, uptime: 35).isActive)
    }
    @Test func agenda() {
        #expect(AgendaCleaner.clean("  \nJoin Zoom Meeting\nhttps://zoom.us/j/123\nMeeting ID: 123\nPasscode: abc\n- Discuss budget\n- Next steps\n") == "- Discuss budget\n- Next steps")
        #expect(AgendaCleaner.clean("Microsoft Teams meeting\nJoin the meeting now\nhttps://teams.microsoft.com/l/meetup-join/abc\n") == nil)
        #expect(AgendaCleaner.clean("Join with Google Meet\nhttps://meet.google.com/abc\n- Agenda") == "- Agenda")
    }
    @Test func datedAgendaAndZoomInvitation() {
        let notes = "2026-11-28 Launch review\nJane is inviting you to a scheduled Zoom meeting.\n━━━\n+1 555-019-2834 United States\n- Discuss next steps"
        #expect(AgendaCleaner.clean(notes) == "2026-11-28 Launch review\n- Discuss next steps")
    }
    @Test func interactiveTransientsAndScrollTarget() {
        for kind in [TransientKind.meeting, .privacy, .screenshot, .activity] { #expect(kind.hasInteractiveControls) }
        #expect(!TransientKind.volume.hasInteractiveControls)
        #expect(TransientKind.meeting.islandWidth >= 350)
        let config = TeleprompterConfig(scrollSpeed: 10)
        var target = 0.0
        for _ in 0..<30 { target = config.nextScrollOffset(from: target, maximum: 100, elapsed: 0.033) }
        #expect(abs(target - 9.9) < 0.001)
        #expect(config.nextScrollOffset(from: 99.9, maximum: 100, elapsed: 0.033) == 100)
    }
    @Test func notesStayOpen() throws {
        for event: IslandInput in [.collapseTapped, .escape, .togglePinned, .fullScreenChanged(true)] {
            var machine = IslandStateMachine(geometry: try milestoneGeometry())
            _ = machine.send(.selectTab(.notes)); _ = machine.send(.togglePinned)
            #expect(machine.presentation == .expanded(.pinned, .notes))
            #expect(machine.send(.click(CGPoint(x: 300, y: 500))).isEmpty)
            #expect(machine.presentation == .expanded(.pinned, .notes))
            _ = machine.send(event)
            #expect(machine.presentation == .idle)
            #expect(machine.lastTab == .now)
        }
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        _ = machine.send(.togglePinned)
        _ = machine.send(.click(CGPoint(x: 300, y: 500)))
        #expect(machine.presentation == .idle)
    }
    @Test func curveAndSettings() throws {
        let gains = (0...100).map { PerAppVolumeCurve.linearGain(for: Double($0) / 100, muted: false) }
        #expect(gains.first == 0); #expect(gains.last == 1); #expect(gains[50] < 0.5)
        let state = AppVolumeState(app: .init(id: "app", bundleID: "app", name: "App", pids: []), volume: 0.999)
        #expect(state.volumePercent == 100 && !state.needsTap)
        #expect(gains == gains.sorted()); #expect(PerAppVolumeCurve.linearGain(for: 1, muted: true) == 0)
        let encoder = JSONEncoder(); let decoder = JSONDecoder()
        var settings = AppSettings()
        let data = try encoder.encode(settings)
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["cameraNotesConfig", "cameraNotesAutoPromoteInMeetings", "cameraNotesStayOpen", "perAppVolumeEnabled", "rememberAppLevels"] { old.removeValue(forKey: key) }
        let decoded = try decoder.decode(AppSettings.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(decoded.cameraNotesConfig == .init()); #expect(decoded.perAppVolumeEnabled); #expect(!decoded.rememberAppLevels)
        settings.cameraNotesConfig.fontSize = 22; settings.cameraNotesConfig.scrollSpeed = 55
        settings.cameraNotesConfig.pauseOnHover = false; settings.cameraNotesConfig.hideFromScreenShare = false
        settings.cameraNotesAutoPromoteInMeetings = false; settings.cameraNotesStayOpen = false; settings.perAppVolumeEnabled = false; settings.rememberAppLevels = true
        #expect(try decoder.decode(AppSettings.self, from: encoder.encode(settings)) == settings)
    }
}
