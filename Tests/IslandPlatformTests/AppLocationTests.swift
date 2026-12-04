import Testing
@testable import IslandPlatform

@Test func offersMoveOnlyFromDiskImageDownloadsOrTranslocation() {
    let home = "/Users/sam"
    #expect(AppLocation.shouldOfferMove(path: "/Volumes/Notch Island/NotchIsland.app", isOnReadOnlyVolume: true, home: home))
    #expect(AppLocation.shouldOfferMove(path: "/private/var/folders/x/T/AppTranslocation/ABC/d/NotchIsland.app", isOnReadOnlyVolume: true, home: home))
    #expect(AppLocation.shouldOfferMove(path: "/Users/sam/Downloads/NotchIsland.app", isOnReadOnlyVolume: false, home: home))
    #expect(!AppLocation.shouldOfferMove(path: "/Applications/NotchIsland.app", isOnReadOnlyVolume: false, home: home))
    #expect(!AppLocation.shouldOfferMove(path: "/Users/sam/Applications/NotchIsland.app", isOnReadOnlyVolume: false, home: home))
    #expect(!AppLocation.shouldOfferMove(path: "/Users/sam/code/notch-island/dist/NotchIsland.app", isOnReadOnlyVolume: false, home: home))
    #expect(!AppLocation.shouldOfferMove(path: "/Volumes/External/Apps/NotchIsland.app", isOnReadOnlyVolume: false, home: home))
}

@Test func neverReplacesANewerOrForeignInstalledCopy() {
    let running = AppLocation.BundleInfo(identifier: "app.notchisland", version: "0.2.0", build: "120")
    #expect(AppLocation.compare(running: running, installed: nil) == .none)
    #expect(AppLocation.compare(running: running, installed: .init(identifier: "app.notchisland", version: "0.1.0", build: "100")) == .older)
    #expect(AppLocation.compare(running: running, installed: .init(identifier: "app.notchisland", version: "0.2.0", build: "119")) == .older)
    #expect(AppLocation.compare(running: running, installed: .init(identifier: "app.notchisland", version: "0.2.0", build: "120")) == .sameOrNewer)
    #expect(AppLocation.compare(running: running, installed: .init(identifier: "app.notchisland", version: "0.10.0", build: "5")) == .sameOrNewer)
    #expect(AppLocation.compare(running: running, installed: .init(identifier: "com.other", version: "0.1.0", build: "1")) == .otherApp)
    #expect(AppLocation.compare(running: running, installed: .init(identifier: nil, version: nil, build: nil)) == .otherApp)
}

@Test func permissionNamesMatchSystemSettings() {
    #expect(PermissionNames.accessibility(osMajor: 26) == "Accessibility")
    #expect(PermissionNames.accessibility(osMajor: 27) == "Device Control and Data Access")
    #expect(PermissionNames.accessibilityPath(osMajor: 27) == "Privacy & Security → Device Control and Data Access")
}
