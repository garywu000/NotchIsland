import CoreGraphics
import Foundation
import Testing
@testable import IslandCore

@Suite("M7 Camera Notes & Per-App Volume Acceptance")
struct M7AcceptanceTests {
    private static let baseDate = Date(timeIntervalSince1970: 1_800_000_000)
    private static let calendarBlue = RGB(r: 0.2, g: 0.5, b: 0.9)
    private static let zoomURL = URL(string: "https://us02web.zoom.us/j/81234567890")!
    private static let meetURL = URL(string: "https://meet.google.com/abc-defg-hij")!

    private static let zoomApp = CaptureApp(pid: 4101, bundleID: "us.zoom.xos", name: "Zoom")
    private static let nonCallApp = CaptureApp(pid: 4202, bundleID: "com.example.voicerecorder", name: "Voice Recorder")

    private static let insideNotch = CGPoint(x: 756, y: 966)
    private static let outsideExpanded = CGPoint(x: 200, y: 500)
    private static let outsideExpandedLeft = CGPoint(x: 500, y: 900)
    private static let outsideExpandedBelow = CGPoint(x: 756, y: 800)

    private func makeEvent(
        id: String = "evt-1",
        title: String = "Weekly Sync",
        startOffset: TimeInterval,
        duration: TimeInterval = 1800,
        joinURL: URL? = M7AcceptanceTests.zoomURL,
        notes: String? = nil
    ) -> CalendarEventInfo {
        let start = Self.baseDate.addingTimeInterval(startOffset)
        return CalendarEventInfo(
            id: id,
            title: title,
            start: start,
            end: start.addingTimeInterval(duration),
            calendarColor: Self.calendarBlue,
            joinURL: joinURL,
            notes: notes
        )
    }

    private func makeAudioIdentity(
        id: String = "com.spotify.client",
        bundleID: String? = "com.spotify.client",
        name: String = "Spotify",
        pids: [Int32] = [1001]
    ) -> AudioAppIdentity {
        // Assumes natural memberwise initializer for AudioAppIdentity.
        AudioAppIdentity(id: id, bundleID: bundleID, name: name, pids: pids)
    }

    private func makeVolumeState(
        app: AudioAppIdentity? = nil,
        volume: Double = 1.0,
        isMuted: Bool = false,
        isOutputtingAudio: Bool = true,
        status: AudioTapStatus = .direct
    ) -> AppVolumeState {
        // Assumes natural memberwise initializer for AppVolumeState.
        AppVolumeState(
            app: app ?? makeAudioIdentity(),
            volume: volume,
            isMuted: isMuted,
            isOutputtingAudio: isOutputtingAudio,
            status: status
        )
    }

    private func openPinnedTab(_ tab: ExpandedTab, on machine: inout IslandStateMachine) {
        _ = machine.send(.click(Self.insideNotch))
        _ = machine.send(.selectTab(tab))
    }

    // MARK: - MeetingDetector & MeetingContext

    @Test func meetingContextNoneAndComputedProperties() {
        let none = MeetingContext.none
        #expect(none.source == nil)
        #expect(!none.isActive)
        #expect(none.event == nil)
        #expect(none.agendaText == nil)

        let rawNotes = """
        - Review Q4 launch checklist
        - Confirm rollout owner

        Join Zoom Meeting
        https://us02web.zoom.us/j/81234567890
        Meeting ID: 812 3456 7890
        Passcode: 482910
        """
        let eventWithNotes = makeEvent(startOffset: 0, notes: rawNotes)
        let eventWithoutNotes = makeEvent(id: "evt-empty", startOffset: 0, notes: nil)

        // Assumes natural memberwise initializer MeetingContext(source:).
        let calCtx = MeetingContext(source: .calendar(eventWithNotes))
        #expect(calCtx.isActive)
        #expect(calCtx.event == eventWithNotes)
        #expect(calCtx.agendaText == AgendaCleaner.clean(rawNotes))
        #expect(calCtx.agendaText?.contains("Review Q4 launch checklist") == true)

        let callOnlyCtx = MeetingContext(source: .activeCall(app: Self.zoomApp))
        #expect(callOnlyCtx.isActive)
        #expect(callOnlyCtx.event == nil)
        #expect(callOnlyCtx.agendaText == nil)

        let combinedCtx = MeetingContext(source: .calendarAndCall(event: eventWithoutNotes, app: Self.zoomApp))
        #expect(combinedCtx.isActive)
        #expect(combinedCtx.event == eventWithoutNotes)
        #expect(combinedCtx.agendaText == nil)
    }

    @Test func meetingDetectorIdleAndNonMeetingSignalsReturnNone() {
        // Assumes natural zero-argument initializer MeetingDetector().
        var detector = MeetingDetector()

        // Completely idle
        let idle = detector.evaluate(event: nil, privacy: .none, now: Self.baseDate, uptime: 100)
        #expect(idle == .none)
        #expect(!idle.isActive)

        // Unknown non-call app using microphone alone (camera off) is not a meeting
        let nonCallMicOnly = PrivacyUsage(microphoneApps: [Self.nonCallApp], cameraOn: false)
        #expect(detector.evaluate(event: nil, privacy: nonCallMicOnly, now: Self.baseDate, uptime: 101) == .none)

        // Unattributed microphone alone (camera off) is not a meeting
        let unattributedMicOnly = PrivacyUsage(microphoneInUseUnattributed: true, cameraOn: false)
        #expect(detector.evaluate(event: nil, privacy: unattributedMicOnly, now: Self.baseDate, uptime: 102) == .none)

        // Camera alone (no mic) is not a meeting (e.g. Photo Booth / Mirror)
        let cameraOnly = PrivacyUsage(cameraOn: true, cameraLikelyApp: Self.zoomApp)
        #expect(detector.evaluate(event: nil, privacy: cameraOnly, now: Self.baseDate, uptime: 103) == .none)

        // Screen recording alone is not a meeting
        let screenOnly = PrivacyUsage(screenRecording: true)
        #expect(detector.evaluate(event: nil, privacy: screenOnly, now: Self.baseDate, uptime: 104) == .none)
    }

    @Test func meetingDetectorCalendarLeadWindowInProgressAndEndBoundaries() {
        var detector = MeetingDetector()
        let event = makeEvent(startOffset: 300, duration: 1800, joinURL: Self.zoomURL) // starts at +5 min, ends at +35 min

        // 1 s before the 5-minute lead window -> inactive
        let tooEarly = detector.evaluate(
            event: event,
            privacy: .none,
            now: Self.baseDate.addingTimeInterval(-1),
            uptime: 100
        )
        #expect(tooEarly == .none)

        // Exactly 5 minutes before start -> promoted
        let atLeadBoundary = detector.evaluate(
            event: event,
            privacy: .none,
            now: Self.baseDate,
            uptime: 101
        )
        #expect(atLeadBoundary.isActive)
        #expect(atLeadBoundary.source == .calendar(event))
        #expect(atLeadBoundary.event == event)

        // At exact start and mid-meeting -> stays promoted
        let atStart = detector.evaluate(
            event: event,
            privacy: .none,
            now: Self.baseDate.addingTimeInterval(300),
            uptime: 401
        )
        #expect(atStart.source == .calendar(event))

        let midMeeting = detector.evaluate(
            event: event,
            privacy: .none,
            now: Self.baseDate.addingTimeInterval(1200),
            uptime: 1301
        )
        #expect(midMeeting.source == .calendar(event))

        // Just before end -> still promoted
        let justBeforeEnd = detector.evaluate(
            event: event,
            privacy: .none,
            now: Self.baseDate.addingTimeInterval(2099),
            uptime: 2200
        )
        #expect(justBeforeEnd.source == .calendar(event))

        // Fresh detector after event end -> inactive
        var fresh = MeetingDetector()
        let afterEnd = fresh.evaluate(
            event: event,
            privacy: .none,
            now: Self.baseDate.addingTimeInterval(2100),
            uptime: 100
        )
        #expect(afterEnd == .none)

        // Custom leadMinutes = 0: does not promote early, promotes once started
        var zeroLead = MeetingDetector()
        let beforeStart = zeroLead.evaluate(
            event: event,
            privacy: .none,
            now: Self.baseDate.addingTimeInterval(299),
            uptime: 100,
            leadMinutes: 0
        )
        #expect(beforeStart == .none)
        let afterStart = zeroLead.evaluate(
            event: event,
            privacy: .none,
            now: Self.baseDate.addingTimeInterval(300),
            uptime: 101,
            leadMinutes: 0
        )
        #expect(afterStart.source == .calendar(event))
    }

    @Test func meetingDetectorCalendarRequiresJoinLinkWhileActiveCallPromotesRegardless() {
        var detector = MeetingDetector()
        // In-progress calendar event with NO join link (e.g. "Focus Time" or "Lunch")
        let noLinkEvent = makeEvent(id: "evt-nolink", title: "Focus Block", startOffset: -60, duration: 1800, joinURL: nil)

        // Calendar alone without a join link must NOT promote
        let calOnly = detector.evaluate(event: noLinkEvent, privacy: .none, now: Self.baseDate, uptime: 100)
        #expect(calOnly == .none)

        // Known call app on mic promotes regardless of missing join link
        let callPrivacy = PrivacyUsage(microphoneApps: [Self.zoomApp], cameraOn: false)
        let withCall = detector.evaluate(event: noLinkEvent, privacy: callPrivacy, now: Self.baseDate, uptime: 101)
        #expect(withCall.isActive)
        #expect(withCall.source != .calendar(noLinkEvent))
    }

    @Test func meetingDetectorKnownCallAppMicAndCameraPlusMicPromoteWithoutCalendar() {
        #expect(!MeetingDetector.knownCallBundleIDs.isEmpty)
        #expect(MeetingDetector.knownCallBundleIDs.contains("us.zoom.xos"))

        // 1. Known call app on mic alone, no calendar event
        var d1 = MeetingDetector()
        let knownCallMic = PrivacyUsage(microphoneApps: [Self.zoomApp], cameraOn: false)
        let ctx1 = d1.evaluate(event: nil, privacy: knownCallMic, now: Self.baseDate, uptime: 100)
        #expect(ctx1.isActive)
        #expect(ctx1.source == .activeCall(app: Self.zoomApp))
        #expect(ctx1.event == nil)

        // 2. Unknown app with BOTH camera and mic active, no calendar event
        var d2 = MeetingDetector()
        let unknownCamMic = PrivacyUsage(
            microphoneApps: [Self.nonCallApp],
            cameraOn: true,
            cameraLikelyApp: Self.nonCallApp
        )
        let ctx2 = d2.evaluate(event: nil, privacy: unknownCamMic, now: Self.baseDate, uptime: 100)
        #expect(ctx2.isActive)
        #expect(ctx2.source == .activeCall(app: Self.nonCallApp))

        // 3. Unattributed mic + camera active (no app attribution)
        var d3 = MeetingDetector()
        let unattributedCamMic = PrivacyUsage(microphoneInUseUnattributed: true, cameraOn: true)
        let ctx3 = d3.evaluate(event: nil, privacy: unattributedCamMic, now: Self.baseDate, uptime: 100)
        #expect(ctx3.isActive)
        #expect(ctx3.source == .activeCall(app: nil))

        // 4. Both in-progress calendar call and active call -> .calendarAndCall
        var d4 = MeetingDetector()
        let callEvent = makeEvent(startOffset: -120, duration: 1800, joinURL: Self.meetURL, notes: "- Demo item")
        let ctx4 = d4.evaluate(event: callEvent, privacy: knownCallMic, now: Self.baseDate, uptime: 100)
        #expect(ctx4.isActive)
        #expect(ctx4.source == .calendarAndCall(event: callEvent, app: Self.zoomApp))
        #expect(ctx4.event == callEvent)
        #expect(ctx4.agendaText?.contains("Demo item") == true)
    }

    @Test func meetingDetectorHysteresisHoldsThroughMicFlickerAndExpiresAfterCooldown() {
        var detector = MeetingDetector()
        let zoomMic = PrivacyUsage(microphoneApps: [Self.zoomApp])

        // Active at uptime 100
        let initial = detector.evaluate(event: nil, privacy: zoomMic, now: Self.baseDate, uptime: 100.0)
        #expect(initial.isActive)

        // Mic flickers off at 100.1 -> held across < 30 s window (15 s and 29 s later)
        let dropStart = detector.evaluate(event: nil, privacy: .none, now: Self.baseDate, uptime: 100.1)
        #expect(dropStart.isActive)

        let midCooldown = detector.evaluate(event: nil, privacy: .none, now: Self.baseDate, uptime: 115.0)
        #expect(midCooldown.isActive)

        let nearExpiry = detector.evaluate(event: nil, privacy: .none, now: Self.baseDate, uptime: 129.0)
        #expect(nearExpiry.isActive)

        // Mic returns before 30 s -> stays active and resets cooldown window
        let recovered = detector.evaluate(event: nil, privacy: zoomMic, now: Self.baseDate, uptime: 129.5)
        #expect(recovered.isActive)
        #expect(recovered.source == .activeCall(app: Self.zoomApp))

        // Drops again at 129.6 -> must hold at +25 s (154.5), NOT expire from original 100.0 drop
        _ = detector.evaluate(event: nil, privacy: .none, now: Self.baseDate, uptime: 129.6)
        let heldAfterReset = detector.evaluate(event: nil, privacy: .none, now: Self.baseDate, uptime: 154.5)
        #expect(heldAfterReset.isActive)

        // Past 30 s cooldown from 129.6 -> returns .none
        let expired = detector.evaluate(event: nil, privacy: .none, now: Self.baseDate, uptime: 161.0)
        #expect(expired == .none)
        #expect(!expired.isActive)

        // Repeated evaluations after expiry remain idempotently .none
        let stillIdle = detector.evaluate(event: nil, privacy: .none, now: Self.baseDate, uptime: 200.0)
        #expect(stillIdle == .none)

        // Custom cooldownSeconds = 0 expires immediately on drop
        var noCooldown = MeetingDetector()
        #expect(noCooldown.evaluate(event: nil, privacy: zoomMic, now: Self.baseDate, uptime: 10.0, cooldownSeconds: 0).isActive)
        #expect(noCooldown.evaluate(event: nil, privacy: .none, now: Self.baseDate, uptime: 10.5, cooldownSeconds: 0) == .none)
    }

    // MARK: - AgendaCleaner

    @Test func agendaCleanerEmptyNilAndWhitespaceReturnNil() {
        #expect(AgendaCleaner.clean(nil) == nil)
        #expect(AgendaCleaner.clean("") == nil)
        #expect(AgendaCleaner.clean("   \n\t\r\n   ") == nil)
    }

    @Test func agendaCleanerPreservesPureUserAgendaAndTrimsWhitespace() {
        let raw = "\n  - Walk through M7 demo\n  - Confirm audio safety gates\n  - Next steps  \n\n"
        let cleaned = AgendaCleaner.clean(raw)
        #expect(cleaned != nil)
        #expect(cleaned?.contains("- Walk through M7 demo") == true)
        #expect(cleaned?.contains("- Confirm audio safety gates") == true)
        #expect(cleaned?.contains("- Next steps") == true)
        // Idempotent
        #expect(AgendaCleaner.clean(cleaned) == cleaned)
    }

    @Test func agendaCleanerStripsZoomBoilerplateAndPreservesAgenda() {
        let withAgenda = """
        Quarterly sync:
        - Ship per-app volume mixer
        - Review screen-share privacy behavior

        ──────────
        Alice is inviting you to a scheduled Zoom meeting.

        Join Zoom Meeting
        https://us02web.zoom.us/j/81234567890?pwd=secretToken123

        Meeting ID: 812 3456 7890
        Passcode: 482910

        One tap mobile
        +16699006833,,81234567890# US (San Jose)

        Dial by your location
        +1 669 900 6833 US (San Jose)
        Find your local number: https://us02web.zoom.us/u/kcExample
        """
        let cleaned = AgendaCleaner.clean(withAgenda)
        #expect(cleaned != nil)
        #expect(cleaned?.contains("Quarterly sync:") == true)
        #expect(cleaned?.contains("- Ship per-app volume mixer") == true)
        #expect(cleaned?.contains("- Review screen-share privacy behavior") == true)
        #expect(cleaned?.contains("Join Zoom Meeting") == false)
        #expect(cleaned?.contains("us02web.zoom.us") == false)
        #expect(cleaned?.contains("Meeting ID:") == false)
        #expect(cleaned?.contains("Passcode:") == false)
        #expect(cleaned?.contains("One tap mobile") == false)
        #expect(AgendaCleaner.clean(cleaned) == cleaned)

        let boilerplateOnly = """
        Join Zoom Meeting
        https://us02web.zoom.us/j/81234567890?pwd=secretToken123

        Meeting ID: 812 3456 7890
        Passcode: 482910
        """
        #expect(AgendaCleaner.clean(boilerplateOnly) == nil)
    }

    @Test func agendaCleanerStripsGoogleMeetAndTeamsBoilerplate() {
        let meetInvite = """
        1. Review telemetry graphs
        2. Decide beta rollout date

        -::~:~::~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~::~:~::-
        Join with Google Meet: https://meet.google.com/abc-defg-hij
        Or dial: (US) +1 555-010-9999 PIN: 123456789#
        More phone numbers: https://tel.meet/abc-defg-hij?pin=123456789
        Learn more about Meet at: https://support.google.com/a/users/answer/9282720

        Please do not edit this section.
        -::~:~::~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~::~:~::-
        """
        let cleanedMeet = AgendaCleaner.clean(meetInvite)
        #expect(cleanedMeet != nil)
        #expect(cleanedMeet?.contains("1. Review telemetry graphs") == true)
        #expect(cleanedMeet?.contains("2. Decide beta rollout date") == true)
        #expect(cleanedMeet?.contains("meet.google.com") == false)
        #expect(cleanedMeet?.contains("Please do not edit this section") == false)
        #expect(cleanedMeet?.contains("-::~:~::") == false)

        let meetOnly = """
        -::~:~::~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~::~:~::-
        Join with Google Meet: https://meet.google.com/abc-defg-hij
        Please do not edit this section.
        -::~:~::~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~::~:~::-
        """
        #expect(AgendaCleaner.clean(meetOnly) == nil)

        let teamsInvite = """
        Design critique:
        • Teleprompter column width
        • Hover pause responsiveness

        ________________________________________________________________________________
        Microsoft Teams Need help?
        Join the meeting now
        https://teams.microsoft.com/l/meetup-join/19%3ameeting_example
        Meeting ID: 234 567 890 123
        Passcode: AbCdEf
        Dial in by phone
        +1 555-019-2834,,987654321# United States
        For organizers: Meeting options | Reset dial-in PIN
        ________________________________________________________________________________
        """
        let cleanedTeams = AgendaCleaner.clean(teamsInvite)
        #expect(cleanedTeams != nil)
        #expect(cleanedTeams?.contains("Design critique:") == true)
        #expect(cleanedTeams?.contains("Teleprompter column width") == true)
        #expect(cleanedTeams?.contains("Hover pause responsiveness") == true)
        #expect(cleanedTeams?.contains("Microsoft Teams") == false)
        #expect(cleanedTeams?.contains("Join the meeting now") == false)
        #expect(cleanedTeams?.contains("teams.microsoft.com") == false)
        #expect(cleanedTeams?.contains("Meeting ID:") == false)
        #expect(cleanedTeams?.contains("Passcode:") == false)

        let teamsOnly = """
        ________________________________________________________________________________
        Microsoft Teams Need help?
        Join the meeting now
        Meeting ID: 234 567 890 123
        Passcode: AbCdEf
        ________________________________________________________________________________
        """
        #expect(AgendaCleaner.clean(teamsOnly) == nil)
    }

    // MARK: - PerAppVolumeCurve & Audio Volume Types

    @Test func perAppVolumeCurveEndpointsMutedPerceptualMidpointAndMonotonicity() {
        // Exact endpoints
        #expect(PerAppVolumeCurve.linearGain(for: 0.0, muted: false) == 0.0)
        #expect(PerAppVolumeCurve.linearGain(for: 1.0, muted: false) == 1.0)

        // Muted always yields exact 0.0 across valid and invalid inputs
        for slider in [-1.0, 0.0, 0.25, 0.5, 0.75, 1.0, 2.0, .nan, .infinity, -.infinity] {
            #expect(PerAppVolumeCurve.linearGain(for: slider, muted: true) == 0.0)
        }

        // Perceptual midpoint must be strictly between 0 and 0.5 linear amplitude
        let midpoint = PerAppVolumeCurve.linearGain(for: 0.5, muted: false)
        #expect(midpoint > 0.0)
        #expect(midpoint < 0.5)

        // Monotonic non-decreasing across 101 fine samples, and strictly increasing across coarse steps
        var previous: Float = -1.0
        for step in 0...100 {
            let slider = Double(step) / 100.0
            let gain = PerAppVolumeCurve.linearGain(for: slider, muted: false)
            #expect(gain.isFinite)
            #expect(gain >= 0.0 && gain <= 1.0)
            #expect(gain >= previous)
            previous = gain
        }

        let coarseSliders = [0.0, 0.1, 0.25, 0.5, 0.75, 0.9, 1.0]
        let coarseGains = coarseSliders.map { PerAppVolumeCurve.linearGain(for: $0, muted: false) }
        for i in 0..<(coarseGains.count - 1) {
            #expect(coarseGains[i] < coarseGains[i + 1])
        }
    }

    @Test func perAppVolumeCurveClampsOutOfRangeAndHandlesNaNSafely() {
        // Below 0 clamps to 0.0
        #expect(PerAppVolumeCurve.linearGain(for: -0.001, muted: false) == 0.0)
        #expect(PerAppVolumeCurve.linearGain(for: -10.0, muted: false) == 0.0)
        #expect(PerAppVolumeCurve.linearGain(for: -.infinity, muted: false) == 0.0)

        // Above 1 clamps to 1.0 (never amplifies above unity)
        #expect(PerAppVolumeCurve.linearGain(for: 1.001, muted: false) == 1.0)
        #expect(PerAppVolumeCurve.linearGain(for: 5.0, muted: false) == 1.0)
        #expect(PerAppVolumeCurve.linearGain(for: .infinity, muted: false) == 1.0)

        // NaN must never propagate into audio render gain
        let nanGain = PerAppVolumeCurve.linearGain(for: .nan, muted: false)
        #expect(nanGain.isFinite)
        #expect(nanGain >= 0.0 && nanGain <= 1.0)
    }

    @Test func appVolumeStateNeedsTapBoundariesAndIdentities() throws {
        // 100% unmuted -> no tap needed
        #expect(!makeVolumeState(volume: 1.0, isMuted: false).needsTap)
        // At and above 0.999 threshold unmuted -> no tap needed
        #expect(!makeVolumeState(volume: 0.999, isMuted: false).needsTap)
        #expect(!makeVolumeState(volume: 0.9995, isMuted: false).needsTap)

        // Strictly below 0.999 unmuted -> tap needed
        #expect(makeVolumeState(volume: 0.9989, isMuted: false).needsTap)
        #expect(makeVolumeState(volume: 0.5, isMuted: false).needsTap)
        #expect(makeVolumeState(volume: 0.0, isMuted: false).needsTap)

        // Muted ALWAYS needs a tap, even at slider == 1.0
        #expect(makeVolumeState(volume: 1.0, isMuted: true).needsTap)
        #expect(makeVolumeState(volume: 0.999, isMuted: true).needsTap)
        #expect(makeVolumeState(volume: 0.0, isMuted: true).needsTap)

        // needsTap is independent of isOutputtingAudio and status
        #expect(makeVolumeState(volume: 0.4, isMuted: false, isOutputtingAudio: false, status: .needsPermission).needsTap)
        #expect(!makeVolumeState(volume: 1.0, isMuted: false, isOutputtingAudio: true, status: .failed("err")).needsTap)

        // AudioAppIdentity Codable round-trip & AppVolumeState.id forwarding
        let multiProcess = makeAudioIdentity(id: "com.google.Chrome", bundleID: "com.google.Chrome", name: "Google Chrome", pids: [101, 102, 103])
        let pidFallback = makeAudioIdentity(id: "pid:9001", bundleID: nil, name: "ffmpeg", pids: [9001])
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        #expect(try decoder.decode(AudioAppIdentity.self, from: encoder.encode(multiProcess)) == multiProcess)
        #expect(try decoder.decode(AudioAppIdentity.self, from: encoder.encode(pidFallback)) == pidFallback)

        let state = makeVolumeState(app: multiProcess, volume: 0.6, isMuted: false, status: .active)
        #expect(state.id == multiProcess.id)

        // AudioTapStatus cases are distinct and Hashable
        let statuses: Set<AudioTapStatus> = [
            .direct,
            .active,
            .needsPermission,
            .failed("device lost"),
            .failed("timeout")
        ]
        #expect(statuses.count == 5)
    }

    // MARK: - CameraNote & TeleprompterConfig

    @Test func cameraNoteAndTeleprompterConfigDefaultsAndCodableRoundTrip() throws {
        let noteID = UUID()
        // Assumes natural memberwise initializer CameraNote(id:title:body:updatedAt:).
        let note = CameraNote(
            id: noteID,
            title: "All-Hands Talking Points",
            body: "Line 1\nLine 2 🎙️",
            updatedAt: Self.baseDate
        )
        let emptyNote = CameraNote(id: UUID(), title: "", body: "", updatedAt: Self.baseDate)

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        #expect(try decoder.decode(CameraNote.self, from: encoder.encode(note)) == note)
        #expect(try decoder.decode(CameraNote.self, from: encoder.encode(emptyNote)) == emptyNote)
        #expect(note.id == noteID)

        let defaultConfig = TeleprompterConfig()
        #expect(defaultConfig.fontSize == 17)
        #expect(defaultConfig.scrollSpeed == 28)
        #expect(defaultConfig.pauseOnHover == true)
        #expect(defaultConfig.hideFromScreenShare == true)

        // Boundary values within allowed ranges (13...24, 10...90) round-trip cleanly
        // Assumes natural memberwise initializer TeleprompterConfig(fontSize:scrollSpeed:pauseOnHover:hideFromScreenShare:).
        let minConfig = TeleprompterConfig(fontSize: 13, scrollSpeed: 10, pauseOnHover: false, hideFromScreenShare: false)
        let maxConfig = TeleprompterConfig(fontSize: 24, scrollSpeed: 90, pauseOnHover: true, hideFromScreenShare: true)
        #expect(try decoder.decode(TeleprompterConfig.self, from: encoder.encode(minConfig)) == minConfig)
        #expect(try decoder.decode(TeleprompterConfig.self, from: encoder.encode(maxConfig)) == maxConfig)
    }

    // MARK: - ExpandedTab & IslandStateMachine

    @Test func expandedTabIncludesHiddenNotesAndAudioNotInVisibleTabs() throws {
        #expect(ExpandedTab.allCases.contains(.notes))
        #expect(ExpandedTab.allCases.contains(.audio))
        #expect(ExpandedTab.visibleTabs == [.now, .clipboard, .shelf, .menuBar])
        #expect(!ExpandedTab.visibleTabs.contains(.notes))
        #expect(!ExpandedTab.visibleTabs.contains(.audio))
        #expect(!ExpandedTab.visibleTabs.contains(.mirror))

        // selectTab allows .notes and .audio on both notched and floating displays
        var notched = IslandStateMachine(geometry: try milestoneGeometry())
        _ = notched.send(.togglePinned)
        #expect(notched.send(.selectTab(.notes)).isEmpty)
        #expect(notched.presentation == .expanded(.pinned, .notes))
        #expect(notched.send(.selectTab(.audio)).isEmpty)
        #expect(notched.presentation == .expanded(.pinned, .audio))

        let floatingGeometry = NotchGeometry(floatingOn: CGRect(x: 0, y: 0, width: 1920, height: 1080), menuBarInset: 24)
        var floating = IslandStateMachine(geometry: floatingGeometry)
        _ = floating.send(.togglePinned)
        #expect(floating.send(.selectTab(.notes)).isEmpty)
        #expect(floating.presentation == .expanded(.pinned, .notes))
        #expect(floating.send(.selectTab(.audio)).isEmpty)
        #expect(floating.presentation == .expanded(.pinned, .audio))
    }

    @Test func stateMachinePinnedNotesStaysOpenOnOutsideClickWhenEnabled() throws {
        var machine = IslandStateMachine(geometry: try milestoneGeometry())
        #expect(machine.notesStayOpen == true)

        openPinnedTab(.notes, on: &machine)
        #expect(machine.presentation == .expanded(.pinned, .notes))
        #expect(!machine.currentSpec.frame.contains(Self.outsideExpanded))
        #expect(!machine.currentSpec.frame.contains(Self.outsideExpandedLeft))
        #expect(!machine.currentSpec.frame.contains(Self.outsideExpandedBelow))

        // Outside clicks must NOT dismiss .expanded(.pinned, .notes)
        #expect(machine.send(.click(Self.outsideExpanded)).isEmpty)
        #expect(machine.presentation == .expanded(.pinned, .notes))
        #expect(machine.send(.click(Self.outsideExpandedLeft)).isEmpty)
        #expect(machine.presentation == .expanded(.pinned, .notes))
        #expect(machine.send(.click(Self.outsideExpandedBelow)).isEmpty)
        #expect(machine.presentation == .expanded(.pinned, .notes))

        // Turning notesStayOpen off restores outside-click dismissal
        machine.notesStayOpen = false
        #expect(machine.send(.click(Self.outsideExpanded)).isEmpty)
        #expect(machine.presentation == .idle)
    }

    @Test func stateMachineNotesStillClosesOnExplicitDismissInputsAndHoverOutsideClick() throws {
        let geometry = try milestoneGeometry()

        // Explicit close actions always close .expanded(.pinned, .notes) even with notesStayOpen == true
        let dismissInputs: [IslandInput] = [
            .collapseTapped,
            .escape,
            .togglePinned,
            .fullScreenChanged(true)
        ]
        for input in dismissInputs {
            var machine = IslandStateMachine(geometry: geometry)
            machine.notesStayOpen = true
            openPinnedTab(.notes, on: &machine)
            #expect(machine.presentation == .expanded(.pinned, .notes))

            _ = machine.send(input)
            #expect(machine.presentation == .idle)
            #expect(machine.lastTab == .now)
        }

        // Hover-opened .notes (not pinned) still closes on outside click
        var hoverMachine = IslandStateMachine(geometry: geometry)
        hoverMachine.notesStayOpen = true
        _ = hoverMachine.send(.pointerMoved(Self.insideNotch, time: 1.0, buttonsDown: false))
        _ = hoverMachine.send(.timerFired(.dwellOpen))
        _ = hoverMachine.send(.selectTab(.notes))
        #expect(hoverMachine.presentation == .expanded(.hover, .notes))
        _ = hoverMachine.send(.click(Self.outsideExpanded))
        #expect(hoverMachine.presentation == .idle)
        #expect(hoverMachine.lastTab == .now)
    }

    @Test func stateMachineOtherTabsRetainOutsideClickToCloseAndResetTransientLastTabs() throws {
        let geometry = try milestoneGeometry()

        // Every non-notes tab still closes on outside click when notesStayOpen == true
        let otherTabs: [ExpandedTab] = [.now, .clipboard, .shelf, .menuBar, .mirror, .audio]
        for tab in otherTabs {
            var machine = IslandStateMachine(geometry: geometry)
            machine.notesStayOpen = true
            openPinnedTab(tab, on: &machine)
            #expect(machine.presentation == .expanded(.pinned, tab))

            #expect(machine.send(.click(Self.outsideExpanded)).isEmpty)
            #expect(machine.presentation == .idle)

            // Hidden/ephemeral tabs (.mirror, .notes, .audio) reset lastTab to .now on close;
            // normal tabs remember lastTab.
            if tab == .mirror || tab == .audio {
                #expect(machine.lastTab == .now)
            } else {
                #expect(machine.lastTab == tab)
            }
        }

        // Reopening after closing .notes or .audio lands back on .now
        for hiddenTab: ExpandedTab in [.mirror, .notes, .audio] {
            var machine = IslandStateMachine(geometry: geometry)
            openPinnedTab(hiddenTab, on: &machine)
            _ = machine.send(.escape)
            #expect(machine.lastTab == .now)
            _ = machine.send(.togglePinned)
            #expect(machine.presentation == .expanded(.pinned, .now))
        }
    }

    // MARK: - AppSettings & QuickControl M7 Compatibility

    @Test func appSettingsM7DefaultsAndQuickControlCameraNotes() throws {
        let settings = AppSettings()
        #expect(settings.version == 1)
        #expect(settings.cameraNotesConfig == TeleprompterConfig())
        #expect(settings.cameraNotesAutoPromoteInMeetings == true)
        #expect(settings.cameraNotesStayOpen == true)
        #expect(settings.perAppVolumeEnabled == true)

        // QuickControl.cameraNotes exists and is Codable, but is NOT in default quickControls
        #expect(QuickControl.allCases.contains(.cameraNotes))
        #expect(!settings.quickControls.contains(.cameraNotes))
        #expect(settings.quickControls == [.focus, .keepAwake, .muteMicrophone, .darkMode])

        let encodedControl = try JSONEncoder().encode(QuickControl.cameraNotes)
        #expect(try JSONDecoder().decode(QuickControl.self, from: encodedControl) == .cameraNotes)
    }

    @Test func appSettingsDecodesLegacyM6JSONCleanlyAndRoundTripsM7Fields() throws {
        // 1. Minimal legacy v1 JSON with zero M7 fields
        let minimal = try AppSettings.decode(Data("{\"version\":1}".utf8))
        #expect(minimal.version == 1)
        #expect(minimal.cameraNotesConfig == TeleprompterConfig())
        #expect(minimal.cameraNotesAutoPromoteInMeetings == true)
        #expect(minimal.cameraNotesStayOpen == true)
        #expect(minimal.perAppVolumeEnabled == true)

        // 2. Full M6-era JSON without any M7 keys
        let legacyM6JSON = """
        {
            "version": 1,
            "hoverDelay": 0.4,
            "disabledPopups": ["privacy"],
            "nowPlayingEnabled": false,
            "onboardingCompleted": true,
            "clipboardEnabled": true,
            "clipboardLimit": 40,
            "privacyIndicatorEnabled": false,
            "quickControls": ["focus", "darkMode"],
            "focusShortcutName": "Work Focus",
            "keepAwakeDefaultMinutes": 90
        }
        """
        let decodedLegacy = try AppSettings.decode(Data(legacyM6JSON.utf8))
        // Legacy M6 values preserved
        #expect(decodedLegacy.hoverDelay == 0.4)
        #expect(!decodedLegacy.shows(.privacy))
        #expect(!decodedLegacy.nowPlayingEnabled)
        #expect(decodedLegacy.privacyIndicatorEnabled == false)
        #expect(decodedLegacy.quickControls == [.focus, .darkMode])
        #expect(decodedLegacy.focusShortcutName == "Work Focus")
        #expect(decodedLegacy.keepAwakeDefaultMinutes == 90)
        // M7 defaults populated cleanly
        #expect(decodedLegacy.cameraNotesConfig == TeleprompterConfig())
        #expect(decodedLegacy.cameraNotesAutoPromoteInMeetings == true)
        #expect(decodedLegacy.cameraNotesStayOpen == true)
        #expect(decodedLegacy.perAppVolumeEnabled == true)

        // 3. Partial M7 JSON (some M7 keys present, others omitted)
        let partialM7JSON = """
        {
            "version": 1,
            "cameraNotesStayOpen": false,
            "perAppVolumeEnabled": false
        }
        """
        let decodedPartial = try AppSettings.decode(Data(partialM7JSON.utf8))
        #expect(decodedPartial.cameraNotesStayOpen == false)
        #expect(decodedPartial.perAppVolumeEnabled == false)
        #expect(decodedPartial.cameraNotesAutoPromoteInMeetings == true)
        #expect(decodedPartial.cameraNotesConfig == TeleprompterConfig())

        // 4. Full round-trip of all M7 fields including QuickControl.cameraNotes
        var custom = AppSettings()
        custom.cameraNotesConfig = TeleprompterConfig(
            fontSize: 21,
            scrollSpeed: 55,
            pauseOnHover: false,
            hideFromScreenShare: false
        )
        custom.cameraNotesAutoPromoteInMeetings = false
        custom.cameraNotesStayOpen = false
        custom.perAppVolumeEnabled = false
        custom.quickControls = [.cameraNotes, .muteMicrophone, .focus]

        let roundTripped = try AppSettings.decode(JSONEncoder().encode(custom))
        #expect(roundTripped == custom)
        #expect(roundTripped.version == 1)
        #expect(roundTripped.cameraNotesConfig.fontSize == 21)
        #expect(roundTripped.cameraNotesConfig.scrollSpeed == 55)
        #expect(roundTripped.cameraNotesConfig.pauseOnHover == false)
        #expect(roundTripped.cameraNotesConfig.hideFromScreenShare == false)
        #expect(roundTripped.cameraNotesAutoPromoteInMeetings == false)
        #expect(roundTripped.cameraNotesStayOpen == false)
        #expect(roundTripped.perAppVolumeEnabled == false)
        #expect(roundTripped.quickControls == [.cameraNotes, .muteMicrophone, .focus])
    }

    @Test func appSettingsClampsOutOfRangeTeleprompterConfigAndRejectsInvalidM7JSON() throws {
        // Out-of-range fontSize (13...24) and scrollSpeed (10...90) are clamped on decode
        let lowOutOfRange = """
        {
            "version": 1,
            "cameraNotesConfig": {
                "fontSize": 4,
                "scrollSpeed": 1,
                "pauseOnHover": true,
                "hideFromScreenShare": true
            }
        }
        """
        let decodedLow = try AppSettings.decode(Data(lowOutOfRange.utf8))
        #expect(decodedLow.cameraNotesConfig.fontSize == 13)
        #expect(decodedLow.cameraNotesConfig.scrollSpeed == 10)

        let highOutOfRange = """
        {
            "version": 1,
            "cameraNotesConfig": {
                "fontSize": 60,
                "scrollSpeed": 300,
                "pauseOnHover": false,
                "hideFromScreenShare": false
            }
        }
        """
        let decodedHigh = try AppSettings.decode(Data(highOutOfRange.utf8))
        #expect(decodedHigh.cameraNotesConfig.fontSize == 24)
        #expect(decodedHigh.cameraNotesConfig.scrollSpeed == 90)

        // Malformed M7 fields & unsupported version throw
        let invalidPayloads = [
            "{\"version\":2,\"perAppVolumeEnabled\":true}",
            "{\"version\":1,\"perAppVolumeEnabled\":\"true\"}",
            "{\"version\":1,\"cameraNotesStayOpen\":1}",
            "{\"version\":1,\"cameraNotesAutoPromoteInMeetings\":\"yes\"}",
            "{\"version\":1,\"cameraNotesConfig\":\"invalid\"}"
        ]
        for payload in invalidPayloads {
            #expect(throws: (any Error).self) {
                _ = try AppSettings.decode(Data(payload.utf8))
            }
        }
    }

    // MARK: - Concurrency & Sendable Isolation

    @Test func m7CoreTypesConcurrentSendableValueSemantics() async throws {
        let geometry = try milestoneGeometry()
        let baseDetector = MeetingDetector()
        let baseSettings = AppSettings()
        let baseMachine = IslandStateMachine(geometry: geometry)
        let callEvent = makeEvent(startOffset: 60, joinURL: Self.zoomURL, notes: "- Agenda item")

        let results = await withTaskGroup(of: (Bool, Float, IslandPresentation).self) { group in
            for i in 0..<12 {
                group.addTask {
                    var detectorCopy = baseDetector
                    var settingsCopy = baseSettings
                    var machineCopy = baseMachine

                    let ctx: MeetingContext
                    let gain: Float
                    if i.isMultiple(of: 2) {
                        ctx = detectorCopy.evaluate(event: callEvent, privacy: .none, now: Self.baseDate, uptime: 100)
                        gain = PerAppVolumeCurve.linearGain(for: 0.5, muted: false)
                        _ = machineCopy.send(.togglePinned)
                        _ = machineCopy.send(.selectTab(.notes))
                        _ = machineCopy.send(.click(Self.outsideExpanded))
                    } else {
                        settingsCopy.cameraNotesStayOpen = false
                        ctx = detectorCopy.evaluate(event: nil, privacy: .none, now: Self.baseDate, uptime: 100)
                        gain = PerAppVolumeCurve.linearGain(for: 0.5, muted: true)
                        machineCopy.notesStayOpen = settingsCopy.cameraNotesStayOpen
                        _ = machineCopy.send(.togglePinned)
                        _ = machineCopy.send(.selectTab(.notes))
                        _ = machineCopy.send(.click(Self.outsideExpanded))
                    }
                    return (ctx.isActive, gain, machineCopy.presentation)
                }
            }

            var collected: [(Bool, Float, IslandPresentation)] = []
            for await item in group {
                collected.append(item)
            }
            return collected
        }

        // Originals remain untouched
        #expect(baseSettings.cameraNotesStayOpen == true)
        #expect(baseMachine.presentation == .idle)

        #expect(results.filter { $0.0 && $0.1 > 0 && $0.1 < 0.5 && $0.2 == .expanded(.pinned, .notes) }.count == 6)
        #expect(results.filter { !$0.0 && $0.1 == 0.0 && $0.2 == .idle }.count == 6)
    }
}
