import Foundation
import Testing
@testable import IslandCore

@Suite("Simple layout settings")
struct SimpleLayoutSettingsTests {
    @Test func defaultsToStandardWithCalendarAndAgents() {
        let s = AppSettings()
        #expect(s.simpleLayout == false)
        #expect(s.simpleTopWidget == .calendar)
        #expect(s.simpleBottomWidget == .agents)
    }

    @Test func roundTrips() throws {
        var s = AppSettings()
        s.simpleLayout = true
        s.simpleTopWidget = .battery
        s.simpleBottomWidget = .timer
        let back = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(s))
        #expect(back.simpleLayout && back.simpleTopWidget == .battery && back.simpleBottomWidget == .timer)
    }

    @Test func unknownWidgetFromANewerVersionKeepsTheRest() throws {
        let json = #"{"simpleLayout": true, "simpleTopWidget": "weather", "simpleBottomWidget": "system", "hoverDelay": 0.5}"#
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(s.simpleLayout)
        #expect(s.simpleTopWidget == .calendar)   // unknown → default
        #expect(s.simpleBottomWidget == .system)
        #expect(s.hoverDelay == 0.5)
    }

    @Test func olderFilesWithoutTheKeysStayStandard() throws {
        let s = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"hoverDelay": 0.4}"#.utf8))
        #expect(s.simpleLayout == false)
    }
}

@Test func hiddenStandardTabsPersistAndResetWithoutTouchingOtherSettings() throws {
    var settings = try AppSettings.decode(Data(#"{"simpleLayout":true,"simpleTopWidget":"timer"}"#.utf8))
    #expect(settings.hiddenStandardTabs.isEmpty)
    settings.hiddenStandardTabs = ["clipboard", "now", "futureTab"]
    settings.downloadsFolder = "/tmp/Sample Downloads"
    let restored = try AppSettings.decode(JSONEncoder().encode(settings))
    #expect(restored.hiddenStandardTabs == settings.hiddenStandardTabs)
    var island = IslandStateMachine(geometry: try milestoneGeometry(), config: restored.interaction)
    #expect(island.standardTabs == [.now, .shelf, .menuBar])
    _ = island.send(.togglePinned)
    _ = island.send(.selectTab(.shelf))
    settings.hiddenStandardTabs.insert("shelf")
    _ = island.send(.preferencesChanged(settings.interaction, disabledPopups: []))
    #expect(island.presentation == .expanded(.pinned, .now))
    #expect(island.standardTabs == [.now, .menuBar])

    let floating = NotchGeometry(floatingOn: CGRect(x: 0, y: 0, width: 1200, height: 800), menuBarInset: 24)
    #expect(IslandStateMachine(geometry: floating, config: settings.interaction).standardTabs == [.now, .menuBar])   // 0.8.1
    settings.resetLayout()
    #expect(!settings.simpleLayout && settings.simpleTopWidget == .calendar && settings.simpleBottomWidget == .agents)
    #expect(settings.hiddenStandardTabs.isEmpty)
    #expect(settings.downloadsFolder == "/tmp/Sample Downloads")

    _ = island.send(.preferencesChanged(settings.interaction, disabledPopups: []))
    _ = island.send(.selectTab(.shelf))
    settings.simpleLayout = true
    _ = island.send(.preferencesChanged(settings.interaction, disabledPopups: []))
    #expect(island.presentation == .expanded(.pinned, .now))
}
