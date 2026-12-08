import Darwin
import Foundation
import Testing
@testable import NotchIslandApp

@Test func appInstanceLockPermitsTheUpdatedExecutableAndRejectsItsDuplicate() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: folder) }
    let installed = folder.appendingPathComponent("installed")
    let staged = folder.appendingPathComponent("staged")
    try Data([1]).write(to: installed)
    try Data([2]).write(to: staged)

    do {
        let oldInstance = AppInstanceLock.acquire(for: installed)
        guard case .acquired = oldInstance else {
            Issue.record("The original executable should be able to start.")
            return
        }
        guard case .alreadyRunning = AppInstanceLock.acquire(for: installed) else {
            Issue.record("An extra launch of the original executable should be rejected.")
            return
        }

        let status = renamex_np(installed.path, staged.path, UInt32(RENAME_SWAP))
        try #require(status == 0)
        let updatedInstance = AppInstanceLock.acquire(for: installed)
        guard case .acquired = updatedInstance else {
            Issue.record("The updater should be able to start the replacement while the old process runs.")
            return
        }
        withExtendedLifetime((oldInstance, updatedInstance)) {
            guard case .alreadyRunning = AppInstanceLock.acquire(for: installed) else {
                Issue.record("The relaunch of the same replacement should be rejected.")
                return
            }
        }
    }

    guard case .acquired = AppInstanceLock.acquire(for: installed) else {
        Issue.record("A normal launch should work after the running process quits.")
        return
    }
}

@Test func appInstanceLockCanBeUnavailable() {
    guard case .unavailable = AppInstanceLock.acquire(for: nil) else {
        Issue.record("Unavailable locking should be distinguished from a duplicate launch.")
        return
    }
}
