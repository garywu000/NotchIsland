// Ed25519 signatures for release disk images. The app installs an update only if its NotchIsland.dmg
// matches NotchIsland.dmg.sig under the public key built into AppUpdateRules.updatePublicKey, so a
// replaced release file (or a compromised GitHub account alone) can't push code to users.
//
//   swift scripts/update-signing.swift generate     # once: writes the private key, prints the public key
//   swift scripts/update-signing.swift sign <file>  # prints the base64 signature (release.sh does this)
//
// The private key lives in ~/.config/notchisland/update-signing-key (mode 600) or $NOTCHISLAND_SIGNING_KEY.
// Back it up somewhere safe: without it, installed copies can't be updated in one click.
import CryptoKit
import Foundation

let keyPath = ProcessInfo.processInfo.environment["NOTCHISLAND_SIGNING_KEY"]
    ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/notchisland/update-signing-key").path

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("update-signing: \(message)\n".utf8))
    exit(1)
}

func loadKey() -> Curve25519.Signing.PrivateKey {
    guard let text = try? String(contentsOfFile: keyPath, encoding: .utf8),
          let raw = Data(base64Encoded: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: raw) else {
        fail("no signing key at \(keyPath) (run: swift scripts/update-signing.swift generate)")
    }
    return key
}

let args = CommandLine.arguments.dropFirst()
switch args.first {
case "generate":
    guard !FileManager.default.fileExists(atPath: keyPath) else { fail("\(keyPath) already exists; not overwriting it") }
    let key = Curve25519.Signing.PrivateKey()
    let dir = (keyPath as NSString).deletingLastPathComponent
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard FileManager.default.createFile(atPath: keyPath, contents: Data(key.rawRepresentation.base64EncodedString().utf8),
                                         attributes: [.posixPermissions: 0o600]) else { fail("couldn't write \(keyPath)") }
    print(key.publicKey.rawRepresentation.base64EncodedString())
case "public":
    print(loadKey().publicKey.rawRepresentation.base64EncodedString())
case "sign":
    guard let path = args.dropFirst().first, let data = FileManager.default.contents(atPath: path) else { fail("usage: sign <file>") }
    print(try loadKey().signature(for: data).base64EncodedString())
case "verify":   // verify <file> <signature> <public key>: exits nonzero unless it matches
    let rest = Array(args.dropFirst())
    guard rest.count == 3, let data = FileManager.default.contents(atPath: rest[0]),
          let sig = Data(base64Encoded: rest[1]), let pub = Data(base64Encoded: rest[2]),
          let key = try? Curve25519.Signing.PublicKey(rawRepresentation: pub), key.isValidSignature(sig, for: data) else {
        fail("signature does not verify against the pinned key")
    }
    print("signature OK")
default:
    fail("usage: update-signing.swift generate | public | sign <file>")
}
