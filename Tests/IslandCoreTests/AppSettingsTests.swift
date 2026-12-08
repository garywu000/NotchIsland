import Foundation
import Testing
@testable import IslandCore

@Test func settingsRoundTripAndHoverDelayClamping() throws {
    var value = AppSettings()
    value.setPopup(.brightness, enabled: false)
    value.hoverDelay = 0.6
    value.nowPlayingEnabled = false
    #expect(try AppSettings.decode(JSONEncoder().encode(value)) == value)
    #expect(!value.shows(.brightness))
    #expect(value.shows(.volume))
    #expect(value.interaction.hoverOpenDwell == 0.6)
    value.hoverDelay = 0
    #expect(value.interaction.hoverOpenDwell == 0.15)
    value.version = 2
    #expect(throws: (any Error).self) { try AppSettings.decode(JSONEncoder().encode(value)) }
}

@Test func downloadsFolderIsOptInForNewAndExistingSettings() throws {
    var settings = AppSettings()
    #expect(settings.downloadsFolder == nil)
    let previous = try AppSettings.decode(Data(#"{"version":1,"onboardingCompleted":true}"#.utf8))
    #expect(previous.downloadsFolder == nil)
    #expect(previous.onboardingCompleted)

    settings.downloadsFolder = "/tmp/Notch Island Downloads"
    #expect(try AppSettings.decode(JSONEncoder().encode(settings)).downloadsFolder == settings.downloadsFolder)
}
