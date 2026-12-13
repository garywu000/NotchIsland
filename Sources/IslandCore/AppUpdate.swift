import CryptoKit
import Foundation

/// A published release, read from GitHub's "latest release" endpoint.
public struct AppRelease: Sendable, Equatable {
    public var version: String          // "0.3.1", without the leading "v"
    public var notes: String
    public var pageURL: URL
    public var downloadURL: URL
    public var downloadSize: Int
    /// Where the Ed25519 signature of the disk image is published (`NotchIsland.dmg.sig`).
    public var signatureURL: URL

    public init(version: String, notes: String, pageURL: URL, downloadURL: URL, downloadSize: Int, signatureURL: URL) {
        self.version = version; self.notes = notes; self.pageURL = pageURL
        self.downloadURL = downloadURL; self.downloadSize = downloadSize; self.signatureURL = signatureURL
    }
}

public enum AppUpdateRules {
    public static let repository = "garywu000/NotchIsland"
    public static let assetName = "NotchIsland.dmg"
    public static let signatureAssetName = "NotchIsland.dmg.sig"
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    public static let releasesPage = URL(string: "https://github.com/\(repository)/releases/latest")!
    public static let maximumDownloadSize = 200 * 1024 * 1024
    public static let maximumSignatureSize = 1024
    /// The release-signing public key (scripts/update-signing.swift). Ad-hoc code signatures prove a bundle is
    /// intact, not who built it; this proves the disk image came from the maintainer's key.
    public static let updatePublicKey = "/bdQ3ndb+D46QS1se/MObwCwWtUyzcO+LSGWDsRrZx8="
    /// Every release is code-signed by the self-signed "Notch Island Release" certificate. A stable signer keeps
    /// macOS permissions across updates; the updater also refuses a bundle signed by anything else.
    public static let releaseCodeRequirement =
        #"=identifier "dev.notchisland.app" and certificate leaf = H"6725a4940383bf8a5da79c75c5d8874814fff3b1""#

    /// Dotted numeric versions only: every component a non-empty run of ASCII digits ("v" prefix allowed).
    public static func versionParts(_ v: String) -> [Int]? {
        let trimmed = v.hasPrefix("v") ? String(v.dropFirst()) : v
        let pieces = trimmed.split(separator: ".", omittingEmptySubsequences: false)
        guard !pieces.isEmpty, pieces.count <= 4 else { return nil }
        var numbers: [Int] = []
        for piece in pieces {
            guard !piece.isEmpty, piece.count <= 6, piece.allSatisfy({ $0.isASCII && $0.isNumber }), let n = Int(piece) else { return nil }
            numbers.append(n)
        }
        return numbers
    }

    /// True when `remote` is a later dotted version than `local` ("0.10.0" > "0.9.3"; "1.0" == "1.0.0").
    public static func isNewer(_ remote: String, than local: String) -> Bool {
        guard let r = versionParts(remote), let l = versionParts(local) else { return false }
        for i in 0..<max(r.count, l.count) {
            let a = i < r.count ? r[i] : 0, b = i < l.count ? l[i] : 0
            if a != b { return a > b }
        }
        return false
    }

    public static func isAcceptableSize(_ size: Int) -> Bool { size > 0 && size <= maximumDownloadSize }

    /// Parses GitHub's release JSON. Nil for drafts, prereleases, other repositories, or a release without
    /// both the disk image and its signature; downloads must be https URLs on github.com for this repository.
    public static func parseLatest(_ data: Data) -> AppRelease? {
        struct Asset: Decodable { let name: String; let browser_download_url: URL; let size: Int }
        struct Release: Decodable {
            let tag_name: String; let html_url: URL; let body: String?
            let draft: Bool?; let prerelease: Bool?; let assets: [Asset]
        }
        guard let release = try? JSONDecoder().decode(Release.self, from: data),
              release.draft != true, release.prerelease != true,
              let asset = release.assets.first(where: { $0.name == assetName }),
              let signature = release.assets.first(where: { $0.name == signatureAssetName }),
              isTrustedDownload(asset.browser_download_url, name: assetName),
              isTrustedDownload(signature.browser_download_url, name: signatureAssetName),
              isAcceptableSize(asset.size) else { return nil }
        let version = release.tag_name.hasPrefix("v") ? String(release.tag_name.dropFirst()) : release.tag_name
        guard !version.hasPrefix("v"), versionParts(version) != nil else { return nil }
        return AppRelease(version: version, notes: release.body ?? "", pageURL: release.html_url,
                          downloadURL: asset.browser_download_url, downloadSize: asset.size,
                          signatureURL: signature.browser_download_url)
    }

    public static func isTrustedDownload(_ url: URL, name: String = assetName) -> Bool {
        url.scheme == "https" && url.host == "github.com"
            && url.path.hasPrefix("/\(repository)/releases/download/")
            && url.lastPathComponent == name
    }

    /// Verifies a base64 Ed25519 signature of `data` against `publicKey` (base64, 32 bytes).
    public static func isValidSignature(_ signatureText: String, for data: Data, publicKey: String = updatePublicKey) -> Bool {
        guard let keyData = Data(base64Encoded: publicKey),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: keyData),
              let signature = Data(base64Encoded: signatureText.trimmingCharacters(in: .whitespacesAndNewlines)) else { return false }
        return key.isValidSignature(signature, for: data)
    }

    public static func isLoopback(_ url: URL?) -> Bool {
        url?.scheme == "http" && (url?.host == "127.0.0.1" || url?.host == "localhost")
    }
}

extension AppUpdateRules {
    /// Where a release download may end up after redirects: GitHub and its release storage over https, or,
    /// only while testing against a local feed, that loopback server. The two never mix.
    public static func isTrustedFinalHost(_ url: URL?, localFeed: URL? = nil) -> Bool {
        guard let url, let host = url.host else { return false }
        if let localFeed { return isLoopback(url) && host == localFeed.host && url.port == localFeed.port }
        return url.scheme == "https" && (host == "github.com" || host.hasSuffix(".githubusercontent.com"))
    }

    /// The release metadata must come from the GitHub API itself (or the configured local feed).
    public static func isTrustedFeedResponse(_ url: URL?, feed: URL) -> Bool {
        guard let url else { return false }
        if isLoopback(feed) { return isLoopback(url) && url.host == feed.host && url.port == feed.port }
        return url.scheme == "https" && url.host == "api.github.com"
    }
}

/// When a background update may install itself without bothering anyone. The person must have stepped away (no
/// keyboard, mouse or trackpad input): 2 minutes, or 10 while music plays (it keeps playing in its own app; the island
/// only blinks off for a few seconds). An open island doesn't block it — most people keep it showing (user, 2026-12-06).
/// A call or recording (mic/camera/screen in use) or a file being dragged always waits.
public struct QuietInstallRule: Sendable, Equatable {
    public var minimumIdle: TimeInterval = 120
    public var minimumIdleWhilePlaying: TimeInterval = 600
    public init() {}

    public struct Moment: Sendable, Equatable {
        public var idleSeconds: TimeInterval
        public var islandOpen: Bool
        public var mediaPlaying: Bool
        public var captureActive: Bool
        public var dragging: Bool
        /// A timer (running or paused) or a file action is in progress: a relaunch would lose it (Codex 0.9.0 sweep #2).
        public var busy: Bool
        public init(idleSeconds: TimeInterval, islandOpen: Bool, mediaPlaying: Bool, captureActive: Bool, dragging: Bool,
                    busy: Bool = false) {
            self.idleSeconds = idleSeconds; self.islandOpen = islandOpen; self.mediaPlaying = mediaPlaying
            self.captureActive = captureActive; self.dragging = dragging; self.busy = busy
        }
    }

    public func allows(_ m: Moment) -> Bool {
        guard m.idleSeconds.isFinite, !m.captureActive, !m.dragging, !m.busy else { return false }
        return m.idleSeconds >= (m.mediaPlaying ? minimumIdleWhilePlaying : minimumIdle)
    }
}
