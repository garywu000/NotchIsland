import Darwin
import Foundation

public enum HookStatus: Equatable, Sendable {
    case notInstalled, needsUpdate, installed, conflict(String), error(String)
}

/// Connects Claude Code and Codex to the island through their native JSON command hooks.
///
/// Safety rules (M8 review): the hook helper lives in an app-owned folder and is verified byte for
/// byte before any settings file is touched; symlinked settings are refused rather than replaced;
/// every change is preceded by a real byte copy backup; the file is re-read right before the atomic
/// replace so a concurrent save is never silently overwritten; and uninstall recognises our entries by
/// command, using a small install record (not the newest backup) to know which containers we created.
@MainActor
public struct AgentHookInstaller {
    public enum Agent: String, Sendable, CaseIterable { case claude, codex }

    private let homeDirectory: URL
    private let helperSource: URL?
    private let fm = FileManager.default

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
                cliSource: URL? = Bundle.main.resourceURL?.appendingPathComponent("notchisland")) {
        self.homeDirectory = homeDirectory
        self.helperSource = cliSource
    }

    // MARK: Locations

    var helper: URL {
        homeDirectory.appendingPathComponent("Library/Application Support/NotchIsland/bin/notchisland-hook")
    }
    private var record: URL {
        homeDirectory.appendingPathComponent("Library/Application Support/NotchIsland/hook-install.json")
    }
    private func settingsFile(_ agent: Agent) -> URL {
        switch agent {
        case .claude: homeDirectory.appendingPathComponent(".claude/settings.json")
        case .codex: homeDirectory.appendingPathComponent(".codex/hooks.json")
        }
    }
    private var legacyCodexConfig: URL { homeDirectory.appendingPathComponent(".codex/config.toml") }
    private var legacyCLI: URL { homeDirectory.appendingPathComponent(".local/bin/notchisland") }

    private static func events(_ agent: Agent) -> [String] {
        switch agent {
        case .claude: ["UserPromptSubmit", "PreToolUse", "Notification", "Stop", "SessionEnd"]
        case .codex: ["UserPromptSubmit", "PermissionRequest", "PostToolUse", "Stop", "Interrupt", "SessionEnd"]
        }
    }

    private static func shellQuoted(_ path: String) -> String {
        "\"" + path.reduce(into: "") { out, c in
            if "\\`$\"".contains(c) { out.append("\\") }
            out.append(c)
        } + "\""
    }

    private func command(_ agent: Agent) -> String { "\(Self.shellQuoted(helper.path)) hook \(agent.rawValue)" }
    private func legacyCommand(_ agent: Agent) -> String { "\(Self.shellQuoted(legacyCLI.path)) hook \(agent.rawValue)" }

    // MARK: Public API

    public func claudeStatus() -> HookStatus { run(.claude, .status) }
    @discardableResult public func installClaude() -> HookStatus { run(.claude, .install) }
    @discardableResult public func uninstallClaude() -> HookStatus { run(.claude, .uninstall) }
    public func codexStatus() -> HookStatus { run(.codex, .status) }
    @discardableResult public func installCodex() -> HookStatus { run(.codex, .install) }
    @discardableResult public func uninstallCodex() -> HookStatus { run(.codex, .uninstall) }

    // MARK: Implementation

    private enum Operation { case status, install, uninstall }
    private typealias Object = [String: Any]

    enum InstallError: LocalizedError {
        case symlink(String), corrupt(String), changedDuringEdit(String), helperMissing, helperMismatch
        var errorDescription: String? {
            switch self {
            case let .symlink(name): "\(name) is a symbolic link. Add the hook manually."
            case let .corrupt(name): "\(name) is not valid JSON. Nothing was changed."
            case let .changedDuringEdit(name): "\(name) changed while connecting. Try again."
            case .helperMissing: "NotchIsland's hook helper is missing from the app."
            case .helperMismatch: "The hook helper could not be verified."
            }
        }
    }

    private func run(_ agent: Agent, _ operation: Operation) -> HookStatus {
        let file = settingsFile(agent)
        if isSymlink(file) {
            return operation == .status ? .conflict("\(file.lastPathComponent) is a symbolic link")
                                        : .error(InstallError.symlink(file.lastPathComponent).localizedDescription)
        }
        do {
            if operation == .install { try installHelper() }
            // Re-run the whole edit once if another app saved the file between our read and write.
            for attempt in 0..<2 {
                let old = try read(file)
                let (status, newData, createdEvents) = try edit(agent, operation, old)
                guard let newData else {
                    if operation == .uninstall {
                        try updateRecord(agent, created: [], clear: true)   // hooks already gone: forget ownership
                        if agent == .codex { try removeLegacyCodexNotify() }
                    }
                    return status
                }
                do {
                    try write(newData, to: file, replacing: old)
                    try updateRecord(agent, created: createdEvents, clear: operation == .uninstall)
                    if operation == .uninstall, agent == .codex { try removeLegacyCodexNotify() }
                    return status
                } catch InstallError.changedDuringEdit(_) where attempt == 0 {
                    continue
                }
            }
            throw InstallError.changedDuringEdit(file.lastPathComponent)
        } catch {
            return .error(error.localizedDescription)
        }
    }

    /// Pure edit of the settings JSON. Returns nil data when nothing needs to change.
    private func edit(_ agent: Agent, _ operation: Operation, _ old: Data?) throws -> (HookStatus, Data?, [String]) {
        let name = settingsFile(agent).lastPathComponent
        var root: Object = [:]
        if let old, !old.isEmpty {
            guard let parsed = try? JSONSerialization.jsonObject(with: old) as? Object else { throw InstallError.corrupt(name) }
            root = parsed
        }
        guard root["hooks"] == nil || root["hooks"] is Object else { throw InstallError.corrupt(name) }
        var hooks = root["hooks"] as? Object ?? [:]
        let ours: (Object) -> Bool = { entry in
            guard entry["type"] as? String == "command", let c = entry["command"] as? String else { return false }
            return c == command(agent) || c == legacyCommand(agent)
        }
        let createdByUs = Set(installRecord()[agent.rawValue] ?? [])
        let events = Self.events(agent)
        let obsolete = agent == .codex ? ["PreToolUse"] : []
        let background = agent == .claude
        var installedCount = 0, current = 0
        var changed = false
        var created: [String] = []

        for event in events + obsolete {
            guard hooks[event] == nil || hooks[event] is [Object] else { throw InstallError.corrupt(name) }
            var groups = hooks[event] as? [Object] ?? []
            let entries = groups.flatMap { $0["hooks"] as? [Object] ?? [] }
            if entries.contains(where: ours) { installedCount += 1 }
            let isObsolete = obsolete.contains(event)
            let upToDate = !isObsolete && entries.contains {
                ours($0) && $0["command"] as? String == command(agent)
                    && ($0["async"] as? Bool ?? false) == background
            }
            if upToDate { current += 1 }

            if isObsolete && operation == .install {
                guard entries.contains(where: ours) else { continue }
                groups = removing(ours, from: groups)
                hooks[event] = groups.isEmpty && createdByUs.contains(event) ? nil : groups
                changed = true
                continue
            }
            switch operation {
            case .status: break
            case .install:
                guard !upToDate else { continue }
                if hooks[event] == nil { created.append(event) }
                groups = removing(ours, from: groups)
                groups.append(["hooks": [["type": "command", "command": command(agent), "async": background, "timeout": 10]]])
                hooks[event] = groups
                changed = true
            case .uninstall:
                guard entries.contains(where: ours) else { continue }
                groups = removing(ours, from: groups)
                hooks[event] = groups.isEmpty && createdByUs.contains(event) ? nil : groups
                changed = true
            }
        }

        switch operation {
        case .status:
            guard installedCount > 0 else { return (.notInstalled, nil, []) }
            let helperCurrent = agent == .claude || (helperSource.flatMap { try? Data(contentsOf: $0) }.map { bytes in
                !isSymlink(helper) && (try? Data(contentsOf: helper)) == bytes && fm.isExecutableFile(atPath: helper.path)
            } ?? false)
            return (current == events.count && installedCount == current && helperCurrent ? .installed : .needsUpdate, nil, [])
        case .install:
            guard changed else { return (.installed, nil, []) }
        case .uninstall:
            guard changed else { return (.notInstalled, nil, []) }
        }
        root["hooks"] = hooks.isEmpty && operation == .uninstall && createdByUs.contains("hooks") ? nil : hooks
        if operation == .install && (old == nil || (try? JSONSerialization.jsonObject(with: old ?? Data()) as? Object)?["hooks"] == nil) {
            created.append("hooks")
        }
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return (operation == .install ? .installed : .notInstalled, data, created)
    }

    private func removing(_ ours: (Object) -> Bool, from groups: [Object]) -> [Object] {
        groups.compactMap { group in
            guard let entries = group["hooks"] as? [Object], entries.contains(where: ours) else { return group }
            let remaining = entries.filter { !ours($0) }
            if remaining.isEmpty { return nil }
            var updated = group
            updated["hooks"] = remaining
            return updated
        }
    }

    // MARK: Install record (which containers the first install created; survives repairs)

    private func installRecord() -> [String: [String]] {
        guard let data = try? Data(contentsOf: record),
              let value = try? JSONDecoder().decode([String: [String]].self, from: data) else { return [:] }
        return value
    }

    /// An unreadable record would otherwise be replaced and lose the other agent's entries.
    private func recordIsReadable() -> Bool {
        guard let data = try? Data(contentsOf: record) else { return !fm.fileExists(atPath: record.path) }
        return (try? JSONDecoder().decode([String: [String]].self, from: data)) != nil
    }

    private func updateRecord(_ agent: Agent, created: [String], clear: Bool) throws {
        guard recordIsReadable() else { return }   // keep the user-visible state; never clobber
        var value = installRecord()
        if clear { value[agent.rawValue] = nil }
        else { value[agent.rawValue] = Array(Set(value[agent.rawValue] ?? []).union(created)).sorted() }
        try fm.createDirectory(at: record.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(value).write(to: record, options: .atomic)
    }

    // MARK: Helper

    /// Copies the bundled helper into an app-owned folder and verifies it byte for byte.
    private func installHelper() throws {
        guard let helperSource, let bytes = try? Data(contentsOf: helperSource) else { throw InstallError.helperMissing }
        try fm.createDirectory(at: helper.deletingLastPathComponent(), withIntermediateDirectories: true,
                               attributes: [.posixPermissions: 0o700])
        if (try? Data(contentsOf: helper)) != bytes || isSymlink(helper) {
            try? fm.removeItem(at: helper)
            try bytes.write(to: helper, options: [.atomic])
        }
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: helper.path)
        guard !isSymlink(helper), (try? Data(contentsOf: helper)) == bytes else { throw InstallError.helperMismatch }
    }

    // MARK: Legacy Codex notify (installed by an earlier M8 build) — removed, never added.

    private static let legacyMarker = "# NotchIsland agent hook"

    private func removeLegacyCodexNotify() throws {
        guard !isSymlink(legacyCodexConfig), let old = try read(legacyCodexConfig),
              let text = String(data: old, encoding: .utf8) else { return }
        // Only the exact two lines an earlier build wrote (marker + notify with our CLI path) are removed.
        guard let quoted = try? String(decoding: JSONEncoder().encode(legacyCLI.path), as: UTF8.self)
            .replacingOccurrences(of: "\\/", with: "/") else { return }
        let ownLine = "notify = [\(quoted), \"hook\", \"codex\"]"
        var lines = text.components(separatedBy: "\n")
        guard let index = lines.indices.first(where: { i in
                  i + 1 < lines.count
                  && lines[i].trimmingCharacters(in: .whitespacesAndNewlines) == Self.legacyMarker
                  && lines[i + 1].trimmingCharacters(in: .whitespacesAndNewlines) == ownLine
              }) else { return }
        lines.removeSubrange(index...(index + 1))
        try write(Data(lines.joined(separator: "\n").utf8), to: legacyCodexConfig, replacing: old)
    }

    // MARK: File primitives

    private func isSymlink(_ url: URL) -> Bool {
        (try? fm.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType) == .typeSymbolicLink
    }

    private func read(_ file: URL) throws -> Data? {
        do { return try Data(contentsOf: file) }
        catch let error as CocoaError where error.code == .fileReadNoSuchFile { return nil }
    }

    /// Backs up the exact current bytes, then replaces atomically only if the file still matches `old`.
    private func write(_ data: Data, to file: URL, replacing old: Data?) throws {
        let directory = file.deletingLastPathComponent()
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let fd = Darwin.open(directory.path, O_RDONLY)
        guard fd >= 0 else { throw POSIXError(.EACCES) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw POSIXError(.EBUSY) }
        guard !isSymlink(file) else { throw InstallError.symlink(file.lastPathComponent) }
        guard try read(file) == old else { throw InstallError.changedDuringEdit(file.lastPathComponent) }
        if let old {
            let stamp = Date.now.ISO8601Format(.iso8601.year().month().day().time(includingFractionalSeconds: true))
            let backup = directory.appendingPathComponent("\(file.lastPathComponent).notchisland-backup-\(stamp)-\(UUID().uuidString.prefix(8))")
            try old.write(to: backup, options: .withoutOverwriting)
        }
        // Last look right before the rename keeps the window for a lost concurrent save to a minimum.
        guard try read(file) == old else { throw InstallError.changedDuringEdit(file.lastPathComponent) }
        try data.write(to: file, options: .atomic)
    }
}
