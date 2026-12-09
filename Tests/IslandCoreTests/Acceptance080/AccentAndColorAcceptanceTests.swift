import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance 0.8.0 — IslandAccent & RGB")
struct AccentAndColorAcceptanceTests {

    private func expectApprox(
        _ actual: Double,
        _ expected: Double,
        tolerance: Double = 1e-9,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        #expect(abs(actual - expected) <= tolerance, sourceLocation: sourceLocation)
    }

    private func expectHueApprox(
        _ actual: Double,
        _ expected: Double,
        tolerance: Double = 1e-9,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let diff = abs(actual - expected)
        #expect(min(diff, 1.0 - diff) <= tolerance, sourceLocation: sourceLocation)
    }

    private func expectRGBApprox(
        _ actual: RGB,
        _ expected: RGB,
        tolerance: Double = 1e-9,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        expectApprox(actual.r, expected.r, tolerance: tolerance, sourceLocation: sourceLocation)
        expectApprox(actual.g, expected.g, tolerance: tolerance, sourceLocation: sourceLocation)
        expectApprox(actual.b, expected.b, tolerance: tolerance, sourceLocation: sourceLocation)
    }

    // MARK: - IslandAccent Catalog & Metadata

    @Test func fixedAndDynamicCaseListsOrderRawValuesAndPartitionAllCases() {
        #expect(IslandAccent.fixed == [.white, .blue, .purple, .pink, .orange, .yellow, .green, .teal])
        #expect(IslandAccent.dynamic == [.wallpaper, .music, .system, .custom])
        #expect(IslandAccent.fixed + IslandAccent.dynamic == Array(IslandAccent.allCases))

        let expectedRawValues = [
            "white", "blue", "purple", "pink", "orange", "yellow", "green", "teal",
            "wallpaper", "music", "system", "custom",
        ]
        #expect(IslandAccent.allCases.map(\.rawValue) == expectedRawValues)
        #expect(IslandAccent(rawValue: "unknown") == nil)
        #expect(IslandAccent(rawValue: "") == nil)
    }

    @Test func rgbNilForWhiteAndDynamicAndDistinctInGamutForChromaticFixed() throws {
        #expect(IslandAccent.white.rgb == nil)
        for dynamic in IslandAccent.dynamic {
            #expect(dynamic.rgb == nil)
        }

        let chromaticFixed = IslandAccent.fixed.filter { $0 != .white }
        #expect(chromaticFixed.count == 7)

        var seen: Set<RGB> = []
        for accent in chromaticFixed {
            let rgb = try #require(accent.rgb)
            #expect(rgb.r >= 0 && rgb.r <= 1)
            #expect(rgb.g >= 0 && rgb.g <= 1)
            #expect(rgb.b >= 0 && rgb.b <= 1)
            #expect(max(rgb.r, rgb.g, rgb.b) > 0)
            seen.insert(rgb)
        }
        #expect(seen.count == chromaticFixed.count)
    }

    @Test func titleNonEmptyForAllAndDetailNonNilForWhiteAndDynamic() {
        for accent in IslandAccent.allCases {
            #expect(!accent.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }

        let detailRequired: [IslandAccent] = [.white] + IslandAccent.dynamic
        for accent in detailRequired {
            let detail = accent.detail
            #expect(detail != nil)
            #expect(!(detail?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true))
        }
    }

    // MARK: - AccentSources & IslandAccent.resolved(_:)

    @Test func accentSourcesDefaultsAllFieldsToNil() {
        let empty = AccentSources()
        #expect(empty.wallpaper == nil)
        #expect(empty.music == nil)
        #expect(empty.system == nil)
        #expect(empty.custom == nil)
    }

    @Test func resolvedFixedAccentsReturnRGBAndIgnoreSources() {
        let populated = AccentSources(
            wallpaper: RGB(r: 0.9, g: 0.2, b: 0.1),
            music: RGB(r: 0.1, g: 0.8, b: 0.2),
            system: RGB(r: 0.2, g: 0.4, b: 0.9),
            custom: RGB(r: 0.9, g: 0.8, b: 0.1)
        )
        let empty = AccentSources()

        #expect(IslandAccent.white.resolved(empty) == nil)
        #expect(IslandAccent.white.resolved(populated) == nil)

        for accent in IslandAccent.fixed where accent != .white {
            #expect(accent.resolved(empty) == accent.rgb)
            #expect(accent.resolved(populated) == accent.rgb)
            #expect(accent.resolved(populated) != nil)
        }
    }

    @Test func resolvedDynamicAccentsRouteToTheirOwnSourceAndTransform() throws {
        let wallpaperColor = RGB(h: 0.15, s: 0.3, b: 0.5)
        let musicColor = RGB(h: 0.6, s: 0.95, b: 0.4)
        let darkSystemColor = RGB(h: 0.72, s: 0.8, b: 0.3)
        let brightCustomColor = RGB(h: 0.05, s: 0.7, b: 0.85)
        let darkCustomColor = RGB(h: 0.35, s: 0.5, b: 0.2)

        let full = AccentSources(
            wallpaper: wallpaperColor,
            music: musicColor,
            system: darkSystemColor,
            custom: brightCustomColor
        )

        #expect(IslandAccent.wallpaper.resolved(full) == wallpaperColor.vibrant)
        #expect(IslandAccent.music.resolved(full) == musicColor.vibrant)
        #expect(IslandAccent.system.resolved(full) == darkSystemColor.visibleOnBlack)
        #expect(IslandAccent.custom.resolved(full) == brightCustomColor.visibleOnBlack)
        #expect(IslandAccent.custom.resolved(AccentSources(custom: darkCustomColor)) == darkCustomColor.visibleOnBlack)

        // Missing own source returns nil even when every other source is populated
        #expect(IslandAccent.wallpaper.resolved(AccentSources(music: musicColor, system: darkSystemColor, custom: brightCustomColor)) == nil)
        #expect(IslandAccent.music.resolved(AccentSources(wallpaper: wallpaperColor, system: darkSystemColor, custom: brightCustomColor)) == nil)
        #expect(IslandAccent.system.resolved(AccentSources(wallpaper: wallpaperColor, music: musicColor, custom: brightCustomColor)) == nil)
        #expect(IslandAccent.custom.resolved(AccentSources(wallpaper: wallpaperColor, music: musicColor, system: darkSystemColor)) == nil)

        // Wallpaper and music return nil for desaturated or too-dark sources (vibrant == nil)
        let grey = RGB(r: 0.5, g: 0.5, b: 0.5)
        let tooDark = RGB(r: 0.05, g: 0.0, b: 0.0)
        #expect(IslandAccent.wallpaper.resolved(AccentSources(wallpaper: grey)) == nil)
        #expect(IslandAccent.wallpaper.resolved(AccentSources(wallpaper: tooDark)) == nil)
        #expect(IslandAccent.music.resolved(AccentSources(music: grey)) == nil)
        #expect(IslandAccent.music.resolved(AccentSources(music: tooDark)) == nil)

        // System and custom still resolve dark/grey/black sources via visibleOnBlack
        let resolvedDarkSystem = try #require(IslandAccent.system.resolved(AccentSources(system: RGB(r: 0, g: 0, b: 0))))
        expectRGBApprox(resolvedDarkSystem, RGB(r: 0.6, g: 0.6, b: 0.6))
        let resolvedDarkCustom = try #require(IslandAccent.custom.resolved(AccentSources(custom: RGB(r: 0.1, g: 0.1, b: 0.1))))
        expectRGBApprox(resolvedDarkCustom, RGB(r: 0.6, g: 0.6, b: 0.6))
    }

    // MARK: - RGB.hsb & RGB(h:s:b:)

    @Test func hsbMatchesKnownPrimarySecondaryAndAchromaticColors() {
        let cases: [(RGB, h: Double?, s: Double, b: Double)] = [
            (RGB(r: 1, g: 0, b: 0), 0.0, 1.0, 1.0),
            (RGB(r: 1, g: 1, b: 0), 1.0 / 6.0, 1.0, 1.0),
            (RGB(r: 0, g: 1, b: 0), 2.0 / 6.0, 1.0, 1.0),
            (RGB(r: 0, g: 1, b: 1), 3.0 / 6.0, 1.0, 1.0),
            (RGB(r: 0, g: 0, b: 1), 4.0 / 6.0, 1.0, 1.0),
            (RGB(r: 1, g: 0, b: 1), 5.0 / 6.0, 1.0, 1.0),
            (RGB(r: 0, g: 0, b: 0), nil, 0.0, 0.0),
            (RGB(r: 1, g: 1, b: 1), nil, 0.0, 1.0),
            (RGB(r: 0.5, g: 0.5, b: 0.5), nil, 0.0, 0.5),
        ]

        for (color, expectedH, expectedS, expectedB) in cases {
            let (h, s, b) = color.hsb
            #expect(h >= 0 && h < 1)
            #expect(s >= 0 && s <= 1)
            #expect(b >= 0 && b <= 1)
            if let expectedH {
                expectHueApprox(h, expectedH)
            }
            expectApprox(s, expectedS)
            expectApprox(b, expectedB)
        }

        // Negative delta wraparound sector (r > b > g) must yield h in [0, 1), near 1
        let nearRed = RGB(r: 1.0, g: 0.0, b: 0.01)
        let (h, s, b) = nearRed.hsb
        #expect(h >= 0 && h < 1)
        #expect(h > 0.99)
        expectApprox(s, 1.0)
        expectApprox(b, 1.0)
    }

    @Test func rgbAndHsbRoundTripWithin1e9ForInGamutGrid() {
        let steps = [0.0, 0.08, 0.25, 0.5, 0.75, 0.99, 1.0]
        for r in steps {
            for g in steps {
                for b in steps {
                    let original = RGB(r: r, g: g, b: b)
                    let (h, s, bri) = original.hsb
                    #expect(h >= 0 && h < 1)
                    #expect(s >= 0 && s <= 1)
                    #expect(bri >= 0 && bri <= 1)

                    let reconstructed = RGB(h: h, s: s, b: bri)
                    expectRGBApprox(reconstructed, original, tolerance: 1e-9)
                }
            }
        }

        // Default customAccent round-trip
        let coral = RGB(r: 1, g: 0.42, b: 0.3)
        let (ch, cs, cb) = coral.hsb
        expectRGBApprox(RGB(h: ch, s: cs, b: cb), coral, tolerance: 1e-9)

        // HSB -> RGB -> HSB round-trip across all 6 hue sectors
        let hues = [0.0, 0.05, 1.0 / 6.0, 0.25, 1.0 / 3.0, 0.45, 0.5, 0.6, 2.0 / 3.0, 0.75, 5.0 / 6.0, 0.95]
        for h in hues {
            for s in [0.15, 0.5, 0.85, 1.0] {
                for bri in [0.1, 0.6, 1.0] {
                    let rgb = RGB(h: h, s: s, b: bri)
                    let (rh, rs, rb) = rgb.hsb
                    expectHueApprox(rh, h, tolerance: 1e-9)
                    expectApprox(rs, s, tolerance: 1e-9)
                    expectApprox(rb, bri, tolerance: 1e-9)
                }
            }
        }
    }

    // MARK: - RGB.vibrant

    @Test func vibrantReturnsNilBelowSaturationOrBrightnessThresholds() {
        #expect(RGB(r: 0, g: 0, b: 0).vibrant == nil)
        #expect(RGB(r: 1, g: 1, b: 1).vibrant == nil)
        #expect(RGB(r: 0.5, g: 0.5, b: 0.5).vibrant == nil)
        #expect(RGB(h: 0.4, s: 0.119, b: 1.0).vibrant == nil)
        #expect(RGB(h: 0.4, s: 1.0, b: 0.079).vibrant == nil)
        #expect(RGB(h: 0.4, s: 0.11, b: 0.07).vibrant == nil)
        #expect(RGB(r: 0.079, g: 0, b: 0).vibrant == nil)
        #expect(RGB(r: 1.0, g: 0.881, b: 0.881).vibrant == nil)
    }

    @Test func vibrantClampsSaturationAndBrightnessPreservingHueAndIsIdempotent() throws {
        // Exact brightness boundary (b == 0.08, s == 1.0) and just above both thresholds
        let atBrightEdge = try #require(RGB(r: 0.08, g: 0, b: 0).vibrant)
        let (eh, es, eb) = atBrightEdge.hsb
        expectHueApprox(eh, 0.0)
        expectApprox(es, 0.85)
        expectApprox(eb, 0.85)

        let justAboveBoth = try #require(RGB(h: 0.35, s: 0.121, b: 0.081).vibrant)
        let (jh, js, jb) = justAboveBoth.hsb
        expectHueApprox(jh, 0.35)
        expectApprox(js, 0.5)
        expectApprox(jb, 0.85)

        let cases: [(input: (h: Double, s: Double, b: Double), expected: (s: Double, b: Double))] = [
            // Low s, mid-high b -> s raised to 0.5, b preserved
            ((0.2, 0.2, 0.9), (0.5, 0.9)),
            // In-range s and b -> both preserved
            ((0.55, 0.68, 0.92), (0.68, 0.92)),
            // High s, high b -> s capped at 0.85, b preserved
            ((0.1, 1.0, 0.96), (0.85, 0.96)),
            // In-range s, low b -> s preserved, b raised to 0.85
            ((0.75, 0.7, 0.2), (0.7, 0.85)),
            // High s, max b -> s capped at 0.85, b stays 1.0
            ((0.88, 1.0, 1.0), (0.85, 1.0)),
            // Low s, low b -> clamped to (0.5, 0.85)
            ((0.02, 0.15, 0.1), (0.5, 0.85)),
        ]

        for entry in cases {
            let color = RGB(h: entry.input.h, s: entry.input.s, b: entry.input.b)
            let result = try #require(color.vibrant)
            let (rh, rs, rb) = result.hsb
            expectHueApprox(rh, entry.input.h)
            expectApprox(rs, entry.expected.s)
            expectApprox(rb, entry.expected.b)

            // Idempotency
            let again = try #require(result.vibrant)
            expectRGBApprox(again, result)
        }
    }

    // MARK: - RGB.visibleOnBlack

    @Test func visibleOnBlackLeavesBrightColorsUnchangedAndLiftsDarkColorsTo06() {
        // Exact boundary b == 0.6 and brighter colours stay unchanged
        let atBoundary = RGB(r: 0.6, g: 0, b: 0)
        #expect(atBoundary.visibleOnBlack == atBoundary)

        let brightChromatic = RGB(h: 0.42, s: 0.75, b: 0.85)
        #expect(brightChromatic.visibleOnBlack == brightChromatic)

        let white = RGB(r: 1, g: 1, b: 1)
        #expect(white.visibleOnBlack == white)

        // Dark chromatic colours keep hue and saturation with brightness 0.6
        for (h, s, b) in [(0.0, 1.0, 0.59), (0.33, 0.8, 0.25), (0.72, 0.4, 0.05)] {
            let dark = RGB(h: h, s: s, b: b)
            let lifted = dark.visibleOnBlack
            let (lh, ls, lb) = lifted.hsb
            expectHueApprox(lh, h)
            expectApprox(ls, s)
            expectApprox(lb, 0.6)

            // Idempotency
            expectRGBApprox(lifted.visibleOnBlack, lifted)
        }

        // Pure black and dark neutral grey lift to neutral 0.6 grey
        expectRGBApprox(RGB(r: 0, g: 0, b: 0).visibleOnBlack, RGB(r: 0.6, g: 0.6, b: 0.6))
        expectRGBApprox(RGB(r: 0.2, g: 0.2, b: 0.2).visibleOnBlack, RGB(r: 0.6, g: 0.6, b: 0.6))
    }

    // MARK: - Concurrency

    @Test func accentResolutionAndColorHelpersAreSafeUnderConcurrentAccess() async {
        let accents = IslandAccent.allCases
        let ok = await withTaskGroup(of: Bool.self) { group in
            for i in 0..<24 {
                let accent = accents[i % accents.count]
                let hue = Double(i % 12) / 12.0
                group.addTask {
                    let src = RGB(h: hue, s: 0.7, b: 0.3)
                    let sources = AccentSources(wallpaper: src, music: src, system: src, custom: src)
                    let resolved = accent.resolved(sources)
                    if accent == .white {
                        return resolved == nil
                    }
                    guard let rgb = resolved else { return false }
                    let (h, s, b) = rgb.hsb
                    return h >= 0 && h < 1 && s >= 0 && s <= 1 && b >= 0 && b <= 1
                }
            }
            var allPassed = true
            for await passed in group {
                allPassed = allPassed && passed
            }
            return allPassed
        }
        #expect(ok)
    }
}
