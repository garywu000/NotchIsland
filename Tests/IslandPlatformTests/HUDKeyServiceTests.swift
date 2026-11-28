import ApplicationServices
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

@MainActor
private final class FakeTrust: TrustProvider {
    var trusted = false
    func isTrusted() -> Bool { trusted }
}

@MainActor
private final class FakeTap: EventTap {
    var isValid = true
    var isEnabled = false
    func enable() { isEnabled = true }
    func invalidate() { isValid = false; isEnabled = false }
}

@MainActor
private final class FakeTapFactory: EventTapFactory {
    var taps: [FakeTap] = []
    var fail = false

    func create(callback: CGEventTapCallBack, context: UnsafeMutableRawPointer) -> (any EventTap)? {
        guard !fail else { return nil }
        let tap = FakeTap()
        taps.append(tap)
        return tap
    }
}

@MainActor @Test func hudReconcilesRevocationAndRegrant() {
    let trust = FakeTrust()
    let factory = FakeTapFactory()
    let service = HUDKeyService(trustProvider: trust, tapFactory: factory)
    defer { service.stop() }
    #expect(!service.start())
    #expect(factory.taps.isEmpty)

    trust.trusted = true
    service.refreshTapStatus()
    #expect(service.isActive)
    #expect(factory.taps.count == 1)

    trust.trusted = false
    #expect(!service.isActive)
    service.refreshTapStatus()
    #expect(factory.taps.first?.isValid == false)

    trust.trusted = true
    service.refreshTapStatus()
    #expect(service.isActive)
    #expect(factory.taps.count == 2)
    service.stop()
    #expect(!service.isActive)
    service.refreshTapStatus()
    #expect(factory.taps.count == 2)
}

@MainActor @Test func hudRetriesFailedAndDisabledTaps() {
    let trust = FakeTrust()
    trust.trusted = true
    let factory = FakeTapFactory()
    factory.fail = true
    let service = HUDKeyService(trustProvider: trust, tapFactory: factory)
    defer { service.stop() }
    #expect(!service.start())
    factory.fail = false
    service.refreshTapStatus()
    #expect(service.isActive)
    factory.taps.first?.isEnabled = false
    #expect(!service.isActive)
    service.refreshTapStatus()
    #expect(service.isActive)
    #expect(factory.taps.count == 1)
    factory.taps.first?.invalidate()
    #expect(!service.isActive)
    service.refreshTapStatus()
    #expect(service.isActive)
    #expect(factory.taps.count == 2)
}
