import AppKit
import CoreImage
import IslandCore

/// System-wide Now Playing (browsers, QQMusic, Spotify, Music, QuickTime…) via the MediaRemote helper
/// hosted in /usr/bin/perl (see Sources/MediaRemoteHelper/helper.m and docs/spikes/now-playing.md).
@MainActor
public final class NowPlayingService {
    public let updates: AsyncStream<NowPlayingInfo?>
    private let continuation: AsyncStream<NowPlayingInfo?>.Continuation
    private let makeHelper: () -> Process?
    private var process: Process?
    private var stdinPipe: Pipe?
    private var running = false
    private var backoff: TimeInterval = 1
    private var current: NowPlayingInfo?
    private var receivedState = false
    /// Each helper launch gets a generation; callbacks from an older process are ignored (Codex review M2 #2).
    private var generation = 0
    private var restartTask: Task<Void, Never>?
    /// Writes go through a background queue so a stuck helper can never block the main actor (review #1).
    private let writeQueue = DispatchQueue(label: "notchisland.nowplaying.commands")

    public convenience init(helperURL: URL) {
        self.init {
            guard FileManager.default.fileExists(atPath: helperURL.path) else { return nil }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
            process.arguments = ["-e", Self.loader, helperURL.path]
            return process
        }
    }

    init(makeHelper: @escaping () -> Process?) {
        self.makeHelper = makeHelper
        (updates, continuation) = AsyncStream.makeStream(of: NowPlayingInfo?.self, bufferingPolicy: .bufferingNewest(1))
    }

    public func start() {
        guard !running else { return }
        running = true
        launch()
    }

    public func stop() {
        running = false
        restartTask?.cancel()
        restartTask = nil
        backoff = 1
        teardownProcess(publishNil: true)
    }

    isolated deinit { stop(); continuation.finish() }

    /// Detaches every handler from the current helper, ends it, and forgets its partial output.
    private func teardownProcess(publishNil: Bool) {
        generation += 1
        if let p = process {
            (p.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
            p.terminationHandler = nil
            if p.isRunning { p.terminate() }
        }
        if let input = stdinPipe { writeQueue.async { try? input.fileHandleForWriting.close() } }   // helper exits on EOF
        process = nil
        stdinPipe = nil
        receivedState = false
        if publishNil, current != nil {   // never keep showing a track the dead helper can't vouch for
            current = nil
            continuation.yield(nil)
        }
    }

    public func send(_ command: MediaCommand) {
        let line: String = switch command {
        case .play: "play"
        case .pause: "pause"
        case .togglePlayPause: "toggle"
        case .next: "next"
        case .previous: "previous"
        case let .seek(t): "seek \(max(0, t))"
        }
        guard let handle = stdinPipe?.fileHandleForWriting else { return }
        let data = Data((line + "\n").utf8)
        // Throwing write (no Objective-C exception) on a background queue; SIGPIPE is ignored app-wide.
        writeQueue.async { try? handle.write(contentsOf: data) }
    }

    // MARK: Helper process

    private static let loader = """
    use DynaLoader; my $h = DynaLoader::dl_load_file($ARGV[0]) or exit 3; \
    my $s = DynaLoader::dl_find_symbol($h, "nih_run") or exit 4; \
    DynaLoader::dl_install_xsub("main::run", $s); run();
    """

    private func launch() {
        guard running, let p = makeHelper() else { return }
        let out = Pipe(), input = Pipe()
        p.standardOutput = out
        p.standardInput = input
        p.standardError = FileHandle.nullDevice
        generation += 1
        let gen = generation
        // Decode on the reader thread, including artwork processing. Each helper gets its own
        // decoder so a late response can't carry a previous helper's artwork into a new session.
        let reader = NowPlayingDecoder()
        out.fileHandleForReading.readabilityHandler = { [weak self] handle in
            reader.decode(handle.availableData) { info in
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.consume(info, generation: gen) } }
            }
        }
        p.terminationHandler = { [weak self] _ in
            Task { @MainActor in self?.helperExited(generation: gen) }
        }
        do {
            try p.run()
            process = p
            stdinPipe = input
        } catch {
            helperExited(generation: gen)
        }
    }

    private func helperExited(generation gen: Int) {
        guard gen == generation else { return }   // an old process; already replaced
        teardownProcess(publishNil: true)
        guard running else { return }
        // Restart with backoff (1, 2, 4 … 30 s).
        let delay = backoff
        backoff = min(30, backoff * 2)
        restartTask?.cancel()
        restartTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.launch()
        }
    }

    private func consume(_ info: NowPlayingInfo?, generation gen: Int) {
        guard gen == generation else { return }
        backoff = 1
        guard !receivedState || info != current else { return }
        receivedState = true
        current = info
        continuation.yield(info)
    }
}

/// Parses one helper line. Returns nil for unparseable lines; `.value == nil` means nothing is playing.
public enum NowPlayingLine {
    public struct Parsed: Sendable { public let value: NowPlayingInfo? }

    public static func parse(_ line: Data, previous: NowPlayingInfo?) -> Parsed? {
        guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return nil }
        if obj["none"] as? Bool == true { return Parsed(value: nil) }
        guard let title = obj["title"] as? String else { return nil }
        let artist = obj["artist"] as? String ?? ""
        var artwork = previous?.artwork, tint = previous?.artworkTint
        if obj["artworkChanged"] as? Bool == true {
            artwork = (obj["artwork"] as? String).flatMap { Data(base64Encoded: $0) }
            tint = artwork.flatMap(ArtworkTint.average(of:))
        }
        // Live streams can supply sentinel durations outside the countdown's representable range.
        let duration = (obj["duration"] as? Double).flatMap { seconds -> TimeInterval? in
            guard seconds > 0, Int(exactly: seconds.rounded(.down)) != nil else { return nil }
            return seconds
        }
        let info = NowPlayingInfo(
            title: title, artist: artist, album: obj["album"] as? String ?? "",
            duration: duration,
            elapsed: obj["elapsed"] as? Double ?? 0,
            elapsedTimestamp: Date(timeIntervalSince1970: obj["timestamp"] as? Double ?? Date().timeIntervalSince1970),
            isPlaying: (obj["playing"] as? Bool) ?? ((obj["playing"] as? Int) == 1),
            bundleID: obj["bundleID"] as? String, artwork: artwork, artworkTint: tint)
        return Parsed(value: info)
    }
}

/// Average colour of an image, for the waveform tint and the card glow.
public enum ArtworkTint {
    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .cacheIntermediates: false])

    public static func average(of data: Data) -> RGB? {
        guard let image = CIImage(data: data) else { return nil }
        let filter = CIFilter(name: "CIAreaAverage", parameters: [kCIInputImageKey: image,
                                                                  kCIInputExtentKey: CIVector(cgRect: image.extent)])
        guard let output = filter?.outputImage else { return nil }
        var px = [UInt8](repeating: 0, count: 4)
        context.render(output, toBitmap: &px, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                    format: .RGBA8, colorSpace: nil)
        return RGB(r: Double(px[0]) / 255, g: Double(px[1]) / 255, b: Double(px[2]) / 255)
    }
}

/// Splits a helper's byte stream into newline-terminated lines and decodes them in order.
final class NowPlayingDecoder: @unchecked Sendable {
    private var buffer = Data()
    private var previousInfo: NowPlayingInfo?
    private let lock = NSLock()

    func decode(_ chunk: Data, deliver: (NowPlayingInfo?) -> Void) {
        guard !chunk.isEmpty else { return }
        lock.withLock {
            buffer.append(chunk)
            while let end = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<end])
                buffer.removeSubrange(buffer.startIndex...end)
                guard let parsed = NowPlayingLine.parse(line, previous: previousInfo) else { continue }
                previousInfo = parsed.value
                deliver(parsed.value)
            }
        }
    }
}
