import Darwin
import Foundation

/// One running instance per executable file. During an update, the old process holds the lock on the old file
/// while the replacement can take its own lock at the same bundle path.
final class AppInstanceLock {
    enum Attempt {
        case acquired(AppInstanceLock)
        case alreadyRunning
        case unavailable
    }

    private let descriptor: Int32

    private init(descriptor: Int32) {
        self.descriptor = descriptor
    }

    deinit {
        close(descriptor)
    }

    static func acquire(for executableURL: URL?) -> Attempt {
        guard let executableURL, executableURL.isFileURL else { return .unavailable }
        return executableURL.withUnsafeFileSystemRepresentation { path in
            guard let path else { return .unavailable }
            let descriptor = open(path, O_RDONLY | O_EXLOCK | O_NONBLOCK | O_CLOEXEC)
            guard descriptor >= 0 else {
                return errno == EWOULDBLOCK ? .alreadyRunning : .unavailable
            }
            return .acquired(AppInstanceLock(descriptor: descriptor))
        }
    }
}
