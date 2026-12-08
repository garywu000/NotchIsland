import AppKit
import IslandCore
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

@Test @MainActor func appleIntelligenceUsesAColoredRimAndClassicSiriUsesSilver() throws {
    func rimSaturation(_ style: SiriWakeAppearance) throws -> CGFloat {
        let layer = SiriGlowLayer(part: .rim, shape: Capsule(), active: true, edgeAnchored: false,
                                  reduceMotion: false, appearance: style, frozenTime: 0)
            .frame(width: 160, height: 36)
            .padding(8)
            .background(Color(white: 0.12))
        let renderer = ImageRenderer(content: layer)
        renderer.scale = 1
        renderer.isOpaque = true
        let bitmap = NSBitmapImageRep(cgImage: try #require(renderer.cgImage))
        var saturation: CGFloat = 0
        for y in [7, 8, 9, 42, 43, 44] {
            for x in 70...105 {
                let sample = try #require(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB))
                saturation = max(saturation, sample.saturationComponent)
            }
        }
        return saturation
    }
    let intelligence = try rimSaturation(.appleIntelligence)
    let classic = try rimSaturation(.classic)
    #expect(intelligence > 0.20)
    #expect(classic < 0.05)
}
