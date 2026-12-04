import Foundation
import Testing
import IslandCore
@testable import NotchIslandApp

/// Codex review r2 #1: Quit and Show act only on the exact process the alert was about.
/// Checked on the matching rules with sample values: a command-line test runner isn't a registered app
/// (on CI it has no process ID or bundle), so it can't stand in for a real one.
@Test func alertTargetMustBeTheSameProcess() {
    let launched = Date(timeIntervalSince1970: 1_000)
    let exact = AlertApp(bundleID: "com.example.editor", name: "Editor", pid: 4242, launchDate: launched)
    #expect(ActivityHub.isSameProcess(exact, bundleID: "com.example.editor", name: "Editor", started: launched))

    // Same PID and bundle, different process (relaunched, or the PID was reused).
    #expect(!ActivityHub.isSameProcess(exact, bundleID: "com.example.editor", name: "Editor", started: launched.addingTimeInterval(60)))
    // Start time unknown on either side.
    #expect(!ActivityHub.isSameProcess(exact, bundleID: "com.example.editor", name: "Editor", started: nil))
    var unknownStart = exact
    unknownStart.launchDate = nil
    #expect(!ActivityHub.isSameProcess(unknownStart, bundleID: "com.example.editor", name: "Editor", started: launched))
    // Another app now has that PID.
    #expect(!ActivityHub.isSameProcess(exact, bundleID: "com.example.other", name: "Editor", started: launched))

    // Apps without a bundle ID are matched by name.
    var noBundle = exact
    noBundle.bundleID = nil
    #expect(ActivityHub.isSameProcess(noBundle, bundleID: nil, name: "Editor", started: launched))
    #expect(!ActivityHub.isSameProcess(noBundle, bundleID: nil, name: "Other", started: launched))
}
