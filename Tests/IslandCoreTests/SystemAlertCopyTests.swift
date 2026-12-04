import Testing
@testable import IslandCore

@Suite struct SystemAlertCopyTests {
    let safari = AlertApp(bundleID: "com.apple.Safari", name: "Safari", pid: 10)
    var frontSafari: AlertApp { var a = safari; a.isFrontmost = true; return a }

    @Test func titlesEscalateWithSeverity() {
        #expect(SystemAlertCopy.title(.thermal(.serious, topApp: nil)) == "Your Mac is running hot")
        #expect(SystemAlertCopy.title(.thermal(.critical, topApp: nil)) == "Your Mac is very hot")
        #expect(SystemAlertCopy.title(.memory(.warning, topApp: nil)) == "Memory is running low")
        #expect(SystemAlertCopy.title(.memory(.critical, topApp: nil)) == "Memory is critically low")
        #expect(SystemAlertCopy.banner(.thermal(.critical, topApp: safari)) == "Mac very hot · Safari")
        #expect(SystemAlertCopy.banner(.memory(.critical, topApp: nil)) == "Memory critically low")
        #expect(SystemAlertCopy.title(.stuckApp(safari, cpuPercent: 104)) == "Safari is using high CPU")
        #expect(SystemAlertCopy.subtitle(.stuckApp(safari, cpuPercent: 104)) == "104% CPU for over 2 min")
        let long = AlertApp(bundleID: nil, name: "Safari Technology Preview", pid: 2)
        #expect(SystemAlertCopy.title(.stuckApp(long, cpuPercent: 312)) == "Safari Technology Preview")
        #expect(SystemAlertCopy.subtitle(.stuckApp(long, cpuPercent: 312)) == "High CPU · 312% for 2+ min")
    }

    @Test func quitIsNeverOfferedForTheFrontmostAppAndComesAfterTheSafeAction() {
        #expect(SystemAlertCopy.actions(.thermal(.serious, topApp: safari)) == [.details])
        #expect(SystemAlertCopy.actions(.memory(.warning, topApp: safari)) == [.details, .quit])
        #expect(SystemAlertCopy.actions(.memory(.warning, topApp: frontSafari)) == [.details])
        #expect(SystemAlertCopy.actions(.memory(.warning, topApp: nil)) == [.details])
        #expect(SystemAlertCopy.actions(.stuckApp(safari, cpuPercent: 99)) == [.show, .quit])
        #expect(SystemAlertCopy.actions(.stuckApp(frontSafari, cpuPercent: 99)) == [.show])
        #expect(SystemAlertCopy.accessibilityLabel(.quit, alert: .stuckApp(safari, cpuPercent: 99)) == "Quit Safari")
    }

    @Test func capsLockDesktopAndNotices() {
        #expect(SystemAlertCopy.capsLock(on: true) == "Caps Lock On")
        #expect(SystemAlertCopy.space(index: 2, label: nil) == "Desktop 2")
        #expect(SystemAlertCopy.space(index: 2, label: "  Coding ") == "Coding")
        #expect(SystemAlertCopy.spaceAnnouncement(index: 2, label: "Coding") == "Desktop 2, Coding")
        #expect(SystemAlertCopy.spaceUsesDots(count: 6) && !SystemAlertCopy.spaceUsesDots(count: 7))
        #expect(SystemAlertCopy.didNotQuit(safari) == "Safari didn’t quit")
        #expect(SystemAlertCopy.didNotQuit(AlertApp(bundleID: nil, name: "Microsoft PowerPoint", pid: 1)) == "Microsoft PowerPoint didn’t quit")
        #expect(SystemAlertCopy.didNotQuit(AlertApp(bundleID: nil, name: "Safari Technology Preview Helper", pid: 1)) == "The app didn’t quit")
    }
}
