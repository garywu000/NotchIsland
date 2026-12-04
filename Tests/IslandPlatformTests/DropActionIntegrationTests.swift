import Foundation
import IslandCore
import Testing
@testable import IslandPlatform

@Test @MainActor func settingsStorePersistsTrashTileMigrationOnce() throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: root, withIntermediateDirectories: false)
    defer { try? files.removeItem(at: root) }
    let file = root.appendingPathComponent("settings.json")
    let legacy = #"{"dropActions":[{"kind":{"zip":{}},"enabled":true}],"trashOnDropGrid":false}"#
    try Data(legacy.utf8).write(to: file)

    let store = SettingsStore(file: file)
    #expect(store.value.dropActions == [.init(.zip), .init(.trash)])
    #expect(store.value.trashOnDropGrid)
    let savedJSON = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    #expect(savedJSON["didAddTrashTile"] as? Bool == true)
    #expect(SettingsStore(file: file).value.dropActions == store.value.dropActions)

    store.value.dropActions.removeAll { $0.kind == .trash }
    let reopened = SettingsStore(file: file).value
    #expect(reopened.didAddTrashTile)
    #expect(reopened.dropActions == [.init(.zip)])
}

@Test @MainActor func settingsPublishEnabledCLIActionIDsAndTitles() throws {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = SettingsStore(file: root.appendingPathComponent("settings.json"))
    let export = root.appendingPathComponent("actions.txt")
    let defaults = try String(contentsOf: export, encoding: .utf8)
    #expect(defaults.contains("imageConvert:compressed\tCompress\n"))
    let interactive = DropAction(.rename(pattern: "", folder: nil))
    let preset = DropAction(.rename(pattern: "{name} {n}", folder: nil))
    store.value.dropActions = [.init(.zip, enabled: false), interactive, preset]
    let updated = try String(contentsOf: export, encoding: .utf8)
    #expect(updated == "rename:{name} {n}|\tRename\n")
    #expect(DropActionRequest.enabledAction(matching: "Rename", in: store.value.dropActions) == preset)
    #expect(DropActionRequest.enabledAction(matching: interactive.id, in: store.value.dropActions)?.unattendedIssue
            == "Choose a Rename preset with a pattern for unattended actions.")
}

@Test(arguments: [true, false]) @MainActor func publicFileActionURLsDoNothing(apiEnabled: Bool) throws {
    let service = ActivityAPIService()
    service.enabled = apiEnabled
    var captured: [Result<DropActionRequest, DropActionRequest.ParseError>] = []
    service.dropActionHandler = { captured.append($0) }
    service.handle(try #require(URL(string: "notchisland://shelf/add?path=/tmp/One")))
    service.handle(try #require(URL(string: "notchisland://action/run?id=trash&path=/tmp/Two")))
    service.handle(try #require(URL(string: "notchisland://cli/request?token=\(UUID())&path=/tmp/Two")))
    service.handle(try #require(URL(string: "notchisland://cli/request?token=\(UUID())")))
    #expect(captured.isEmpty)
}

@Test @MainActor func privateCLIRequestsAreConsumedOnce() throws {
    let files = FileManager.default
    let inbox = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try files.createDirectory(at: inbox, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
    defer { try? files.removeItem(at: inbox) }
    let service = ActivityAPIService(requestDirectory: inbox)
    service.enabled = false
    var captured: [Result<DropActionRequest, DropActionRequest.ParseError>] = []
    service.dropActionHandler = { captured.append($0) }

    func send(_ payload: String, permissions: Int = 0o600, symlink: Bool = false, stale: Bool = false) throws {
        let token = UUID().uuidString
        let request = inbox.appendingPathComponent(token)
        if symlink {
            let target = request.appendingPathExtension("target")
            try Data(payload.utf8).write(to: target)
            try files.setAttributes([.posixPermissions: permissions], ofItemAtPath: target.path)
            try files.createSymbolicLink(at: request, withDestinationURL: target)
        } else {
            try Data(payload.utf8).write(to: request)
            try files.setAttributes([.posixPermissions: permissions,
                                     .modificationDate: Date.now.addingTimeInterval(stale ? -120 : 0)],
                                    ofItemAtPath: request.path)
        }
        let wake = try #require(URL(string: "notchisland://cli/request?token=\(token)"))
        service.handle(wake)
        service.handle(wake)
    }

    try send("notchisland://shelf/add?path=/tmp/One")
    try send("notchisland://action/run?id=zip&path=/tmp/Two")
    try send("notchisland://action/run?id=zip&path=relative")
    try send("notchisland://action/run?id=trash&path=/tmp/Two", permissions: 0o644)
    try send("notchisland://action/run?id=trash&path=/tmp/Two", symlink: true)
    try send("notchisland://action/run?id=trash&path=/tmp/Two", stale: true)
    try files.setAttributes([.posixPermissions: 0o755], ofItemAtPath: inbox.path)
    try send("notchisland://action/run?id=trash&path=/tmp/Two")
    #expect(captured.count == 3)
    #expect(try captured[0].get() == .shelfAdd([URL(fileURLWithPath: "/tmp/One")]))
    #expect(try captured[1].get() == .run(id: "zip", paths: [URL(fileURLWithPath: "/tmp/Two")]))
    #expect(captured[2] == .failure(.invalidPath))
}
