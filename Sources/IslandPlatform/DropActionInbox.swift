import Darwin
import Foundation
import IslandCore

/// The URL carries only a one-use address. All action data comes from the user's private inbox.
struct DropActionInbox {
    static let directory = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/NotchIsland/.cli-requests", isDirectory: true)
    let directory: URL

    func take(_ wakeURL: URL) -> Result<DropActionRequest, DropActionRequest.ParseError>? {
        guard let route = URLComponents(url: wakeURL, resolvingAgainstBaseURL: false),
              route.scheme == "notchisland", route.host == "cli", route.path == "/request",
              route.user == nil, route.password == nil, route.port == nil, route.fragment == nil,
              let query = route.queryItems, query.count == 1, query[0].name == "token",
              let value = query[0].value, let token = UUID(uuidString: value), value == token.uuidString else { return nil }

        let inbox = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard inbox >= 0 else { return nil }
        defer { close(inbox) }
        var info = stat()
        guard fstat(inbox, &info) == 0, info.st_uid == getuid(), info.st_mode & 0o777 == 0o700 else { return nil }
        let descriptor = openat(inbox, value, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        let limit = 1_048_576
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_uid == getuid(),
              info.st_mode & 0o777 == 0o600, info.st_nlink == 1,
              unlinkat(inbox, value, 0) == 0,
              info.st_size <= limit, abs(Date().timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec)) <= 60,
              let data = try? file.read(upToCount: limit + 1), data.count == info.st_size,
              let raw = String(data: data, encoding: .utf8), let request = URL(string: raw) else { return nil }
        return DropActionRequest.parse(request)
    }
}
