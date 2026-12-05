import CryptoKit
import Foundation
import Testing
@testable import IslandCore

@Test func versionsCompareNumerically() {
    #expect(AppUpdateRules.isNewer("0.2.10", than: "0.2.9"))
    #expect(AppUpdateRules.isNewer("v0.3.0", than: "0.2.2"))
    #expect(AppUpdateRules.isNewer("1.0", than: "0.99.99"))
    #expect(!AppUpdateRules.isNewer("0.2.2", than: "0.2.2"))
    #expect(!AppUpdateRules.isNewer("1.0", than: "1.0.0"))
    #expect(!AppUpdateRules.isNewer("0.2.1", than: "0.2.2"))
    #expect(!AppUpdateRules.isNewer("beta", than: "0.1"))
    #expect(!AppUpdateRules.isNewer("v1..2", than: "0.1"))
    #expect(!AppUpdateRules.isNewer("v1.+2", than: "0.1"))
    #expect(!AppUpdateRules.isNewer("1.-2", than: "0.1"))
    #expect(!AppUpdateRules.isNewer("1.2.", than: "0.1"))
    #expect(!AppUpdateRules.isNewer("١.٢", than: "0.1"))   // non-ASCII digits
}

private func release(tag: String = "v0.3.0", url: String = "https://github.com/garywu000/NotchIsland/releases/download/v0.3.0/NotchIsland.dmg",
                     name: String = "NotchIsland.dmg", size: Int = 4_000_000, prerelease: Bool = false,
                     sig: String? = "https://github.com/garywu000/NotchIsland/releases/download/v0.3.0/NotchIsland.dmg.sig") -> Data {
    let sigAsset = sig.map { #",{"name":"NotchIsland.dmg.sig","browser_download_url":"\#($0)","size":89}"# } ?? ""
    return Data("""
    {"tag_name":"\(tag)","html_url":"https://github.com/garywu000/NotchIsland/releases/tag/\(tag)","body":"Notes",
     "draft":false,"prerelease":\(prerelease),"assets":[{"name":"\(name)","browser_download_url":"\(url)","size":\(size)}\(sigAsset)]}
    """.utf8)
}

@Test func parsesOnlyTrustedReleases() {
    let ok = AppUpdateRules.parseLatest(release())
    #expect(ok?.version == "0.3.0")
    #expect(ok?.downloadSize == 4_000_000)
    #expect(AppUpdateRules.parseLatest(release(prerelease: true)) == nil)
    #expect(AppUpdateRules.parseLatest(release(url: "https://evil.example/NotchIsland.dmg")) == nil)
    #expect(AppUpdateRules.parseLatest(release(url: "http://github.com/garywu000/NotchIsland/releases/download/v0.3.0/NotchIsland.dmg")) == nil)
    #expect(AppUpdateRules.parseLatest(release(url: "https://github.com/someone/else/releases/download/v0.3.0/NotchIsland.dmg")) == nil)
    #expect(AppUpdateRules.parseLatest(release(name: "Other.dmg")) == nil)
    #expect(AppUpdateRules.parseLatest(release(size: 900_000_000)) == nil)
    #expect(AppUpdateRules.parseLatest(release(tag: "nightly")) == nil)
    #expect(AppUpdateRules.parseLatest(Data("not json".utf8)) == nil)
    #expect(AppUpdateRules.parseLatest(release(sig: nil)) == nil)   // unsigned releases are never offered
    #expect(AppUpdateRules.parseLatest(release(sig: "https://evil.example/NotchIsland.dmg.sig")) == nil)
    #expect(AppUpdateRules.parseLatest(release(tag: "v1..2")) == nil)
    #expect(AppUpdateRules.parseLatest(release(tag: "vv1.2.3")) == nil)
}

@Test func signaturesMustMatchTheReleaseKey() {
    let key = Curve25519.Signing.PrivateKey()
    let other = Curve25519.Signing.PrivateKey()
    let publicKey = key.publicKey.rawRepresentation.base64EncodedString()
    let dmg = Data("disk image bytes".utf8)
    let good = try! key.signature(for: dmg).base64EncodedString()
    #expect(AppUpdateRules.isValidSignature(good + "\n", for: dmg, publicKey: publicKey))
    #expect(!AppUpdateRules.isValidSignature(good, for: Data("tampered".utf8), publicKey: publicKey))
    #expect(!AppUpdateRules.isValidSignature(try! other.signature(for: dmg).base64EncodedString(), for: dmg, publicKey: publicKey))
    #expect(!AppUpdateRules.isValidSignature("not base64", for: dmg, publicKey: publicKey))
    #expect(!AppUpdateRules.isValidSignature(good, for: dmg))   // a test key isn't the shipped key
}

@Test func redirectsStayInsideTheirTrustZone() {
    let local = URL(string: "http://127.0.0.1:8799/feed.json")!
    #expect(AppUpdateRules.isTrustedFinalHost(URL(string: "https://objects.githubusercontent.com/x")))
    #expect(!AppUpdateRules.isTrustedFinalHost(URL(string: "http://127.0.0.1:8799/NotchIsland.dmg")))   // production never ends on loopback
    #expect(AppUpdateRules.isTrustedFinalHost(URL(string: "http://127.0.0.1:8799/NotchIsland.dmg"), localFeed: local))
    #expect(!AppUpdateRules.isTrustedFinalHost(URL(string: "https://github.com/x"), localFeed: local))   // a local feed never leaves loopback
    #expect(!AppUpdateRules.isTrustedFinalHost(URL(string: "http://127.0.0.1:9000/x"), localFeed: local))
    #expect(AppUpdateRules.isTrustedFeedResponse(URL(string: "https://api.github.com/repos/x"), feed: AppUpdateRules.latestReleaseAPI))
    #expect(!AppUpdateRules.isTrustedFeedResponse(URL(string: "https://evil.example/x"), feed: AppUpdateRules.latestReleaseAPI))
    #expect(!AppUpdateRules.isTrustedFeedResponse(URL(string: "https://evil.example/feed.json"), feed: local))
}
