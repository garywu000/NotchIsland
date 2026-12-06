import AudioTapIO
import Foundation
import Testing

@Suite("Live waveform band split")
struct LiveWaveformBandTests {
    private func bands(tone hz: Double, rate: Double = 48000, seconds: Double = 0.25) -> [Float] {
        let n = Int(rate * seconds)
        // Interleaved stereo, same tone both sides.
        var samples = [Float](repeating: 0, count: n * 2)
        for i in 0..<n { let v = Float(0.5 * sin(2 * .pi * hz * Double(i) / rate)); samples[2 * i] = v; samples[2 * i + 1] = v }
        var state = [Float](repeating: 0, count: 5)
        var rms = [Float](repeating: 0, count: 6)
        audio_level_analyze(samples, UInt32(n), 2, rate, &state, &rms)
        return rms
    }

    @Test func bassToneLandsInTheBassBand() {
        let r = bands(tone: 50)
        #expect(r.firstIndex(of: r.max()!) == 0)
    }

    @Test func midToneLandsInTheMiddle() {
        let r = bands(tone: 1100)
        #expect(r.firstIndex(of: r.max()!) == 3)
    }

    @Test func airToneLandsInTheTopBand() {
        let r = bands(tone: 12000)
        #expect(r.firstIndex(of: r.max()!) == 5)
    }

    @Test func silenceIsZero() {
        var state = [Float](repeating: 0, count: 5)
        var rms = [Float](repeating: 1, count: 6)
        let zeros = [Float](repeating: 0, count: 960)
        audio_level_analyze(zeros, 480, 2, 48000, &state, &rms)
        #expect(rms.allSatisfy { $0 == 0 })
    }
}
