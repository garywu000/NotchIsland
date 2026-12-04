import Foundation
import Testing
@testable import IslandPlatform

@Test func uninstallTrashesTheAppBundle() throws {
    let bundle = URL(fileURLWithPath: "/Applications/NotchIsland.app", isDirectory: true)
    var trashed: [URL] = []
    try AppUninstaller.moveToTrash(bundleURL: bundle) { trashed.append($0) }
    #expect(trashed == [bundle])
}

@Test func uninstallPropagatesTrashFailure() {
    let bundle = URL(fileURLWithPath: "/Applications/NotchIsland.app", isDirectory: true)
    #expect(throws: CocoaError(.fileWriteNoPermission)) {
        try AppUninstaller.moveToTrash(bundleURL: bundle) { _ in
            throw CocoaError(.fileWriteNoPermission)
        }
    }
}

@Test func uninstallRejectsAnUnbundledExecutable() {
    let directory = URL(fileURLWithPath: "/tmp/build/debug", isDirectory: true)
    var attemptedTrash = false
    #expect(throws: CocoaError.self) {
        try AppUninstaller.moveToTrash(bundleURL: directory) { _ in attemptedTrash = true }
    }
    #expect(!attemptedTrash)
}

@Test func uninstallChecksTheBundleCanMoveBeforeDisconnectingAnything() throws {
    let installed = URL(fileURLWithPath: "/Applications/NotchIsland.app", isDirectory: true)
    try AppUninstaller.checkMovable(bundleURL: installed, isReadOnlyVolume: { _ in false }, isWritable: { _ in true })
    #expect(throws: CocoaError.self) {
        try AppUninstaller.checkMovable(bundleURL: URL(fileURLWithPath: "/Volumes/Notch Island/NotchIsland.app"),
                                        isReadOnlyVolume: { _ in true }, isWritable: { _ in true })
    }
    #expect(throws: CocoaError.self) {
        try AppUninstaller.checkMovable(bundleURL: URL(fileURLWithPath: "/private/var/folders/x/AppTranslocation/A/d/NotchIsland.app"),
                                        isReadOnlyVolume: { _ in false }, isWritable: { _ in true })
    }
    #expect(throws: CocoaError.self) {
        try AppUninstaller.checkMovable(bundleURL: installed, isReadOnlyVolume: { _ in false }, isWritable: { _ in false })
    }
}
