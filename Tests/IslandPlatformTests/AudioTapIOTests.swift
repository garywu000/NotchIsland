import AudioTapIO
import CoreAudio
import Testing

struct AudioTapIOTests {
    private func render(_ context: OpaquePointer, input: [Float], channels: UInt32, outputChannels: UInt32) -> [Float] {
        var samples = input
        var output = [Float](repeating: -99, count: input.count / Int(channels) * Int(outputChannels))
        let inBytes = UInt32(samples.count * MemoryLayout<Float>.stride)
        let outBytes = UInt32(output.count * MemoryLayout<Float>.stride)
        samples.withUnsafeMutableBytes { source in
            output.withUnsafeMutableBytes { dest in
                var sourceList = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: channels, mDataByteSize: inBytes, mData: source.baseAddress))
                var destList = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: outputChannels, mDataByteSize: outBytes, mData: dest.baseAddress))
                var timestamp = AudioTimeStamp()
                withUnsafePointer(to: &timestamp) { time in
                    #expect(audio_tap_io_proc(0, time, &sourceList, time, &destList, time, UnsafeMutableRawPointer(context)) == 0)
                }
            }
        }
        return output
    }
    private func context(output: UInt32) throws -> OpaquePointer {
        try #require(audio_tap_context_create(.init(tap_stream_index: 0, output_stream_index: 0, tap_channels: 2, output_channels: output, sample_rate: 1000, tap_non_interleaved: false, output_non_interleaved: false), 1, false))
    }
    @Test func unityRampMuteHeartbeat() throws {
        let ctx = try context(output: 2); defer { audio_tap_context_destroy(ctx) }
        let input = [Float](repeating: 1, count: 20)
        #expect(render(ctx, input: input, channels: 2, outputChannels: 2) == input)
        let beat = audio_tap_context_heartbeat(ctx)
        audio_tap_context_set_gain(ctx, 0.25)
        let ramp = render(ctx, input: input, channels: 2, outputChannels: 2)
        #expect(abs(ramp[0] - 0.90625) < 0.0001)
        #expect(abs(ramp[14] - 0.25) < 0.0001)
        #expect(ramp[18] == 0.25)
        for i in 1..<10 { #expect(ramp[2*i] <= ramp[2*(i-1)]); #expect(abs(ramp[2*i] - ramp[2*(i-1)]) <= 0.094) }
        audio_tap_context_set_muted(ctx, true)
        // M7 requires a smooth mute ramp, with exact silence after the ramp ends.
        let muted = render(ctx, input: input, channels: 2, outputChannels: 2)
        #expect(abs(muted[0] - 0.21875) < 0.0001)
        #expect(muted.suffix(6).allSatisfy { $0 == 0 })
        for i in 1..<10 { #expect(abs(muted[2*i] - muted[2*(i-1)]) <= 0.032) }
        audio_tap_context_set_muted(ctx, false)
        let unmuted = render(ctx, input: input, channels: 2, outputChannels: 2)
        #expect(abs(unmuted[0] - 0.03125) < 0.0001)
        #expect(unmuted.suffix(6).allSatisfy { $0 == 0.25 })
        #expect(audio_tap_context_heartbeat(ctx) == beat + 3)
    }
    @Test func nonfiniteGainAndInactiveContext() throws {
        let ctx = try context(output: 2); defer { audio_tap_context_destroy(ctx) }
        let input = [Float](repeating: 1, count: 20)
        let cases: [(Float, Float)] = [(-.infinity, 0), (.infinity, 1), (.nan, 1)]
        for (gain, expected) in cases {
            audio_tap_context_set_gain(ctx, gain)
            #expect(render(ctx, input: input, channels: 2, outputChannels: 2).suffix(6).allSatisfy { $0 == expected })
        }
        let beat = audio_tap_context_heartbeat(ctx)
        audio_tap_context_set_active(ctx, false)
        #expect(render(ctx, input: input, channels: 2, outputChannels: 2).allSatisfy { $0 == 0 })
        #expect(audio_tap_context_heartbeat(ctx) == beat)
    }
    @Test func nullableBuffersAndInputOnlyMeter() throws {
        let ctx = try context(output: 0); defer { audio_tap_context_destroy(ctx) }
        var input: [Float] = [1, 1]
        var output: [Float] = [7, 7]
        var time = AudioTimeStamp()
        input.withUnsafeMutableBytes { source in
            output.withUnsafeMutableBytes { dest in
                var sourceList = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 8, mData: source.baseAddress))
                var destList = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(mNumberChannels: 2, mDataByteSize: 8, mData: dest.baseAddress))
                withUnsafePointer(to: &time) { timestamp in
                    #expect(audio_tap_io_proc(0, timestamp, &sourceList, timestamp, nil, timestamp, UnsafeMutableRawPointer(ctx)) == 0)
                    #expect(audio_tap_context_rms(ctx) == 1)
                    #expect(audio_tap_context_heartbeat(ctx) == 1)
                    #expect(audio_tap_io_proc(0, timestamp, nil, timestamp, &destList, timestamp, UnsafeMutableRawPointer(ctx)) == 0)
                    #expect(audio_tap_io_proc(0, timestamp, nil, timestamp, nil, timestamp, UnsafeMutableRawPointer(ctx)) == 0)
                }
            }
        }
        #expect(output == [0, 0])
        #expect(audio_tap_context_heartbeat(ctx) == 1)
    }
    @Test func onlyTapInputStreamIsEnabled() {
        #expect(!audio_tap_input_stream_enabled(0, 0))
        #expect(audio_tap_input_stream_enabled(0, 1))
        for count in [UInt32(2), 3, 8] {
            #expect((0..<count).filter { audio_tap_input_stream_enabled($0, count) } == [count - 1])
        }
    }
    @Test func channelMapping() throws {
        let mono = try context(output: 1); defer { audio_tap_context_destroy(mono) }
        #expect(render(mono, input: [0.25, 0.75, -1, 1], channels: 2, outputChannels: 1) == [0.5, 0])
        let surround = try context(output: 4); defer { audio_tap_context_destroy(surround) }
        #expect(render(surround, input: [0.25, 0.75], channels: 2, outputChannels: 4) == [0.25, 0.75, 0, 0])
    }
}
