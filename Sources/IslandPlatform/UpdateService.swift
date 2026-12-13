import AppKit
import IslandCore
import Observation

/// Finds newer releases on GitHub and installs one in a click.
///
/// 1. Download the disk image and its Ed25519 signature; reject both unless the signature matches the
///    maintainer's key built into the app (ad-hoc code signatures alone don't say who built a bundle).
/// 2. Mount read-only, check the bundle id, the exact version and the code signature, copy it out.
/// 3. Swap it with this copy in one atomic rename, so Applications never lacks an app.
/// 4. Open the new copy and wait for it to report it started; if it doesn't, or exits, swap back.
/// Every step before the swap leaves the installed app untouched.
@MainActor @Observable
public final class UpdateService {
    public enum State: Equatable {
        case idle
        case checking
        case upToDate(checkedAt: Date)
        case available(AppRelease)
        case downloading(AppRelease, fraction: Double)
        case installing(AppRelease)
        case failed(String, AppRelease?)
    }

    /// Posted by a freshly updated copy once it has started (object: its version).
    public static let readyNotification = Notification.Name("dev.notchisland.update-ready")
    /// Set by the old copy right before it opens the new one; the new copy consumes it.
    public static let justUpdatedKey = "JustUpdated"
    private static let lastAutomaticCheckKey = "LastAutomaticUpdateCheck"
    private static let readinessTimeout: TimeInterval = 45

    public private(set) var state: State = .idle
    /// Called when a check finds a newer version: a background one, or Check for Updates (the second argument).
    /// A manual check used to only show the button, so an update found that way waited hours for the next background
    /// check before installing itself (a friend's report on 0.5.3).
    @ObservationIgnored public var onNewRelease: (@MainActor (AppRelease, _ userInitiated: Bool) -> Void)?
    /// How often the background check runs: daily, or every 6 hours when updates install themselves.
    @ObservationIgnored public var automaticInterval: TimeInterval = 24 * 60 * 60
    /// Release hotkeys and save state right before the new copy opens; `resume` undoes it on failure.
    @ObservationIgnored public var handOff: @MainActor () -> Void = {}
    @ObservationIgnored public var resume: @MainActor () -> Void = {}

    @ObservationIgnored private var timers: [Timer] = []
    @ObservationIgnored private var automaticChecks = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let feedURL: URL
    @ObservationIgnored private let bundle: Bundle

    public init(bundle: Bundle = .main) {
        self.bundle = bundle
        // A loopback feed can stand in for GitHub when testing an update end to end.
        if let override = UserDefaults.standard.string(forKey: "UpdateFeedURL"), let url = URL(string: override),
           AppUpdateRules.isLoopback(url) {
            feedURL = url
        } else {
            feedURL = AppUpdateRules.latestReleaseAPI
        }
    }

    private var localFeed: URL? { AppUpdateRules.isLoopback(feedURL) ? feedURL : nil }

    public var currentVersion: String {
        bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    public var availableRelease: AppRelease? {
        switch state {
        case let .available(r), let .downloading(r, _), let .installing(r): r
        case let .failed(_, r): r
        default: nil
        }
    }

    /// Automatic checks: at most one a day across launches, the first no sooner than a minute after launch.
    public func startAutomaticChecks() {
        guard !automaticChecks else { return }
        automaticChecks = true
        let first = Timer(timeInterval: 60, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.automaticCheckIfDue() }
        }
        first.tolerance = 30
        let hourly = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.automaticCheckIfDue() }
        }
        hourly.tolerance = 10 * 60
        for timer in [first, hourly] { RunLoop.main.add(timer, forMode: .common) }
        timers = [first, hourly]
    }

    public func stopAutomaticChecks() {
        automaticChecks = false
        timers.forEach { $0.invalidate() }
        timers = []
    }

    private func automaticCheckIfDue() {
        guard automaticChecks else { return }
        let defaults = UserDefaults.standard
        if let last = defaults.object(forKey: Self.lastAutomaticCheckKey) as? Date,
           Date.now.timeIntervalSince(last) < automaticInterval, last <= .now { return }
        guard check(userInitiated: false) else { return }
        defaults.set(Date.now, forKey: Self.lastAutomaticCheckKey)
    }

    /// Returns false when a check, download or install is already running (nothing was sent).
    @discardableResult
    public func check(userInitiated: Bool) -> Bool {
        switch state {
        case .checking, .downloading, .installing: return false
        default: break
        }
        state = .checking
        let local = currentVersion
        let url = feedURL
        task = Task { [weak self] in
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            request.setValue("NotchIsland-UpdateCheck", forHTTPHeaderField: "User-Agent")
            let result: State
            do {
                let hops = DownloadGuard(limit: 1 << 20, report: nil) { AppUpdateRules.isTrustedFeedResponse($0, feed: url) }
                let (data, response) = try await URLSession.shared.data(for: request, delegate: hops)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      AppUpdateRules.isTrustedFeedResponse(http.url, feed: url) else { throw URLError(.badServerResponse) }
                guard let release = Self.parse(data, feed: url) else {
                    throw CocoaError(.coderReadCorrupt, userInfo: [NSLocalizedDescriptionKey: "The release information couldn't be read."])
                }
                result = AppUpdateRules.isNewer(release.version, than: local) ? .available(release) : .upToDate(checkedAt: .now)
            } catch {
                // A quiet background check that fails (offline) leaves no error behind.
                result = userInitiated ? .failed("Couldn’t check for updates: \(error.localizedDescription)", nil) : .idle
            }
            guard let self else { return }
            self.state = result
            if case let .available(release) = result { self.onNewRelease?(release, userInitiated) }
        }
        return true
    }

    private nonisolated static func parse(_ data: Data, feed: URL) -> AppRelease? {
        guard AppUpdateRules.isLoopback(feed) else { return AppUpdateRules.parseLatest(data) }
        // Local test feed: {"version", "url", "size", "sig"}, all served by the same loopback server.
        struct Local: Decodable { let version: String; let url: URL; let size: Int; let sig: URL }
        guard let local = try? JSONDecoder().decode(Local.self, from: data),
              AppUpdateRules.versionParts(local.version) != nil, AppUpdateRules.isAcceptableSize(local.size),
              AppUpdateRules.isTrustedFinalHost(local.url, localFeed: feed),
              AppUpdateRules.isTrustedFinalHost(local.sig, localFeed: feed) else { return nil }
        return AppRelease(version: local.version, notes: "", pageURL: local.url, downloadURL: local.url,
                          downloadSize: local.size, signatureURL: local.sig)
    }

    // MARK: Install

    /// For quiet installs: asked again right before the swap, after the download, since the moment may have passed
    /// (the user came back, a timer started). false → the download is discarded and the release stays available.
    @ObservationIgnored public var mayRelaunch: (@MainActor () -> Bool)?

    public func install(quiet: Bool = false) {
        guard let release = availableRelease else { return }
        switch state {
        case .downloading, .installing: return
        default: break
        }
        let current = bundle.bundleURL
        do { try AppUninstaller.checkMovable(bundleURL: current) } catch {
            state = .failed("This copy can’t update itself: \(error.localizedDescription) Download the new version from the releases page instead.", release)
            return
        }
        state = .downloading(release, fraction: 0)
        let localFeed = localFeed
        task = Task { [weak self] in
            guard let self else { return }
            var dmg: URL?
            do {
                let signature = try await Self.fetch(release.signatureURL, limit: AppUpdateRules.maximumSignatureSize,
                                                     localFeed: localFeed, progress: nil)
                let file = try await Self.fetch(release.downloadURL, limit: AppUpdateRules.maximumDownloadSize,
                                                localFeed: localFeed) { [weak self] fraction in
                    Task { @MainActor [weak self] in
                        guard let self, case .downloading(let r, let last) = self.state, r == release, fraction - last >= 0.02 else { return }
                        self.state = .downloading(release, fraction: min(1, fraction))
                    }
                }
                dmg = file
                self.state = .installing(release)
                let staged = try await Self.verifyAndExtract(dmg: file, signatureFile: signature, release: release,
                                                             bundleID: self.bundle.bundleIdentifier, next: current)
                try? FileManager.default.removeItem(at: file)
                try? FileManager.default.removeItem(at: signature)
                if quiet, let mayRelaunch = self.mayRelaunch, !mayRelaunch() {
                    try? FileManager.default.removeItem(at: staged)
                    self.state = .available(release)   // the quiet-install check tries again later
                    return
                }
                try self.swapAndRelaunch(current: current, staged: staged, release: release)
            } catch {
                if let dmg { try? FileManager.default.removeItem(at: dmg) }
                self.state = .failed("The update couldn’t be installed: \(error.localizedDescription) Notch Island wasn’t changed.", release)
            }
        }
    }

    /// Downloads to a temporary file, enforcing the final host and a byte limit while bytes arrive.
    private nonisolated static func fetch(_ url: URL, limit: Int, localFeed: URL?,
                                          progress: (@Sendable (Double) -> Void)?) async throws -> URL {
        let delegate = DownloadGuard(limit: Int64(limit), report: progress) { AppUpdateRules.isTrustedFinalHost($0, localFeed: localFeed) }
        let (temporary, response) = try await URLSession.shared.download(from: url, delegate: delegate)
        let fm = FileManager.default
        let size = (try? fm.attributesOfItem(atPath: temporary.path)[.size] as? Int) ?? -1
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              AppUpdateRules.isTrustedFinalHost(http.url, localFeed: localFeed), size > 0, size <= limit else {
            try? fm.removeItem(at: temporary)
            throw URLError(.badServerResponse)
        }
        let file = fm.temporaryDirectory.appendingPathComponent("NotchIsland-\(UUID().uuidString)-\(url.lastPathComponent)")
        try fm.moveItem(at: temporary, to: file)
        return file
    }

    /// Checks the signature and size, mounts the image read-only, checks the app inside, and copies it next
    /// to `next` (same volume, so the swap can be atomic).
    private nonisolated static func verifyAndExtract(dmg: URL, signatureFile: URL, release: AppRelease, bundleID: String?,
                                                     next: URL) async throws -> URL {
        let fm = FileManager.default
        guard let data = fm.contents(atPath: dmg.path), data.count == release.downloadSize,
              let signature = fm.contents(atPath: signatureFile.path),
              AppUpdateRules.isValidSignature(String(decoding: signature, as: UTF8.self), for: data) else {
            throw failure("The download isn’t signed by Notch Island’s maintainer.")
        }
        let mount = fm.temporaryDirectory.appendingPathComponent("NotchIsland-mount-\(UUID().uuidString)")
        try fm.createDirectory(at: mount, withIntermediateDirectories: false)
        // The image's bytes are already authenticated above, so hdiutil's own checksum pass is skipped.
        try run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-noverify", "-mountpoint", mount.path])
        defer {
            // Spotlight may still be indexing the fresh volume, which holds a detach for ~10 s; nothing below
            // needs the image once the app is copied out, so the detach runs on its own.
            let detach = Process()
            detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            detach.arguments = ["detach", mount.path, "-force"]
            detach.standardOutput = FileHandle.nullDevice
            detach.standardError = FileHandle.nullDevice
            try? detach.run()
        }
        let app = mount.appendingPathComponent("NotchIsland.app")   // the name it ships under, whatever this copy is called
        guard let candidate = Bundle(url: app),
              let id = candidate.bundleIdentifier, id == bundleID,
              candidate.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == release.version else {
            throw failure("The download isn’t Notch Island \(release.version).")
        }
        try run("/usr/bin/codesign", ["--verify", "--deep", "--strict",
                                      "--test-requirement=\(AppUpdateRules.releaseCodeRequirement)", app.path])
        let staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: next, create: true)
        let staged = staging.appendingPathComponent(next.lastPathComponent)
        try fm.copyItem(at: app, to: staged)
        return staged
    }

    /// Exchanges two paths in one step (APFS and HFS+ both support it); after it, `staged` holds the old copy.
    private nonisolated static func exchange(_ a: URL, _ b: URL) throws {
        guard renamex_np(a.path, b.path, UInt32(RENAME_SWAP)) == 0 else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)])
        }
    }

    private func swapAndRelaunch(current: URL, staged: URL, release: AppRelease) throws {
        do { try Self.exchange(staged, current) } catch {
            try? FileManager.default.removeItem(at: staged.deletingLastPathComponent())
            throw error
        }
        let backup = staged   // after the swap, the previous version
        handOff()
        // A one-time token: only the copy launched for this update can answer with it.
        let token = UUID().uuidString
        UserDefaults.standard.set(token, forKey: Self.justUpdatedKey)
        UserDefaults.standard.synchronize()

        let h = Handshake()
        let rollBack: @MainActor (String) -> Void = { [weak self] reason in
            guard !h.settled else { return }
            h.settled = true
            if let observer = h.observer { DistributedNotificationCenter.default().removeObserver(observer) }
            h.launched?.forceTerminate()
            UserDefaults.standard.removeObject(forKey: Self.justUpdatedKey)
            let restored = (try? Self.exchange(backup, current)) != nil
            // After a good restore, `backup` holds the rejected new copy; nothing should pile up per attempt.
            if restored { try? FileManager.default.removeItem(at: backup.deletingLastPathComponent()) }
            self?.resume()
            self?.state = .failed(restored
                ? "The new version didn’t start (\(reason)). The previous version was put back."
                : "The new version didn’t start (\(reason)), and the previous version couldn’t be put back automatically. It’s at \(backup.path).",
                release)
        }
        let commit: @MainActor () -> Void = {
            // Only the process this update launched, still alive, can confirm it.
            guard !h.settled, let launched = h.launched, let ready = h.readyPID,
                  launched.processIdentifier == ready, !launched.isTerminated else { return }
            h.settled = true
            if let observer = h.observer { DistributedNotificationCenter.default().removeObserver(observer) }
            try? FileManager.default.trashItem(at: backup, resultingItemURL: nil)   // the old version, recoverable from the Trash
            NSApp.terminate(nil)
        }
        h.observer = DistributedNotificationCenter.default().addObserver(forName: Self.readyNotification, object: token,
                                                                       queue: .main) { note in
            let pid = (note.userInfo?["pid"] as? Int).map { pid_t($0) }
            MainActor.assumeIsolated {
                h.readyPID = pid
                commit()
            }
        }
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: current, configuration: config) { running, error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let running else { rollBack(error?.localizedDescription ?? "it couldn’t be opened"); return }
                    h.launched = running
                    commit()   // in case the ready signal arrived first
                }
            }
        }
        // No ready signal in time, or the new process exited first: put the old version back.
        Task { @MainActor in
            let deadline = Date.now.addingTimeInterval(Self.readinessTimeout)
            while !h.settled, Date.now < deadline {
                try? await Task.sleep(for: .milliseconds(500))
                if let launched = h.launched, launched.isTerminated { rollBack("it quit while starting"); return }
            }
            rollBack("it didn’t respond")
        }
    }

    /// The token left by the copy that installed this one, consumed on read; nil on an ordinary launch.
    public static func takeUpdateToken() -> String? {
        guard let token = UserDefaults.standard.string(forKey: justUpdatedKey) else { return nil }
        UserDefaults.standard.removeObject(forKey: justUpdatedKey)
        return token
    }

    /// Called by a copy that was just installed by an update, once it has finished launching.
    public static func announceReady(token: String) {
        DistributedNotificationCenter.default().postNotificationName(readyNotification, object: token,
                                                                     userInfo: ["pid": Int(ProcessInfo.processInfo.processIdentifier)],
                                                                     deliverImmediately: true)
    }

    @discardableResult
    private nonisolated static func run(_ tool: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try process.run()
        let output = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw failure("\(URL(fileURLWithPath: tool).lastPathComponent) failed.") }
        return output
    }

    private nonisolated static func failure(_ message: String) -> CocoaError {
        CocoaError(.fileReadCorruptFile, userInfo: [NSLocalizedDescriptionKey: message])
    }
}

/// State shared by the update handshake's callbacks, all on the main actor.
@MainActor private final class Handshake {
    var settled = false
    var observer: NSObjectProtocol?
    var launched: NSRunningApplication?
    var readyPID: pid_t?
}

/// Reports a download's progress and cancels it once more than `limit` bytes have arrived, whether or not the
/// server sent a length.
private final class DownloadGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let limit: Int64
    private let report: (@Sendable (Double) -> Void)?
    private let allowsHop: @Sendable (URL?) -> Bool
    private var observations: [NSKeyValueObservation] = []

    init(limit: Int64, report: (@Sendable (Double) -> Void)?, allowsHop: @escaping @Sendable (URL?) -> Bool) {
        self.limit = limit
        self.report = report
        self.allowsHop = allowsHop
    }

    /// Every redirect is checked before it is followed, so a request never visits a host outside its zone.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        guard allowsHop(request.url) else { task.cancel(); return nil }
        return request
    }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observations.append(task.observe(\.countOfBytesReceived) { [limit] task, _ in
            if task.countOfBytesReceived > limit { task.cancel() }
        })
        if let report {
            observations.append(task.progress.observe(\.fractionCompleted) { progress, _ in report(progress.fractionCompleted) })
        }
    }
}
