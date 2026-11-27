import Darwin
import Foundation
import XCTest
@testable import IslandPlatform

final class CalendarLinkServerTests: XCTestCase {
    /// An invite may put a redirect in its URL field. Select the meeting in the notes
    /// without contacting the redirect server, even when it is listening locally.
    func testJoinURLDoesNotContactRedirectServer() throws {
        let server = socket(AF_INET, SOCK_STREAM, 0)
        guard server >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(server) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var size = socklen_t(address.sin_len)
        try withUnsafeMutablePointer(to: &address) { pointer in
            try pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                guard Darwin.bind(server, address, size) == 0, listen(server, 1) == 0 else {
                    if errno == EPERM || errno == EACCES { throw XCTSkip("Sandbox denied a loopback listener") }
                    throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                }
                XCTAssertEqual(getsockname(server, address, &size), 0)
            }
        }
        let meeting = "https://zoom.us/j/123"
        let redirect = URL(string: "https://127.0.0.1:\(UInt16(bigEndian: address.sin_port))/?next=\(meeting)")
        XCTAssertEqual(CalendarService.joinURL(url: redirect, location: nil, notes: meeting)?.absoluteString, meeting)
        var descriptor = pollfd(fd: server, events: Int16(POLLIN), revents: 0)
        XCTAssertEqual(poll(&descriptor, 1, 0), 0)
    }
}
