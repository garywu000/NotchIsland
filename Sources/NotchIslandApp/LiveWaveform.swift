import Foundation
import IslandCore
import IslandPlatform

/// Real audio levels for the waveform bars (user request: "like the iPhone, not replicated").
///
/// Cost model: a listen-only Core Audio tap on just the app that's playing, analysed on the audio thread into four
/// bands with three one-pole filters per sample (no FFT), and read by on-screen bars about 30 times a second. The tap
/// runs only while some waveform is on screen *and* music is playing; otherwise nothing runs and the bars fall back to
/// their built-in animation. It needs System Audio Recording permission, which the app only uses once the user has
/// agreed to it (per-app volume or Settings → Live waveform), so it never raises a prompt on its own.
@MainActor final class LiveWaveform {
    static let shared = LiveWaveform()

    /// Settings → Now Playing → Live waveform.
    /// Turning it off stops listening at once (no grace period), so macOS's purple dot goes away with the switch.
    var enabled = true {
        didSet {
            guard enabled != oldValue else { reconcile(); return }
            if enabled { reconcile() } else { stop() }
            NotificationCenter.default.post(name: Self.enabledChanged, object: nil)
        }
    }
    static let enabledChanged = Notification.Name("LiveWaveformEnabledChanged")
    /// The Now Playing app and whether it plays; the hub sets this.
    private(set) var source: (bundleID: String?, playing: Bool) = (nil, false)

    private let backend = HALAudioProcessBackend()
    private var tap: HALLevelTap?
    private var tappedBundleID: String?
    private var viewers = Set<ObjectIdentifier>()
    private var stopWork: DispatchWorkItem?
    private var retryAfter: Date?

    // Per-frame state for smoothing and per-band automatic gain.
    static let bands = 6
    private var smoothed = [Float](repeating: 0, count: bands)
    private var peaks = [Float](repeating: 0.02, count: bands)
    private var lastCounter: UInt64 = 0
    private var lastAdvance = Date.distantPast

    static let consentKey = "M7AudioCaptureConsent"   // shared with per-app volume

    var permitted: Bool { UserDefaults.standard.bool(forKey: Self.consentKey) }

    func setSource(bundleID: String?, playing: Bool) {
        guard bundleID != source.bundleID || playing != source.playing else { return }
        source = (bundleID, playing)
        reconcile()
    }

    func addViewer(_ id: ObjectIdentifier) { if viewers.insert(id).inserted { reconcile() } }
    func removeViewer(_ id: ObjectIdentifier) { if viewers.remove(id) != nil { reconcile() } }

    /// Smoothed 0…1 heights for six bars, or nil when no live audio is flowing (the bars then animate on their own).
    func frame() -> [Float]? {
        guard let tap else { return nil }
        let (raw, counter) = tap.read()
        let now = Date()
        if counter != lastCounter { lastCounter = counter; lastAdvance = now }
        guard now.timeIntervalSince(lastAdvance) < 0.35 else { return nil }   // tap silent or stalled
        var out = [Float](repeating: 0, count: Self.bands)
        for b in 0..<Self.bands {
            // Each band gets its own slowly decaying peak, so treble moves as much as bass; a floor keeps
            // near-silence from being blown up into full-height bars.
            peaks[b] = max(raw[b], peaks[b] * 0.992, 0.004)
            let target = min(1, raw[b] / peaks[b])
            // Fast attack, slower release, like a VU meter (and like the iPhone's bars).
            let k: Float = target > smoothed[b] ? 0.55 : 0.18
            smoothed[b] += k * (target - smoothed[b])
            out[b] = smoothed[b]
        }
        // Interleaved, so neighbouring bars rarely move in lockstep (as on iPhone): low-mid, upper-mid, bass,
        // presence, mid, air.
        return [out[1], out[3], out[0], out[4], out[2], out[5]]
    }

    private func reconcile() {
        let wanted = enabled && permitted && source.playing && !viewers.isEmpty && source.bundleID?.isEmpty == false
        if wanted {
            stopWork?.cancel(); stopWork = nil
            if tap == nil || tappedBundleID != source.bundleID { start() }
        } else if tap != nil, stopWork == nil {
            // A short grace period: pausing for a second, or the island re-laying out, shouldn't rebuild the tap.
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.stop() } }
            stopWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (source.playing ? 1 : 3), execute: work)
        }
    }

    private func start() {
        stop()
        if let retryAfter, retryAfter > .now { return }
        guard let id = source.bundleID,
              let entry = backend.processes().first(where: { $0.app.bundleID == id || $0.bundleIDs.contains(id) }) else {
            retryAfter = .now.addingTimeInterval(5)   // the app hasn't opened audio yet; look again soon
            DispatchQueue.main.asyncAfter(deadline: .now() + 5.1) { [weak self] in MainActor.assumeIsolated { self?.reconcile() } }
            return
        }
        do {
            tap = try backend.makeLevelTap(for: entry)
            tappedBundleID = id
            retryAfter = nil
            smoothed = .init(repeating: 0, count: Self.bands); peaks = .init(repeating: 0.02, count: Self.bands)
        } catch {
            // Denied or unsupported: keep the built-in animation, try again much later.
            retryAfter = .now.addingTimeInterval(60)
        }
    }

    private func stop() {
        stopWork?.cancel(); stopWork = nil
        tap?.stop(); tap = nil; tappedBundleID = nil
    }

    var isLive: Bool { tap != nil }
    var viewerCount: Int { viewers.count }
}
