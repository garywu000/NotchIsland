import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance 0.7.0 — AppSettings")
struct AppSettings070AcceptanceTests {

    @Test func defaultValuesMatchContract() {
        let settings = AppSettings()
        #expect(settings.hideSystemBanners == false)
        #expect(settings.deviceBatteries == true)
    }

    @Test func decodingEmptyPartialNullAndUnknownKeyJSONUsesDefaults() throws {
        // Empty JSON object gives defaults
        let fromEmpty = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(fromEmpty.hideSystemBanners == false)
        #expect(fromEmpty.deviceBatteries == true)

        // Only hideSystemBanners present -> deviceBatteries defaults to true
        let onlyHide = try JSONDecoder().decode(
            AppSettings.self,
            from: Data(#"{"hideSystemBanners":true}"#.utf8)
        )
        #expect(onlyHide.hideSystemBanners == true)
        #expect(onlyHide.deviceBatteries == true)

        // Only deviceBatteries present -> hideSystemBanners defaults to false
        let onlyBatteries = try JSONDecoder().decode(
            AppSettings.self,
            from: Data(#"{"deviceBatteries":false}"#.utf8)
        )
        #expect(onlyBatteries.hideSystemBanners == false)
        #expect(onlyBatteries.deviceBatteries == false)

        // Explicit nulls fall back to defaults
        let explicitNulls = try JSONDecoder().decode(
            AppSettings.self,
            from: Data(#"{"hideSystemBanners":null,"deviceBatteries":null}"#.utf8)
        )
        #expect(explicitNulls.hideSystemBanners == false)
        #expect(explicitNulls.deviceBatteries == true)

        // Unknown keys are ignored without losing defaults
        let withUnknown = try JSONDecoder().decode(
            AppSettings.self,
            from: Data(#"{"unknownFutureFlag":42}"#.utf8)
        )
        #expect(withUnknown.hideSystemBanners == false)
        #expect(withUnknown.deviceBatteries == true)
    }

    @Test func roundTripPreservesAllBooleanCombinationsAndIsIdempotent() throws {
        let combinations: [(hide: Bool, batteries: Bool)] = [
            (false, true),
            (true, true),
            (false, false),
            (true, false),
        ]

        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for combo in combinations {
            var settings = AppSettings()
            settings.hideSystemBanners = combo.hide
            settings.deviceBatteries = combo.batteries

            let encoded = try encoder.encode(settings)
            let jsonObject = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            #expect(jsonObject["hideSystemBanners"] as? Bool == combo.hide)
            #expect(jsonObject["deviceBatteries"] as? Bool == combo.batteries)

            let decoded = try decoder.decode(AppSettings.self, from: encoded)
            #expect(decoded.hideSystemBanners == combo.hide)
            #expect(decoded.deviceBatteries == combo.batteries)

            // Second encode/decode cycle is idempotent
            let reencoded = try encoder.encode(decoded)
            let redecoded = try decoder.decode(AppSettings.self, from: reencoded)
            #expect(redecoded.hideSystemBanners == combo.hide)
            #expect(redecoded.deviceBatteries == combo.batteries)
        }
    }

    @Test func decodingRejectsMalformedJSONAndWrongFieldTypes() {
        let invalidPayloads = [
            "",
            "not json",
            "[]",
            #"{"hideSystemBanners":"true"}"#,
            #"{"hideSystemBanners":1}"#,
            #"{"hideSystemBanners":[]}"#,
            #"{"hideSystemBanners":{}}"#,
            #"{"deviceBatteries":"false"}"#,
            #"{"deviceBatteries":0}"#,
            #"{"deviceBatteries":[]}"#,
            #"{"deviceBatteries":{}}"#,
        ]

        let decoder = JSONDecoder()
        for payload in invalidPayloads {
            #expect(throws: (any Error).self) {
                _ = try decoder.decode(AppSettings.self, from: Data(payload.utf8))
            }
        }
    }

    @Test func codableRoundTripIsSafeUnderConcurrentAccess() async {
        let ok = await withTaskGroup(of: Bool.self) { group in
            for i in 0..<16 {
                group.addTask {
                    var settings = AppSettings()
                    let hide = i.isMultiple(of: 2)
                    let batteries = !i.isMultiple(of: 3)
                    settings.hideSystemBanners = hide
                    settings.deviceBatteries = batteries
                    guard let data = try? JSONEncoder().encode(settings),
                          let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
                        return false
                    }
                    return decoded.hideSystemBanners == hide && decoded.deviceBatteries == batteries
                }
            }

            var allPassed = true
            for await result in group {
                allPassed = allPassed && result
            }
            return allPassed
        }
        #expect(ok)
    }
}
