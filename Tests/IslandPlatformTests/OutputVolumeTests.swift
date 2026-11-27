import IslandCore
import Testing
@testable import IslandPlatform

@Test func volumeStepsUnmuteInBothDirections() {
    for step: Float in [0.0625, -0.0625] {
        var writes: [String] = []
        let result = OutputDevice.adjustedVolume(level: 0.5, muted: true, step: step, setVolume: { level in
            writes.append("volume")
            #expect(level == 0.5 + step)
            return true
        }, unmute: {
            writes.append("unmute")
            return true
        })
        #expect(result == .volume(level: Double(0.5 + step), muted: false))
        #expect(writes == ["unmute", "volume"])
    }
}

@Test func volumeStepsWithoutIndependentMuteAndClamp() {
    for muted in [false, nil] as [Bool?] {
        let result = OutputDevice.adjustedVolume(level: 0.99, muted: muted, step: 0.0625, setVolume: { level in
            #expect(level == 1)
            return true
        }, unmute: {
            Issue.record("Unexpected mute write")
            return false
        })
        #expect(result == .volume(level: 1, muted: false))
    }
}

@Test func volumeWriteFailuresReturnNativeFallback() {
    #expect(OutputDevice.adjustedVolume(level: 0.5, muted: true, step: 0.0625, setVolume: { _ in
        Issue.record("Volume write after failed unmute")
        return true
    }, unmute: { false }) == nil)

    var unmuted = false
    #expect(OutputDevice.adjustedVolume(level: 0.5, muted: true, step: -0.0625, setVolume: { _ in false }, unmute: {
        unmuted = true
        return true
    }) == nil)
    #expect(unmuted)
    #expect(OutputDevice.adjustedVolume(level: 0.5, muted: false, step: 0.0625,
                                       setVolume: { _ in false }, unmute: { true }) == nil)
}
