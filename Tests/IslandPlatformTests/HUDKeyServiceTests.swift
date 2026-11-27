import IslandCore
import Testing
@testable import IslandPlatform

@Test func hudStreamsSeparateInterceptedKeysFromExternalVolumeChanges() async {
    let streams = HUDKeyEventStreams()
    let external = TransientEvent.volume(level: 0.25, muted: false)
    let intercepted = TransientEvent.volume(level: 0.5, muted: false)
    let brightness = TransientEvent.brightness(level: 0.75)
    streams.emit(external, interceptedKey: false)
    streams.emit(intercepted, interceptedKey: true)
    streams.emit(brightness, interceptedKey: true)
    streams.finish()

    var allEvents: [TransientEvent] = []
    for await value in streams.all.stream { allEvents.append(value) }
    var interceptedEvents: [TransientEvent] = []
    for await value in streams.intercepted.stream { interceptedEvents.append(value) }
    #expect(allEvents == [external, intercepted, brightness])
    #expect(interceptedEvents == [intercepted, brightness])
}

@MainActor @Test func hudIsInactiveBeforeStartAndAfterStop() {
    let service = HUDKeyService()
    #expect(!service.isActive)
    service.stop()
    #expect(!service.isActive)
}
