import Foundation
import Testing
@testable import IslandCore

@Suite("0.8.0 customization")
struct CustomizationTests {
    @Test func tabOrderKeepsNowFirstAndUnknownTabsAfter() {
        let tabs: [ExpandedTab] = [.now, .clipboard, .shelf, .menuBar]
        #expect(TabOrder.ordered(tabs, by: []) == tabs)
        #expect(TabOrder.ordered(tabs, by: ["menuBar", "now", "clipboard"]) == [.now, .menuBar, .clipboard, .shelf])
        #expect(TabOrder.ordered(tabs, by: ["futureTab", "shelf"]) == [.now, .shelf, .clipboard, .menuBar])
        #expect(TabOrder.ordered([.clipboard, .shelf], by: ["shelf"]) == [.shelf, .clipboard])
    }

    @Test func movingATab() {
        let tabs: [ExpandedTab] = [.now, .clipboard, .shelf, .menuBar]
        #expect(TabOrder.moving(.menuBar, to: 0, in: tabs, order: []) == ["menuBar", "clipboard", "shelf"])
        #expect(TabOrder.moving(.clipboard, to: 99, in: tabs, order: []) == ["shelf", "menuBar", "clipboard"])
        #expect(TabOrder.moving(.now, to: 2, in: tabs, order: []) == ["clipboard", "shelf", "menuBar"])
    }

    @Test func islandFollowsTheOrderForTabsAndSwipes() throws {
        var settings = AppSettings()
        settings.tabOrder = ["menuBar", "shelf", "clipboard"]
        var m = IslandStateMachine(geometry: try milestoneGeometry(), config: settings.interaction)
        #expect(m.standardTabs == [.now, .menuBar, .shelf, .clipboard])
        settings.hiddenStandardTabs = ["shelf"]
        _ = m.send(.preferencesChanged(settings.interaction, disabledPopups: []))
        #expect(m.standardTabs == [.now, .menuBar, .clipboard])

        _ = m.send(.togglePinned)
        #expect(m.send(.scroll(dx: -40, dy: 0, phase: .began)) == [.haptic(.alignment)])
        #expect(m.presentation == .expanded(.pinned, .menuBar))
        _ = m.send(.scroll(dx: 0, dy: 0, phase: .ended))
        #expect(m.send(.scroll(dx: -40, dy: 0, phase: .began)) == [.haptic(.alignment)])
        #expect(m.presentation == .expanded(.pinned, .clipboard))
    }

    @Test func placingASimpleWidgetSwapsInsteadOfDuplicating() {
        var s = AppSettings()   // calendar on top, agents below
        s.placeSimpleWidget(.agents, top: true)
        #expect(s.simpleTopWidget == .agents && s.simpleBottomWidget == .calendar)
        s.placeSimpleWidget(.timer, top: false)
        #expect(s.simpleTopWidget == .agents && s.simpleBottomWidget == .timer)
        s.placeSimpleWidget(.timer, top: false)
        #expect(s.simpleTopWidget == .agents && s.simpleBottomWidget == .timer)
    }

    @Test func settingsRoundTripAndOlderOrNewerFilesStillLoad() throws {
        var s = AppSettings()
        #expect(s.accent == .white && s.tabOrder.isEmpty)
        s.accent = .wallpaper
        s.tabOrder = ["shelf", "menuBar", "clipboard"]
        let back = try AppSettings.decode(JSONEncoder().encode(s))
        #expect(back.accent == .wallpaper && back.tabOrder == s.tabOrder)

        let newer = try AppSettings.decode(Data(#"{"version":1,"accent":"chartreuse","tabOrder":["menuBar"],"hoverDelay":0.5}"#.utf8))
        #expect(newer.accent == .white && newer.tabOrder == ["menuBar"] && newer.hoverDelay == 0.5)
        let older = try AppSettings.decode(Data(#"{"version":1}"#.utf8))
        #expect(older.accent == .white && older.tabOrder.isEmpty)
    }

    @Test func resetLayoutResetsTheOrderButKeepsTheAccent() {
        var s = AppSettings()
        s.tabOrder = ["menuBar"]
        s.accent = .pink
        s.resetLayout()
        #expect(s.tabOrder.isEmpty && s.accent == .pink)
    }

    @Test func accentResolves() {
        let red = RGB(r: 1, g: 0, b: 0)
        #expect(IslandAccent.white.resolved(AccentSources(wallpaper: red, music: red, system: red, custom: red)) == nil)
        #expect(IslandAccent.blue.resolved(AccentSources()) == IslandAccent.blue.rgb)
        #expect(IslandAccent.wallpaper.resolved(AccentSources()) == nil)
        #expect(IslandAccent.wallpaper.resolved(AccentSources(wallpaper: RGB(r: 0.5, g: 0.5, b: 0.5))) == nil)   // grey: white
        let deepBlue = IslandAccent.wallpaper.resolved(AccentSources(wallpaper: RGB(r: 0.05, g: 0.1, b: 0.35)))
        #expect(deepBlue != nil)
        if let deepBlue {
            let (h, s, b) = deepBlue.hsb
            #expect(abs(h - RGB(r: 0.05, g: 0.1, b: 0.35).hsb.h) < 0.01)
            #expect(s >= 0.5 && s <= 0.85 && b >= 0.85)
        }
        for accent in IslandAccent.fixed where accent != .white {
            #expect(accent.rgb != nil, "\(accent) needs a colour")
        }
        #expect(Set(IslandAccent.fixed + IslandAccent.dynamic) == Set(IslandAccent.allCases))
    }

    @Test func dynamicAccentsFollowTheirSource() {
        // Music: the artwork's hue, livened up; nothing playing means white.
        #expect(IslandAccent.music.resolved(AccentSources()) == nil)
        #expect(IslandAccent.music.resolved(AccentSources(music: RGB(r: 0.3, g: 0.1, b: 0.1)))?.hsb.b ?? 0 >= 0.85)
        // macOS accent and Custom: as chosen, only brightened when too dark to see on black.
        let blue = RGB(r: 0, g: 0.48, b: 1)
        #expect(IslandAccent.system.resolved(AccentSources(system: blue)) == blue)
        let navy = RGB(r: 0, g: 0, b: 0.2)
        let lifted = IslandAccent.custom.resolved(AccentSources(custom: navy))
        #expect(lifted.map { abs($0.hsb.b - 0.6) < 1e-9 } == true)
        #expect(IslandAccent.custom.resolved(AccentSources(custom: RGB(r: 0.9, g: 0.9, b: 0.9))) == RGB(r: 0.9, g: 0.9, b: 0.9))
    }

    @Test func customAccentRoundTrips() throws {
        var s = AppSettings()
        s.accent = .custom
        s.customAccent = RGB(r: 0.2, g: 0.8, b: 0.6)
        let back = try AppSettings.decode(JSONEncoder().encode(s))
        #expect(back.accent == .custom && back.customAccent == s.customAccent)
        let bad = try AppSettings.decode(Data(#"{"version":1,"customAccent":"red","accent":"blue"}"#.utf8))
        #expect(bad.accent == .blue && bad.customAccent == AppSettings().customAccent)
    }

    @Test func hsbRoundTrips() {
        for c in [RGB(r: 1, g: 0, b: 0), RGB(r: 0.2, g: 0.7, b: 0.4), RGB(r: 0.9, g: 0.1, b: 0.8), RGB(r: 0.3, g: 0.3, b: 0.9)] {
            let (h, s, b) = c.hsb
            let back = RGB(h: h, s: s, b: b)
            #expect(abs(back.r - c.r) < 1e-9 && abs(back.g - c.g) < 1e-9 && abs(back.b - c.b) < 1e-9)
        }
    }
}

@Suite("0.8.0 customization, Codex review r1")
struct CustomizationReviewTests {
    @Test func simpleOrderKeepsTheHiddenWidgetsArranged() throws {
        var s = AppSettings()   // calendar, agents shown
        s.setSimpleWidgetOrder([.calendar, .agents, .battery, .system, .timer])
        #expect(s.simpleWidgetOrder == [.calendar, .agents, .battery, .system, .timer])
        let back = try AppSettings.decode(JSONEncoder().encode(s))
        #expect(back.simpleWidgetOrder == [.calendar, .agents, .battery, .system, .timer])
        s.setSimpleWidgetOrder([.timer, .timer, .calendar])   // duplicates and missing ones are tidied
        #expect(s.simpleWidgetOrder.count == SimpleWidget.allCases.count)
        #expect(s.simpleTopWidget == .timer && s.simpleBottomWidget == .calendar)
        s.resetLayout()
        #expect(s.simpleWidgetRest.isEmpty)
    }

    @Test func aDuplicatePairFromAnOlderVersionIsSplit() throws {
        let s = try AppSettings.decode(Data(#"{"version":1,"simpleTopWidget":"calendar","simpleBottomWidget":"calendar"}"#.utf8))
        #expect(s.simpleTopWidget == .calendar && s.simpleBottomWidget != .calendar)
        #expect(Set(s.simpleWidgetOrder).count == SimpleWidget.allCases.count)
        var t = AppSettings()
        t.simpleTopWidget = .timer; t.simpleBottomWidget = .timer
        t.placeSimpleWidget(.timer, top: true)
        #expect(t.simpleTopWidget != t.simpleBottomWidget)
    }

    @Test func outOfRangeColoursAreRejected() throws {
        for bad in [#"{"r":-0.1,"g":0,"b":0}"#, #"{"r":2,"g":0,"b":0}"#, #"{"r":0,"g":0}"#] {
            let s = try AppSettings.decode(Data(#"{"version":1,"accent":"custom","customAccent":\#(bad)}"#.utf8))
            #expect(s.accent == .custom && s.customAccent == AppSettings().customAccent)
        }
        #expect(!RGB(r: .nan, g: 0, b: 0).isValid)
        #expect(RGB(h: .nan, s: 1, b: 1) == RGB(r: 1, g: 1, b: 1))   // never traps
    }

    @Test func repairingADuplicateKeepsTheSlotJustChosen() {
        var s = AppSettings()
        s.simpleTopWidget = .timer; s.simpleBottomWidget = .timer
        s.placeSimpleWidget(.timer, top: false)
        #expect(s.simpleBottomWidget == .timer && s.simpleTopWidget != .timer)
        s.simpleTopWidget = .battery; s.simpleBottomWidget = .battery
        s.placeSimpleWidget(.battery, top: true)
        #expect(s.simpleTopWidget == .battery && s.simpleBottomWidget != .battery)
    }

    @Test func hueStaysBelowOne() {
        let h = RGB(r: 1, g: 0, b: 1e-18).hsb.h
        #expect(h >= 0 && h < 1)
    }

    @Test func everyNowIsKept() {
        #expect(TabOrder.ordered([.now, .shelf, .now], by: ["shelf"]) == [.now, .now, .shelf])
    }
}

@Test func quietInstallWaitsForTimersAndFileActions() {
    let rule = QuietInstallRule()
    let away = QuietInstallRule.Moment(idleSeconds: 600, islandOpen: false, mediaPlaying: false, captureActive: false, dragging: false)
    #expect(rule.allows(away))
    var busy = away; busy.busy = true
    #expect(!rule.allows(busy))   // Codex 0.9.0 sweep #2: a relaunch would lose the timer
}
