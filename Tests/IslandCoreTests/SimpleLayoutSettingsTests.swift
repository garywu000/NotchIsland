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
