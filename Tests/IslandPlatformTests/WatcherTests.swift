import Foundation
import EventKit
import IslandCore
import Testing
@testable import IslandPlatform

@Test func inputBadgeUsesNativeLanguage() {
    #expect(InputSourceWatcher.shortName(language: "ja", sourceID: "com.apple.inputmethod.Kotoeri") == "日")
    #expect(InputSourceWatcher.shortName(language: "en-US", sourceID: "com.apple.keylayout.US") == "E")
}

@Test func inputBadgeFallsBackToShortSourceID() {
    for language in [nil, "", "und", "zz"] as [String?] {
        #expect(InputSourceWatcher.shortName(language: language, sourceID: "com.apple.keylayout.ABC") == "AB")
    }
    #expect(InputSourceWatcher.shortName(language: nil, sourceID: "拼") == "拼")
}

@Test func calendarLinksRespectFieldAndTextOrder() {
    let meet = URL(string: "https://meet.google.com/abc-defg-hij")
    let teams = "https://teams.microsoft.com/l/meetup-join/example"
    let zoom = "https://school.zoom.us/j/123?pwd=abc"
    #expect(CalendarService.joinURL(url: meet, location: teams, notes: zoom) == meet)
    #expect(CalendarService.joinURL(url: nil, location: "Room 5 (\(zoom))", notes: teams)?.absoluteString == zoom)
    #expect(CalendarService.joinURL(url: nil, location: nil, notes: "備考： \(teams) or \(zoom)")?.absoluteString == teams)
}

@Test func calendarLinksRequireHTTPSAndApprovedHost() {
    #expect(CalendarService.joinURL(url: URL(string: "http://zoom.us/j/1"),
                                    location: "https://example.org/path/meet.google.com",
                                    notes: "http://teams.live.com/meet or mailto:someone@webex.com") == nil)
    #expect(CalendarService.joinURL(url: nil, location: nil, notes: nil) == nil)
    for host in ["zoom.us", "school.zoom.us", "zoom.com", "school.zoom.com", "meet.google.com",
                 "teams.microsoft.com", "teams.live.com", "eu.webex.com", "webex.com"] {
        let link = "https://\(host)/meeting"
        #expect(CalendarService.joinURL(url: nil, location: "Office", notes: link)?.absoluteString == link)
    }
    for host in ["zoom.us.example.com", "evilzoom.us", "evilzoom.com", "meet.google.com.example.org",
                 "evilteams.microsoft.com", "teams.live.com.example.org", "evilwebex.com"] {
        let link = "https://\(host)/meeting"
        #expect(CalendarService.joinURL(url: URL(string: link), location: link, notes: link) == nil)
    }
    #expect(CalendarService.joinURL(url: URL(string: "https://zoom.us.example.com/j/1"),
                                    location: "https://evilzoom.us/j/2", notes: "https://zoom.com/j/3")?.absoluteString == "https://zoom.com/j/3")
}

@Test func calendarWindowChecksStartAndEndBoundaries() {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let now = Date(timeIntervalSinceReferenceDate: 12 * 3600)
    func includes(_ start: TimeInterval, _ end: TimeInterval) -> Bool {
        CalendarService.isInWindow(start: now.addingTimeInterval(start), end: now.addingTimeInterval(end), now: now, calendar: calendar)
    }
    #expect(!includes(-300, 600))
    #expect(includes(-299, 1))
    #expect(!includes(-240, 0))
    #expect(includes(0, 100))
    #expect(includes(3600, 3660))
    #expect(includes(3601, 3700))
    #expect(includes(12 * 3600 - 1, 13 * 3600))
    #expect(!includes(12 * 3600, 13 * 3600))
}

@Test func calendarExcludesAllDayCanceledAndCurrentUserDeclinedEvents() {
    #expect(!CalendarService.isEligible(isAllDay: true, status: .confirmed, attendees: []))
    #expect(!CalendarService.isEligible(isAllDay: false, status: .canceled, attendees: []))
    #expect(!CalendarService.isEligible(isAllDay: false, status: .confirmed, attendees: [(true, .declined)]))
    #expect(CalendarService.isEligible(isAllDay: false, status: .confirmed, attendees: [(false, .declined), (true, .accepted)]))
    #expect(CalendarService.isEligible(isAllDay: false, status: .tentative, attendees: []))
}

@Test func volumeCoalescesBurstsAtOneHundredMilliseconds() {
    var coalescer = VolumeCoalescer()
    let start = ContinuousClock.now
    let first = TransientEvent.volume(level: 0.25, muted: false)
    let middle = TransientEvent.volume(level: 0.5, muted: false)
    let last = TransientEvent.volume(level: 0.75, muted: true)
    let deadline = start + .milliseconds(100)
    #expect(coalescer.external(first, at: start) == .emit)
    #expect(coalescer.external(middle, at: start + .milliseconds(1)) == .readAt(deadline))
    #expect(coalescer.external(last, at: start + .milliseconds(99)) == .readAt(deadline))
    #expect(coalescer.external(last, at: deadline) == .emit)
    #expect(coalescer.external(last, at: deadline + .seconds(1)) == .ignore)
}

@Test func volumeListenerSuppressesBaselineAndKeyEchoes() {
    let initial = TransientEvent.volume(level: 0.25, muted: false)
    let muted = TransientEvent.volume(level: 0.25, muted: true)
    let start = ContinuousClock.now
    var coalescer = VolumeCoalescer(baseline: initial)
    #expect(coalescer.external(initial, at: start) == .ignore)
    coalescer.emitted(muted, at: start)
    #expect(coalescer.external(muted, at: start) == .ignore)
    #expect(coalescer.external(initial, at: start + .milliseconds(50)) == .readAt(start + .milliseconds(100)))
    #expect(coalescer.external(muted, at: start + .milliseconds(100)) == .ignore)
}

@Test func powerOnlyEmitsForSourceTransitionsAndBatteryCrossings() {
    let ac = PowerReading(onAC: true, percent: 22)
    let battery = PowerReading(onAC: false, percent: 22)
    #expect(ac.changes(from: nil).isEmpty)
    #expect(battery.changes(from: ac) == [.charging(isCharging: false, percent: 22)])
    let low = PowerReading(onAC: false, percent: 20)
    #expect(low.changes(from: battery) == [.lowBattery(percent: 20)])
    #expect(PowerReading(onAC: false, percent: 19).changes(from: low).isEmpty)
    #expect(PowerReading(onAC: false, percent: 9).changes(from: low) == [.lowBattery(percent: 9)])
    let critical = PowerReading(onAC: false, percent: 5)
    #expect(critical.changes(from: PowerReading(onAC: false, percent: 6)) == [.lowBattery(percent: 5)])
    #expect(PowerReading(onAC: false, percent: 4).changes(from: critical).isEmpty)
    #expect(PowerReading(onAC: false, percent: 3).changes(from: low) == [.lowBattery(percent: 3)])
    #expect(PowerReading(onAC: true, percent: 5).changes(from: PowerReading(onAC: true, percent: 6)).isEmpty)
    #expect(ac.changes(from: low) == [.charging(isCharging: true, percent: 22)])
    #expect(PowerReading(onAC: true, percent: 10).changes(from: ac).isEmpty)
}

@Test func bluetoothSymbolsRecognizeAudioModels() {
    for (name, symbol) in [("Ana’s AirPods Pro", "airpods.pro"), ("AirPods Max", "airpodsmax"),
                           ("AirPods", "airpods"), ("Powerbeats Pro", "beats.headphones"), ("Bose QC", "headphones")] {
        #expect(BluetoothWatcher.symbol(for: name) == symbol)
    }
}

@Test func bluetoothBatteryUsesLowerReportedBudAndExcludesUnknownValues() {
    #expect(BluetoothWatcher.representativeBattery(left: 80, right: 55, single: nil, combined: 70) == 55)
    #expect(BluetoothWatcher.representativeBattery(left: 0, right: 65, single: nil, combined: nil) == 65)
    #expect(BluetoothWatcher.representativeBattery(left: 255, right: nil, single: 40, combined: 90) == 40)
    #expect(BluetoothWatcher.representativeBattery(left: nil, right: nil, single: 0, combined: 0) == nil)
    #expect(BluetoothWatcher.sameDevice(name: "AirPods", address: "01-23-45-67-89-AB", otherName: "Other", otherAddress: "01:23:45:67:89:ab"))
    #expect(!BluetoothWatcher.sameDevice(name: "AirPods", address: "01-23-45-67-89-AB", otherName: "AirPods", otherAddress: "01:23:45:67:89:ac"))
}

@Test func powerAnnouncesFullAndHoldingOnlyOnTransitions() {
    let charging = PowerReading(onAC: true, percent: 80, isCharging: true)
    let holding = PowerReading(onAC: true, percent: 80, isCharging: false)
    let full = PowerReading(onAC: true, percent: 100, isCharging: false)
    let reportedFull = PowerReading(onAC: true, percent: 97, isCharging: false, isCharged: true)
    let battery = PowerReading(onAC: false, percent: 80, isCharging: false)
    #expect(holding.changes(from: nil).isEmpty)
    #expect(full.changes(from: nil).isEmpty)
    #expect(holding.changes(from: charging) == [.notCharging(percent: 80)])
    #expect(PowerReading(onAC: true, percent: 79, isCharging: false).changes(from: holding).isEmpty)
    #expect(charging.changes(from: holding).isEmpty)
    #expect(full.changes(from: charging) == [.fullyCharged(percent: 100)])
    #expect(reportedFull.changes(from: charging) == [.fullyCharged(percent: 97)])
    #expect(full.changes(from: reportedFull).isEmpty)
    #expect(battery.changes(from: holding) == [.charging(isCharging: false, percent: 80)])
    #expect(holding.changes(from: battery) == [.charging(isCharging: true, percent: 80), .notCharging(percent: 80)])
    #expect(PowerReading(onAC: true, percent: 80).changes(from: charging).isEmpty)
}

// Regression (user report): in Pinyin, switching apps re-announces the same input source — no pop-up.
@Test func inputSourceSameIDIsNotAnnounced() {
    #expect(!InputSourceWatcher.shouldAnnounce(newID: "com.apple.inputmethod.SCIM.ITABC",
                                               previousID: "com.apple.inputmethod.SCIM.ITABC", sinceAppActivation: 5))
}

@Test func inputSourceChangeRightAfterAppSwitchIsAutomatic() {
    #expect(!InputSourceWatcher.shouldAnnounce(newID: "com.apple.keylayout.US",
                                               previousID: "com.apple.inputmethod.SCIM.ITABC", sinceAppActivation: 0.06))
}

@Test func inputSourceUserSwitchIsAnnounced() {
    #expect(InputSourceWatcher.shouldAnnounce(newID: "com.apple.keylayout.US",
                                              previousID: "com.apple.inputmethod.SCIM.ITABC", sinceAppActivation: 8))
    #expect(!InputSourceWatcher.shouldAnnounce(newID: "com.apple.keylayout.US", previousID: nil, sinceAppActivation: 8))
}

@Test func powerPreservesConfirmedChargerStateAcrossUnavailableReadings() {
    var transitions = PowerTransitions()
    let charging = PowerReading(onAC: true, percent: 80, isCharging: true)
    let holding = PowerReading(onAC: true, percent: 80, isCharging: false)
    let unknown = PowerReading(onAC: true, percent: 79)
    #expect(transitions.update(charging).isEmpty)
    #expect(transitions.update(holding) == [.notCharging(percent: 80)])
    #expect(transitions.update(unknown).isEmpty)
    #expect(transitions.update(unknown).isEmpty)
    #expect(transitions.update(holding).isEmpty)
    #expect(transitions.update(charging).isEmpty)
    #expect(transitions.update(unknown).isEmpty)
    #expect(transitions.update(holding) == [.notCharging(percent: 80)])
    let reportedFull = PowerReading(onAC: true, percent: 97, isCharging: false, isCharged: true)
    #expect(transitions.update(reportedFull) == [.fullyCharged(percent: 97)])
    #expect(transitions.update(PowerReading(onAC: true, percent: 97)).isEmpty)
    #expect(transitions.update(reportedFull).isEmpty)
    #expect(transitions.update(PowerReading(onAC: false, percent: 97)) == [.charging(isCharging: false, percent: 97)])
    // Plugging in while macOS briefly says "not charging" must show Charging, not Not Charging (user report).
    #expect(transitions.update(holding) == [.charging(isCharging: true, percent: 80)])
}


// Regression (user report): MagSafe/USB-C plug-in showed "Not Charging" because macOS reports
// isCharging=false for a moment while the charger negotiates.
@Test func plugInShowsChargingAndHoldIsOnlyBelievedAfterGrace() {
    var t = PowerTransitions()
    let start = Date(timeIntervalSinceReferenceDate: 1_000)
    _ = t.update(PowerReading(onAC: false, percent: 59), now: start)
    #expect(t.update(PowerReading(onAC: true, percent: 59, isCharging: false), now: start + 1)
            == [.charging(isCharging: true, percent: 59)])
    #expect(t.update(PowerReading(onAC: true, percent: 59, isCharging: true), now: start + 3).isEmpty)   // charging starts
    // A genuine Optimized Charging hold later in the session is still announced.
    #expect(t.update(PowerReading(onAC: true, percent: 80, isCharging: false), now: start + 600) == [.notCharging(percent: 80)])
}

@Test func holdThatPersistsPastGraceIsAnnouncedOnce() {
    var t = PowerTransitions()
    let start = Date(timeIntervalSinceReferenceDate: 2_000)
    _ = t.update(PowerReading(onAC: false, percent: 80), now: start)
    _ = t.update(PowerReading(onAC: true, percent: 80, isCharging: false), now: start + 1)
    #expect(t.update(PowerReading(onAC: true, percent: 80, isCharging: false), now: start + 10).isEmpty)
    #expect(t.update(PowerReading(onAC: true, percent: 80, isCharging: false), now: start + 40) == [.notCharging(percent: 80)])
    #expect(t.update(PowerReading(onAC: true, percent: 80, isCharging: false), now: start + 50).isEmpty)
}

@Test func chargedFlagGapBelowOneHundredDoesNotAnnounceAFalseHold() {
    var transitions = PowerTransitions()
    let full = PowerReading(onAC: true, percent: 97, isCharging: false, isCharged: true)
    _ = transitions.update(full)
    #expect(transitions.update(PowerReading(onAC: true, percent: 97, isCharging: false)).isEmpty)
    #expect(transitions.update(full).isEmpty)
    let hold = PowerReading(onAC: true, percent: 97, isCharging: false, isCharged: false)
    #expect(transitions.update(hold) == [.notCharging(percent: 97)])
}

@Test @MainActor func sampleMeetingInvitesRouteToClientOrBrowser() throws {
    let links: [(String, String?)] = [
        ("https://school.zoom.us/j/123?pwd=sample", "zoommtg://zoom.us/join?confno=123&pwd=sample"),
        ("https://meet.google.com/abc-defg-hij", nil),
        ("https://teams.microsoft.com/l/meetup-join/sample/0?context=%7B%7D",
         "msteams://teams.microsoft.com/l/meetup-join/sample/0?context=%7B%7D"),
        ("https://teams.cloud.microsoft/meet/123?p=sample", nil),
        ("https://school.webex.com/meet/sample", nil),
        ("https://app.slack.com/huddle/T000/C000", nil),
    ]
    for (invite, desktop) in links {
        let web = try #require(URL(string: invite))
        let selected = try #require(CalendarService.joinURL(
            url: URL(string: "zoommtg://zoom.us/join"), location: "zoommtg://evil.example/join?confno=123",
            notes: "Join (\(invite))"))
        #expect(selected == web)
        #expect(SafeURLOpener.meetingActions(for: selected) { CalendarService.nativeJoinURL(for: $0, installed: { _ in false }) }
                == [.browser(web)])
        let native = desktop.flatMap(URL.init(string:)).map { [SafeURLOpener.Action.nativeMeeting($0)] } ?? []
        #expect(SafeURLOpener.meetingActions(for: selected) { CalendarService.nativeJoinURL(for: $0, installed: { _ in true }) }
                == native + [.browser(web)])
    }
}

@Test @MainActor func calendarRefreshKeepsMeetingWindowsCurrentWithoutReloadingEveryTick() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    let start = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 22, minute: 59, second: 30)))
    let day = try #require(calendar.dateInterval(of: .day, for: start))
    let nextDay = try #require(calendar.dateInterval(of: .day, for: day.end))
    let finishing = CalendarEventInfo(id: "current", title: "Sample current meeting",
                                      start: start.addingTimeInterval(-60), end: start.addingTimeInterval(15),
                                      calendarColor: RGB(r: 0, g: 0, b: 0))
    let tomorrow = CalendarEventInfo(id: "tomorrow", title: "Sample next-day meeting",
                                     start: day.end.addingTimeInterval(15), end: day.end.addingTimeInterval(1800),
                                     calendarColor: RGB(r: 0, g: 0, b: 0),
                                     joinURL: URL(string: "https://meet.google.com/abc-defg-hij"))
    var cache = CalendarService.EventCache()
    var loadCount = 0
    func events(at now: Date, on date: DateInterval = day, invalidate: Bool = false) -> [CalendarEventInfo] {
        cache.events(now: now, day: date, leadTime: 3_600, invalidate: invalidate) { from, through in
            loadCount += 1
            return [finishing, tomorrow].filter { $0.end > from && $0.start < through }
        }
    }

    #expect(events(at: start) == [finishing])
    for seconds in stride(from: 5, through: 55, by: 5) {
        let now = start.addingTimeInterval(Double(seconds))
        let expected = seconds < 15 ? [finishing] : seconds < 45 ? [] : [tomorrow]
        #expect(events(at: now) == expected)
    }
    #expect(loadCount == 1)
    #expect(events(at: start.addingTimeInterval(55), invalidate: true) == [tomorrow])
    #expect(loadCount == 2)
    #expect(events(at: start.addingTimeInterval(115)) == [tomorrow])
    #expect(loadCount == 3)
    #expect(events(at: day.end, on: nextDay) == [tomorrow])
    #expect(loadCount == 4)
    #expect(events(at: start) == [finishing])
    #expect(loadCount == 5)
}
