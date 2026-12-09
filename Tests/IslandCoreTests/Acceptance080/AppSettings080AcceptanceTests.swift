import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance 0.8.0 — AppSettings")
struct AppSettings080AcceptanceTests {

    private let defaultCustomAccent = RGB(r: 1, g: 0.42, b: 0.3)

    // MARK: - Defaults & RGB Codable

    @Test func defaultValuesMatchContract() {
        let settings = AppSettings()
        #expect(settings.tabOrder.isEmpty)
        #expect(settings.accent == .white)
        #expect(settings.customAccent == defaultCustomAccent)
    }

    @Test func rgbEncodesWithRGBKeysAndRoundTrips() throws {
        let color = RGB(r: 0.25, g: 0.5, b: 0.75)
        let data = try JSONEncoder().encode(color)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Double])
        #expect(Set(object.keys) == ["r", "g", "b"])
        #expect(object["r"] == 0.25)
        #expect(object["g"] == 0.5)
        #expect(object["b"] == 0.75)

        let decoded = try JSONDecoder().decode(RGB.self, from: data)
        #expect(decoded == color)

        let fromLiteral = try JSONDecoder().decode(RGB.self, from: Data(#"{"r":1,"g":0.42,"b":0.3}"#.utf8))
        #expect(fromLiteral == defaultCustomAccent)

        // Direct RGB decoding rejects missing or wrong-typed channels
        for invalid in [#"{"r":1,"g":0.5}"#, #"{"r":"1","g":0.5,"b":0.2}"#, #"[]"#, #"null"#] {
            #expect(throws: (any Error).self) {
                _ = try JSONDecoder().decode(RGB.self, from: Data(invalid.utf8))
            }
        }
    }

    // MARK: - Round-trip & Decoding Resilience

    @Test func roundTripPreservesAllAccentsTabOrderAndCustomAccentIdempotently() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for accent in IslandAccent.allCases {
            var settings = AppSettings()
            settings.tabOrder = ["menuBar", "shelf", "clipboard"]
            settings.accent = accent
            settings.customAccent = RGB(r: 0.15, g: 0.65, b: 0.9)

            let encoded = try encoder.encode(settings)
            let decoded = try decoder.decode(AppSettings.self, from: encoded)
            #expect(decoded == settings)
            #expect(decoded.tabOrder == ["menuBar", "shelf", "clipboard"])
            #expect(decoded.accent == accent)
            #expect(decoded.customAccent == RGB(r: 0.15, g: 0.65, b: 0.9))

            // Second cycle is idempotent and works through AppSettings.decode too
            let again = try AppSettings.decode(encoder.encode(decoded))
            #expect(again == settings)
        }
    }

    @Test func decodingMissingOrNullKeysUsesDefaultsWhileKeepingRestOfFile() throws {
        let fromEmpty = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(fromEmpty.tabOrder.isEmpty)
        #expect(fromEmpty.accent == .white)
        #expect(fromEmpty.customAccent == defaultCustomAccent)

        let fromOlder = try JSONDecoder().decode(
            AppSettings.self,
            from: Data(#"{"hoverDelay":0.55,"simpleLayout":true}"#.utf8)
        )
        #expect(fromOlder.hoverDelay == 0.55)
        #expect(fromOlder.simpleLayout == true)
        #expect(fromOlder.tabOrder.isEmpty)
        #expect(fromOlder.accent == .white)
        #expect(fromOlder.customAccent == defaultCustomAccent)

        let fromNulls = try JSONDecoder().decode(
            AppSettings.self,
            from: Data(#"{"hoverDelay":0.45,"tabOrder":null,"accent":null,"customAccent":null}"#.utf8)
        )
        #expect(fromNulls.hoverDelay == 0.45)
        #expect(fromNulls.tabOrder.isEmpty)
        #expect(fromNulls.accent == .white)
        #expect(fromNulls.customAccent == defaultCustomAccent)
    }

    @Test func decodingUnknownAccentFallsBackForAccentOnly() throws {
        for badAccent in ["ultraviolet", "", "BLUE", "rainbow"] {
            let json = """
            {
                "hoverDelay": 0.6,
                "tabOrder": ["shelf", "menuBar"],
                "accent": "\(badAccent)",
                "customAccent": {"r": 0.2, "g": 0.4, "b": 0.8}
            }
            """
            let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            #expect(decoded.accent == .white)
            #expect(decoded.hoverDelay == 0.6)
            #expect(decoded.tabOrder == ["shelf", "menuBar"])
            #expect(decoded.customAccent == RGB(r: 0.2, g: 0.4, b: 0.8))
        }
    }

    @Test func decodingMalformedCustomAccentFallsBackForCustomAccentOnly() throws {
        let malformedValues = [
            ##""#ff0000""##,
            #"42"#,
            #"[]"#,
            #"{}"#,
            #"{"r":1,"g":0.5}"#,
            #"{"r":"bad","g":0.5,"b":0.2}"#,
        ]
        for bad in malformedValues {
            let json = """
            {
                "hoverDelay": 0.5,
                "tabOrder": ["menuBar", "clipboard"],
                "accent": "teal",
                "customAccent": \(bad)
            }
            """
            let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            #expect(decoded.customAccent == defaultCustomAccent)
            #expect(decoded.accent == .teal)
            #expect(decoded.tabOrder == ["menuBar", "clipboard"])
            #expect(decoded.hoverDelay == 0.5)
        }
    }

    @Test func decodingMalformedTabOrderFallsBackForTabOrderOnly() throws {
        let malformedValues = [
            #""shelf""#,
            #"123"#,
            #"true"#,
            #"{}"#,
            #"[1, 2, 3]"#,
            #"["shelf", 42]"#,
        ]
        for bad in malformedValues {
            let json = """
            {
                "hoverDelay": 0.4,
                "tabOrder": \(bad),
                "accent": "wallpaper",
                "customAccent": {"r": 0.3, "g": 0.6, "b": 0.9}
            }
            """
            let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
            #expect(decoded.tabOrder.isEmpty)
            #expect(decoded.accent == .wallpaper)
            #expect(decoded.customAccent == RGB(r: 0.3, g: 0.6, b: 0.9))
            #expect(decoded.hoverDelay == 0.4)
        }
    }

    @Test func decodingAllThreeKeysMalformedSimultaneouslyStillLoadsRestOfFile() throws {
        let json = """
        {
            "version": 1,
            "hoverDelay": 0.65,
            "simpleLayout": true,
            "tabOrder": 999,
            "accent": "unknown-accent",
            "customAccent": "not-an-rgb"
        }
        """
        let decoded = try AppSettings.decode(Data(json.utf8))
        #expect(decoded.hoverDelay == 0.65)
        #expect(decoded.simpleLayout == true)
        #expect(decoded.tabOrder.isEmpty)
        #expect(decoded.accent == .white)
        #expect(decoded.customAccent == defaultCustomAccent)
    }

    // MARK: - resetLayout()

    @Test func resetLayoutResetsTabOrderButPreservesAccentAndCustomAccent() {
        var settings = AppSettings()
        settings.simpleLayout = true
        settings.simpleTopWidget = .timer
        settings.simpleBottomWidget = .battery
        settings.hiddenStandardTabs = ["clipboard"]
        settings.tabOrder = ["menuBar", "shelf", "clipboard"]
        settings.accent = .custom
        settings.customAccent = RGB(r: 0.1, g: 0.7, b: 0.95)

        settings.resetLayout()
        #expect(settings.tabOrder.isEmpty)
        #expect(settings.simpleLayout == false)
        #expect(settings.hiddenStandardTabs.isEmpty)
        #expect(settings.accent == .custom)
        #expect(settings.customAccent == RGB(r: 0.1, g: 0.7, b: 0.95))

        // Idempotent on second call and also preserves a fixed/dynamic accent
        settings.accent = .wallpaper
        settings.resetLayout()
        #expect(settings.tabOrder.isEmpty)
        #expect(settings.accent == .wallpaper)
        #expect(settings.customAccent == RGB(r: 0.1, g: 0.7, b: 0.95))
    }

    // MARK: - placeSimpleWidget(_:top:)

    @Test func placeSimpleWidgetSetsUnusedSlotSwapsWhenInOtherSlotAndIsIdempotentInSameSlot() {
        var settings = AppSettings()
        #expect(settings.simpleTopWidget == .calendar)
        #expect(settings.simpleBottomWidget == .agents)

        // Place unused widgets into top and bottom
        settings.placeSimpleWidget(.timer, top: true)
        #expect(settings.simpleTopWidget == .timer)
        #expect(settings.simpleBottomWidget == .agents)

        settings.placeSimpleWidget(.battery, top: false)
        #expect(settings.simpleTopWidget == .timer)
        #expect(settings.simpleBottomWidget == .battery)

        // Place current bottom widget into top -> swap
        settings.placeSimpleWidget(.battery, top: true)
        #expect(settings.simpleTopWidget == .battery)
        #expect(settings.simpleBottomWidget == .timer)

        // Place current top widget into bottom -> swap back
        settings.placeSimpleWidget(.battery, top: false)
        #expect(settings.simpleTopWidget == .timer)
        #expect(settings.simpleBottomWidget == .battery)

        // Placing a widget into the slot it already occupies is a no-op
        settings.placeSimpleWidget(.timer, top: true)
        #expect(settings.simpleTopWidget == .timer)
        #expect(settings.simpleBottomWidget == .battery)

        settings.placeSimpleWidget(.battery, top: false)
        #expect(settings.simpleTopWidget == .timer)
        #expect(settings.simpleBottomWidget == .battery)
    }

    @Test func placeSimpleWidgetNeverProducesDuplicateWidgetsAcrossAllCombinations() {
        let allWidgets: [SimpleWidget] = [.calendar, .agents, .timer, .battery, .system]
        var settings = AppSettings()

        for topWidget in allWidgets {
            for bottomWidget in allWidgets {
                settings.placeSimpleWidget(topWidget, top: true)
                #expect(settings.simpleTopWidget == topWidget)
                #expect(settings.simpleTopWidget != settings.simpleBottomWidget)

                settings.placeSimpleWidget(bottomWidget, top: false)
                #expect(settings.simpleBottomWidget == bottomWidget)
                #expect(settings.simpleTopWidget != settings.simpleBottomWidget)
            }
        }
    }

    // MARK: - Concurrency

    @Test func codableRoundTripWith080FieldsIsSafeUnderConcurrentAccess() async {
        let accents = IslandAccent.allCases
        let ok = await withTaskGroup(of: Bool.self) { group in
            for i in 0..<24 {
                let accent = accents[i % accents.count]
                group.addTask {
                    var settings = AppSettings()
                    settings.tabOrder = i.isMultiple(of: 2) ? ["menuBar", "shelf", "clipboard"] : ["shelf"]
                    settings.accent = accent
                    settings.customAccent = RGB(r: Double(i % 10) / 10.0, g: 0.42, b: 0.3)
                    guard let data = try? JSONEncoder().encode(settings),
                          let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
                        return false
                    }
                    return decoded == settings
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
