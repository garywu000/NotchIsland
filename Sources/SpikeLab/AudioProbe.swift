import CoreAudio
import Foundation
import IslandPlatform

@MainActor func audioProbe(_ args: [String], meter: Bool) {
    guard let pid = args.first.flatMap(Int32.init), pid > 0 else {
        print("usage: SpikeLab \(meter ? "audio-meter" : "tap-probe") <pid> [linear gain] [seconds]")
        return
    }
    let gain = args.dropFirst().first.flatMap(Float.init) ?? 0.25
    let seconds = args.dropFirst(2).first.flatMap(Double.init) ?? 10
    guard gain.isFinite, (0...1).contains(gain), seconds.isFinite, seconds > 0 else {
        print("VERDICT: invalid gain or duration"); return
    }
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var target = pid, object: AudioObjectID = 0, size = UInt32(MemoryLayout<AudioObjectID>.size)
    let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<Int32>.size), &target, &size, &object)
    guard status == noErr, object != 0 else { print("VERDICT: PID translation failed: \(status), object \(object)"); return }
    do {
        let description = CATapDescription(stereoMixdownOfProcesses: [object])
        description.isPrivate = true
        description.muteBehavior = meter ? .unmuted : .mutedWhenTapped
        let output = meter ? nil : HALAudioProcessBackend.output(for: object)
        if !meter && output == nil { print("VERDICT: no output device for target"); return }
        let tap = try HALAudioTap(description: description, output: output, gain: meter ? 1 : gain, muted: false)
        defer { tap.stop() }
        print("Tap started; PID \(ProcessInfo.processInfo.processIdentifier)")
        let until = Date().addingTimeInterval(seconds)
        var energy = 0.0, samples = 0, previous: UInt64 = 0
        while Date() < until {
            RunLoop.current.run(until: Date().addingTimeInterval(0.025))
            let beat = tap.heartbeat
            if beat != previous {
                let rms = tap.rms
                energy += rms * rms; samples += 1; previous = beat
                print("RMS \(rms) heartbeat \(beat)")
            }
        }
        let rms = samples > 0 ? sqrt(energy / Double(samples)) : 0
        print("VERDICT: RMS \(rms) dBFS \(20 * log10(rms)) heartbeat \(tap.heartbeat) samples \(samples)")
    } catch { print("VERDICT: \(error.localizedDescription)") }
}

@MainActor func audioPrivacyProbe(_ args: [String]) {
    let seconds = args.first.flatMap(Double.init) ?? 10
    guard seconds.isFinite, seconds > 0 else { return }
    let suite = "SpikeLab-AudioPrivacy-\(UUID())"
    guard let defaults = UserDefaults(suiteName: suite) else { return }
    let monitor = PrivacyMonitor(defaults: defaults)
    monitor.start()
    defer { monitor.stop(); defaults.removePersistentDomain(forName: suite) }
    let until = Date().addingTimeInterval(seconds)
    while Date() < until {
        print("MIC \(monitor.usage.microphoneOn) degraded \(monitor.monitoringDegraded)")
        RunLoop.current.run(until: Date().addingTimeInterval(0.25))
    }
}
