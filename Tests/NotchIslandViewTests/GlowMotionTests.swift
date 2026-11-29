import SwiftUI
import Testing
@testable import NotchIslandApp

@Test @MainActor func reducedMotionKeepsTheSampleRimStillThroughoutItsCycle() throws {
    func pixels(at time: Double, reduced: Bool) throws -> Data {
        let layer = SiriGlowLayer(part: .rim, shape: Capsule(), active: true, hidden: false,
                                  edgeAnchored: false, reduceMotion: reduced, frozenTime: time)
            .frame(width: 160, height: 36)
            .padding(8)
        let image = try #require(ImageRenderer(content: layer).cgImage)
        return try #require(image.dataProvider?.data) as Data
    }
    let start = try pixels(at: 0, reduced: true)
    let middle = try pixels(at: SiriGlowStyle.cycle / 2, reduced: true)
    #expect(start == middle)
    let movingStart = try pixels(at: 0, reduced: false)
    let movingMiddle = try pixels(at: SiriGlowStyle.cycle / 2, reduced: false)
    #expect(movingStart != movingMiddle)
}
