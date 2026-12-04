import Foundation
import Testing
@testable import NotchIslandApp

@Test func meetingLabelCountsDownThenShowsTimeLeft() {
    let start = Date(timeIntervalSinceReferenceDate: 50_000), end = start.addingTimeInterval(3_600)
    #expect(ActivityFormat.meetingCompact(start: start, end: end, now: start.addingTimeInterval(-1_500), narrow: false) == "in 25m")
    #expect(ActivityFormat.meetingCompact(start: start, end: end, now: start.addingTimeInterval(60), narrow: false) == "Now")
    #expect(ActivityFormat.meetingCompact(start: start, end: end, now: start.addingTimeInterval(1_800), narrow: false) == "30m left")
    #expect(ActivityFormat.meetingCompact(start: start, end: end, now: start.addingTimeInterval(1_800), narrow: true) == "30m")
}
