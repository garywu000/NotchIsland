import Foundation
import Testing
@testable import IslandCore

@Suite("0.10.0 personalization")
struct PersonalizationTests {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    private let monday941 = Date(timeIntervalSince1970: 1_797_241_260)   // Mon 14 Dec 2026, 09:41 UTC
    private let us = Locale(identifier: "en_US")

    // MARK: Idle wings

    @Test func idleWingsAreOffByDefaultAndNeedSomethingToShow() {
        let wings = AppSettings().idleWings
        #expect(!wings.hasItems)
        #expect(IdleWingContent.resolve(wings, batteryPercent: 80) == nil)
    }

    @Test func batteryShowsNothingOnAMacWithoutOne() {
        let wings = IdleWings(leading: .battery, trailing: .none)
        #expect(IdleWingContent.resolve(wings, batteryPercent: nil) == nil)
        #expect(IdleWingContent.resolve(IdleWings(leading: .battery, trailing: .time), batteryPercent: nil) == .items(leading: .none, trailing: .time))
        #expect(IdleWingContent.resolve(wings, batteryPercent: 84)
                == .items(leading: .battery, trailing: .none))
    }

    @Test func wingTextIsShort() {
        #expect(IdleWingContent.text(.time, now: monday941, batteryPercent: nil, calendar: calendar, locale: us) == "9:41")
        #expect(IdleWingContent.text(.date, now: monday941, batteryPercent: nil, calendar: calendar, locale: us) == "Mon 14")
        #expect(IdleWingContent.text(.battery, now: monday941, batteryPercent: 84, calendar: calendar, locale: us) == "84%")
        #expect(IdleWingContent.text(.none, now: monday941, batteryPercent: 84, calendar: calendar, locale: us) == "")
        #expect(IdleWingContent.text(.date, now: monday941, batteryPercent: nil, narrow: true, calendar: calendar, locale: us) == "14")
        #expect(IdleWingContent.text(.battery, now: monday941, batteryPercent: 84, narrow: true, calendar: calendar, locale: us) == "84")
        #expect(IdleWingContent.batterySymbol(8) == "battery.0percent" && IdleWingContent.batterySymbol(84) == "battery.75percent"
                && IdleWingContent.batterySymbol(100) == "battery.100percent")
        let twentyFour = Locale(identifier: "en_GB")
        let evening = monday941.addingTimeInterval(9 * 3600)   // 18:41
        #expect(IdleWingContent.text(.time, now: evening, batteryPercent: nil, calendar: calendar, locale: twentyFour) == "18:41")
    }

    @Test func twelveHourTimeHasNoLeadingZeroOnAnyMacOS() {
        #expect(IdleWingContent.clockText("09:41", locale: us) == "9:41")
        #expect(IdleWingContent.clockText("9:41", locale: us) == "9:41")
        #expect(IdleWingContent.clockText("10:05", locale: us) == "10:05")
        #expect(IdleWingContent.clockText("0:41", locale: us) == "0:41")
        #expect(IdleWingContent.clockText("09:41", locale: Locale(identifier: "en_GB")) == "09:41")
    }

    // MARK: Motion

    @Test func naturalIsTheOriginalTuning() {
        #expect(AppSettings().motionFeel == .natural)
        let t = MotionFeel.natural.tune(response: 0.33, damping: 0.76)
        #expect(t.response == 0.33 && t.damping == 0.76)
    }

    @Test func snappyIsQuickerAndCalmer() {
        let t = MotionFeel.snappy.tune(response: 0.33, damping: 0.76)
        #expect(t.response < 0.33 && t.damping > 0.76)
        #expect(MotionFeel.snappy.tune(response: 0.3, damping: 0.96).damping == 1)
    }

    @Test func playfulOnlyAddsBounceWhereThereWasSome() {
        let bouncy = MotionFeel.playful.tune(response: 0.33, damping: 0.76)
        #expect(bouncy.response > 0.33 && bouncy.damping < 0.76 && bouncy.damping >= 0.55)
        // Tucking into the bare notch must not rebound behind the bezel.
        let settled = MotionFeel.playful.tune(response: 0.28, damping: 0.88)
        #expect(settled.damping == 0.88)
        #expect(MotionFeel.playful.tune(response: 0.3, damping: 0.6).damping == 0.55)
    }

    // MARK: Shortcuts tiles

    @Test func shortcutTilesAreUniqueAndCapped() {
        var s = AppSettings()
        s.addShortcutTile("  Morning  ")
        s.addShortcutTile("Morning")
        s.addShortcutTile("")
        #expect(s.shortcutTiles.map(\.name) == ["Morning"])
        for i in 0..<10 { s.addShortcutTile("S\(i)") }
        #expect(s.shortcutTiles.count == ShortcutTile.limit)
    }

    // MARK: Profiles

    @Test func profilesSwitchTheLookAndRememberTheirOwnEdits() throws {
        var s = AppSettings()
        s.accent = .blue
        s.idleWings.leading = .time
        let work = s.addProfile(named: "Work")!
        #expect(s.activeProfileID == nil && s.activeProfileName == "Default")

        s.switchProfile(to: work.id)
        #expect(s.activeProfileName == "Work" && s.accent == .blue)
        // Editing while Work is on changes Work, not Default.
        s.accent = .orange
        s.simpleLayout = true
        s.motionFeel = .playful

        s.switchProfile(to: nil)
        #expect(s.accent == .blue && !s.simpleLayout && s.motionFeel == .natural && s.idleWings.leading == .time)

        s.switchProfile(to: work.id)
        #expect(s.accent == .orange && s.simpleLayout && s.motionFeel == .playful)
    }

    @Test func profilesDoNotTouchOtherSettings() throws {
        var s = AppSettings()
        let work = s.addProfile(named: "Work")!
        s.switchProfile(to: work.id)
        s.clipboardLimit = 50
        s.switchProfile(to: nil)
        #expect(s.clipboardLimit == 50)
    }

    @Test func profileNamesAreUniqueAndDefaultIsReserved() throws {
        var s = AppSettings()
        #expect(s.addProfile(named: "default") == nil)
        #expect(s.addProfile(named: "  ") == nil)
        let work = s.addProfile(named: "Work")!
        #expect(s.addProfile(named: "work") == nil)
        let home = s.addProfile(named: "Home")!
        s.renameProfile(home.id, to: "WORK")
        #expect(s.profiles.first { $0.id == home.id }?.name == "Home")
        s.renameProfile(home.id, to: "Evening")
        #expect(s.profile(named: "evening").id == home.id)
        #expect(s.profile(named: "Default") == (true, nil))
        #expect(s.profile(named: "Gym").found == false)
        _ = work
    }

    @Test func deletingTheActiveProfileGoesBackToDefault() throws {
        var s = AppSettings()
        s.accent = .green
        let work = s.addProfile(named: "Work")!
        s.switchProfile(to: work.id)
        s.accent = .pink
        s.deleteProfile(work.id)
        #expect(s.activeProfileID == nil && s.profiles.isEmpty && s.accent == .green)
    }

    @Test func switchingToAnUnknownProfileDoesNothing() {
        var s = AppSettings()
        s.accent = .teal
        s.switchProfile(to: UUID())
        #expect(s.activeProfileID == nil && s.accent == .teal)
    }

    @Test func liveWaveformIsOnUnlessTurnedOffAndTheChoiceIsKept() throws {
        #expect(AppSettings().liveWaveform)
        #expect(try AppSettings.decode(Data(#"{"version":1}"#.utf8)).liveWaveform)
        #expect(try !AppSettings.decode(Data(#"{"version":1,"liveWaveform":false}"#.utf8)).liveWaveform)
        var s = AppSettings()
        s.liveWaveform = false
        #expect(try !AppSettings.decode(JSONEncoder().encode(s)).liveWaveform)
    }

    @Test func newSettingsRoundTripAndOldFilesLoad() throws {
        var s = AppSettings()
        s.idleWings = IdleWings(leading: .battery, trailing: .time)
        s.motionFeel = .snappy
        s.haptics = false
        s.addShortcutTile("Lights Off")
        let work = s.addProfile(named: "Work")!
        s.switchProfile(to: work.id)
        let back = try AppSettings.decode(JSONEncoder().encode(s))
        #expect(back.idleWings == s.idleWings && back.motionFeel == .snappy && !back.haptics)
        #expect(back.shortcutTiles.map(\.name) == ["Lights Off"])
        #expect(back.profiles == s.profiles && back.activeProfileID == work.id && back.defaultLook == s.defaultLook)

        let old = try AppSettings.decode(Data(#"{"version":1,"accent":"blue"}"#.utf8))
        #expect(old.idleWings == IdleWings() && old.motionFeel == .natural && old.haptics && old.profiles.isEmpty)

        let newer = try AppSettings.decode(Data(#"{"version":1,"motionFeel":"wobbly","idleWings":{"leading":"weather","trailing":"time"},"activeProfileID":"6B29FC40-CA47-1067-B31D-00DD010662DA"}"#.utf8))
        #expect(newer.motionFeel == .natural && newer.idleWings.leading == WingItem.none && newer.idleWings.trailing == .time)
        #expect(newer.activeProfileID == nil)   // no such profile
    }
}
