import Foundation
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

@Test func calendarLinksRequireHTTPSAndProviderInHost() {
    #expect(CalendarService.joinURL(url: URL(string: "http://zoom.us/j/1"),
                                    location: "https://example.org/path/meet.google.com",
                                    notes: "http://teams.live.com/meet or mailto:someone@webex.com") == nil)
    #expect(CalendarService.joinURL(url: nil, location: nil, notes: nil) == nil)
    for host in ["teams.live.com", "eu.webex.com"] {
        let link = "https://\(host)/meeting"
        #expect(CalendarService.joinURL(url: nil, location: "Office", notes: link)?.absoluteString == link)
    }
}

@Test func calendarWindowChecksStartAndEndBoundaries() {
    let now = Date(timeIntervalSinceReferenceDate: 0)
    func includes(_ start: TimeInterval, _ end: TimeInterval) -> Bool {
        CalendarService.isInWindow(start: now.addingTimeInterval(start), end: now.addingTimeInterval(end), now: now)
    }
    #expect(!includes(-300, 600))
    #expect(includes(-299, 1))
    #expect(!includes(-240, 0))
    #expect(includes(0, 100))
    #expect(includes(3600, 3660))
    #expect(!includes(3601, 3700))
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
    #expect(ac.changes(from: low) == [.charging(isCharging: true, percent: 22)])
    #expect(PowerReading(onAC: true, percent: 10).changes(from: ac).isEmpty)
}

@Test func bluetoothSymbolsRecognizeAudioModels() {
    for (name, symbol) in [("Ana’s AirPods Pro", "airpods.pro"), ("AirPods Max", "airpodsmax"),
                           ("AirPods", "airpods"), ("Powerbeats Pro", "beats.headphones"), ("Bose QC", "headphones")] {
        #expect(BluetoothWatcher.symbol(for: name) == symbol)
    }
}
