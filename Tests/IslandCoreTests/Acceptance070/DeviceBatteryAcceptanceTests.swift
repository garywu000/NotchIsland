import Foundation
import Testing
@testable import IslandCore

@Suite("Acceptance 0.7.0 — DeviceBattery & Rules")
struct DeviceBattery070AcceptanceTests {

    private struct Part: Equatable {
        let label: String
        let level: Int
    }

    private func partsOf(_ battery: DeviceBattery) -> [Part] {
        battery.parts.map { Part(label: $0.label, level: $0.level) }
    }

    // MARK: - DeviceBattery Init & 1...100 Validation

    @Test func initializerValidatesRange1Through100AcrossAllLevelFields() {
        // Default nils
        let empty = DeviceBattery(id: "empty", name: "Mouse", symbol: "computermouse")
        #expect(empty.id == "empty")
        #expect(empty.name == "Mouse")
        #expect(empty.symbol == "computermouse")
        #expect(empty.level == nil)
        #expect(empty.left == nil)
        #expect(empty.right == nil)
        #expect(empty.caseLevel == nil)

        // Exact inclusive boundaries 1 and 100 are preserved
        let lowBound = DeviceBattery(
            id: "low",
            name: "AirPods",
            symbol: "airpods",
            level: 1,
            left: 1,
            right: 1,
            caseLevel: 1
        )
        #expect(lowBound.level == 1)
        #expect(lowBound.left == 1)
        #expect(lowBound.right == 1)
        #expect(lowBound.caseLevel == 1)

        let highBound = DeviceBattery(
            id: "high",
            name: "AirPods",
            symbol: "airpods",
            level: 100,
            left: 100,
            right: 100,
            caseLevel: 100
        )
        #expect(highBound.level == 100)
        #expect(highBound.left == 100)
        #expect(highBound.right == 100)
        #expect(highBound.caseLevel == 100)

        // Values outside 1...100 (including 0, negatives, >100, Int.min, Int.max) become nil
        let invalidValues = [Int.min, -100, -1, 0, 101, 200, Int.max]
        for invalid in invalidValues {
            let b = DeviceBattery(
                id: "inv-\(invalid)",
                name: "Device",
                symbol: "headphones",
                level: invalid,
                left: invalid,
                right: invalid,
                caseLevel: invalid
            )
            #expect(b.level == nil, "level \(invalid) should become nil")
            #expect(b.left == nil, "left \(invalid) should become nil")
            #expect(b.right == nil, "right \(invalid) should become nil")
            #expect(b.caseLevel == nil, "caseLevel \(invalid) should become nil")
            #expect(b.headline == nil)
            #expect(!b.hasBuds)
            #expect(!b.isLow)
            #expect(partsOf(b).isEmpty)
        }

        // Equatable reflects sanitized values (0 sanitizes to nil)
        let zeroLevel = DeviceBattery(id: "eq", name: "Mouse", symbol: "magicmouse", level: 0)
        let nilLevel = DeviceBattery(id: "eq", name: "Mouse", symbol: "magicmouse", level: nil)
        #expect(zeroLevel == nilLevel)

        // Identifiable conformance uses id
        let identifiable: any Identifiable = zeroLevel
        #expect(identifiable.id as? String == "eq")
    }

    // MARK: - headline, hasBuds, isLow

    @Test func headlineFollowsBudsThenLevelThenCaseLevelPrecedence() {
        // Both buds present -> min(left, right), taking precedence over level and caseLevel
        let bothLeftSmaller = DeviceBattery(
            id: "1", name: "AirPods", symbol: "airpods",
            level: 5, left: 40, right: 85, caseLevel: 10
        )
        #expect(bothLeftSmaller.headline == 40)
        #expect(bothLeftSmaller.hasBuds)

        let bothRightSmaller = DeviceBattery(
            id: "2", name: "AirPods", symbol: "airpods",
            level: 90, left: 85, right: 30, caseLevel: 50
        )
        #expect(bothRightSmaller.headline == 30)
        #expect(bothRightSmaller.hasBuds)

        let bothEqual = DeviceBattery(
            id: "3", name: "AirPods", symbol: "airpods",
            left: 72, right: 72
        )
        #expect(bothEqual.headline == 72)

        // Single valid bud (other nil or invalid 0) -> uses the non-nil bud
        let leftOnly = DeviceBattery(
            id: "4", name: "AirPods", symbol: "airpods",
            level: 15, left: 65, right: 0, caseLevel: 20
        )
        #expect(leftOnly.headline == 65)
        #expect(leftOnly.hasBuds)

        let rightOnly = DeviceBattery(
            id: "5", name: "AirPods", symbol: "airpods",
            level: 15, left: 101, right: 55, caseLevel: 20
        )
        #expect(rightOnly.headline == 55)
        #expect(rightOnly.hasBuds)

        // No buds, level present -> uses level over caseLevel
        let levelAndCase = DeviceBattery(
            id: "6", name: "Headset", symbol: "headphones",
            level: 80, caseLevel: 25
        )
        #expect(levelAndCase.headline == 80)
        #expect(!levelAndCase.hasBuds)

        // Case only -> falls back to caseLevel
        let caseOnly = DeviceBattery(
            id: "7", name: "AirPods", symbol: "airpods",
            caseLevel: 45
        )
        #expect(caseOnly.headline == 45)
        #expect(!caseOnly.hasBuds)

        // None -> nil
        let none = DeviceBattery(id: "8", name: "Mouse", symbol: "magicmouse")
        #expect(none.headline == nil)
        #expect(!none.hasBuds)
    }

    @Test func isLowChecksHeadlineAtOrBelow20AndFalseForNil() {
        #expect(DeviceBattery(id: "1", name: "A", symbol: "headphones", level: 1).isLow)
        #expect(DeviceBattery(id: "2", name: "A", symbol: "headphones", level: 19).isLow)
        #expect(DeviceBattery(id: "3", name: "A", symbol: "headphones", level: 20).isLow)
        #expect(!DeviceBattery(id: "4", name: "A", symbol: "headphones", level: 21).isLow)
        #expect(!DeviceBattery(id: "5", name: "A", symbol: "headphones", level: 100).isLow)
        #expect(!DeviceBattery(id: "6", name: "A", symbol: "headphones", level: nil).isLow)

        // Buds with min == 20 is low
        let oneBudLow = DeviceBattery(id: "7", name: "AirPods", symbol: "airpods", left: 20, right: 95, caseLevel: 100)
        #expect(oneBudLow.isLow)

        // Buds above 20 with low case is NOT low because headline is min(left, right)
        let onlyCaseLow = DeviceBattery(id: "8", name: "AirPods", symbol: "airpods", left: 50, right: 60, caseLevel: 10)
        #expect(!onlyCaseLow.isLow)

        // Case-only at 20 IS low
        let caseOnlyLow = DeviceBattery(id: "9", name: "AirPods", symbol: "airpods", caseLevel: 20)
        #expect(caseOnlyLow.isLow)
    }

    // MARK: - parts & accessibilityText

    @Test func partsAndAccessibilityTextCoverAllCombinations() {
        // Both buds + case (level ignored when hasBuds is true)
        let fullBuds = DeviceBattery(
            id: "1", name: "AirPods Pro", symbol: "airpods.pro",
            level: 99, left: 90, right: 85, caseLevel: 50
        )
        #expect(partsOf(fullBuds) == [
            Part(label: "L", level: 90),
            Part(label: "R", level: 85),
            Part(label: "Case", level: 50),
        ])
        #expect(fullBuds.accessibilityText == "AirPods Pro, left 90%, right 85%, case 50%")

        // Both buds, no case
        let twoBuds = DeviceBattery(
            id: "2", name: "AirPods", symbol: "airpods",
            left: 70, right: 65
        )
        #expect(partsOf(twoBuds) == [
            Part(label: "L", level: 70),
            Part(label: "R", level: 65),
        ])
        #expect(twoBuds.accessibilityText == "AirPods, left 70%, right 65%")

        // Left bud + case only
        let leftAndCase = DeviceBattery(
            id: "3", name: "AirPods", symbol: "airpods",
            left: 40, caseLevel: 80
        )
        #expect(partsOf(leftAndCase) == [
            Part(label: "L", level: 40),
            Part(label: "Case", level: 80),
        ])
        #expect(leftAndCase.accessibilityText == "AirPods, left 40%, case 80%")

        // Right bud only
        let rightOnly = DeviceBattery(
            id: "4", name: "AirPods", symbol: "airpods",
            right: 33
        )
        #expect(partsOf(rightOnly) == [Part(label: "R", level: 33)])
        #expect(rightOnly.accessibilityText == "AirPods, right 33%")

        // Case only (no buds, level == nil, caseLevel != nil)
        let caseOnly = DeviceBattery(
            id: "5", name: "AirPods", symbol: "airpods",
            caseLevel: 55
        )
        #expect(partsOf(caseOnly) == [Part(label: "Case", level: 55)])
        #expect(caseOnly.accessibilityText == "AirPods, case 55%")

        // Unlabeled level only
        let singleLevel = DeviceBattery(
            id: "6", name: "Magic Mouse", symbol: "magicmouse",
            level: 82
        )
        #expect(partsOf(singleLevel) == [Part(label: "", level: 82)])
        #expect(singleLevel.accessibilityText == "Magic Mouse, 82%")

        // No buds, both level and caseLevel present -> takes else branch: [("", level)]
        let levelWithCase = DeviceBattery(
            id: "7", name: "Headphones", symbol: "headphones",
            level: 77, caseLevel: 44
        )
        #expect(partsOf(levelWithCase) == [Part(label: "", level: 77)])
        #expect(levelWithCase.accessibilityText == "Headphones, 77%")

        // Nothing present -> empty parts
        let empty = DeviceBattery(id: "8", name: "Unknown", symbol: "headphones")
        #expect(partsOf(empty).isEmpty)
    }

    // MARK: - DeviceBatteryRules.symbol(name:minorType:)

    @Test func symbolRulesCoverAllDeviceFamiliesCaseInsensitivelyAndFallbacks() {
        let cases: [(name: String, minorType: String, expected: String)] = [
            // AirPods variants
            ("AirPods", "", "airpods"),
            ("airpods (3rd generation)", "", "airpods"),
            ("AirPods Pro", "", "airpods.pro"),
            ("AIRPODS PRO (2ND GEN)", "", "airpods.pro"),
            ("AirPods Max", "", "airpodsmax"),
            ("airpods max", "", "airpodsmax"),
            // Beats
            ("Beats Studio Pro", "", "beats.headphones"),
            ("BEATS FIT PRO", "", "beats.headphones"),
            ("Powerbeats", "", "beats.headphones"),
            // Trackpad (including Magic Trackpad)
            ("Magic Trackpad", "", "rectangle.and.hand.point.up.left"),
            ("TRACKPAD 2", "", "rectangle.and.hand.point.up.left"),
            // Mouse via name or minorType; magic vs computer
            ("Magic Mouse", "", "magicmouse"),
            ("MAGIC MOUSE 2", "", "magicmouse"),
            ("Logitech Mouse", "", "computermouse"),
            ("MX Master 3S", "Mouse", "computermouse"),
            ("MX Master 3S", "MOUSE", "computermouse"),
            ("Magic Pointer", "Mouse", "magicmouse"),
            // Keyboard (including Magic Keyboard)
            ("Magic Keyboard", "", "keyboard"),
            ("KEYCHRON KEYBOARD", "", "keyboard"),
            // Pencil
            ("Apple Pencil", "", "applepencil"),
            ("PENCIL PRO", "", "applepencil"),
            // Controllers / gamepads / joysticks
            ("Xbox Wireless Controller", "", "gamecontroller"),
            ("DualSense Gamepad", "", "gamecontroller"),
            ("Flight Joystick", "", "gamecontroller"),
            ("PRO CONTROLLER", "", "gamecontroller"),
            // Fallback
            ("Sony WH-1000XM5", "", "headphones"),
            ("Unknown Peripheral", "", "headphones"),
            ("", "", "headphones"),
        ]

        for item in cases {
            let actual = DeviceBatteryRules.symbol(name: item.name, minorType: item.minorType)
            #expect(
                actual == item.expected,
                "Expected symbol '\(item.expected)' for name='\(item.name)' minorType='\(item.minorType)', got '\(actual)'"
            )
        }
    }

    // MARK: - DeviceBatteryRules.shortName(_:)

    @Test func shortNameStripsLeadingOwnerUpTo24CharactersAndPreservesEdgeCases() {
        // Straight and curly apostrophes
        #expect(DeviceBatteryRules.shortName("Sam's AirPods Pro") == "AirPods Pro")
        #expect(DeviceBatteryRules.shortName("Sam’s Magic Mouse") == "Magic Mouse")
        #expect(DeviceBatteryRules.shortName("Alex Smith's Keyboard") == "Keyboard")

        // Single-character owner
        #expect(DeviceBatteryRules.shortName("A's AirPods") == "AirPods")

        // Exact 24-character owner boundary (straight & curly)
        let owner24 = String(repeating: "A", count: 24)
        #expect(DeviceBatteryRules.shortName("\(owner24)'s AirPods") == "AirPods")
        #expect(DeviceBatteryRules.shortName("\(owner24)’s AirPods") == "AirPods")

        // 25-character owner exceeds 24-character limit -> unchanged
        let owner25 = String(repeating: "A", count: 25)
        #expect(DeviceBatteryRules.shortName("\(owner25)'s AirPods") == "\(owner25)'s AirPods")
        #expect(DeviceBatteryRules.shortName("\(owner25)’s AirPods") == "\(owner25)’s AirPods")

        // Nothing remains after owner prefix -> unchanged
        #expect(DeviceBatteryRules.shortName("Sam's ") == "Sam's ")
        #expect(DeviceBatteryRules.shortName("Sam’s ") == "Sam’s ")
        #expect(DeviceBatteryRules.shortName("Sam's") == "Sam's")

        // Empty or no owner prefix -> unchanged
        #expect(DeviceBatteryRules.shortName("") == "")
        #expect(DeviceBatteryRules.shortName("AirPods Pro") == "AirPods Pro")
        #expect(DeviceBatteryRules.shortName("AirPods (Sam's)") == "AirPods (Sam's)")

        // Idempotency
        let once = DeviceBatteryRules.shortName("Sam's AirPods Pro")
        #expect(DeviceBatteryRules.shortName(once) == once)
    }

    // MARK: - DeviceBatteryRules.merged(_:)

    @Test func mergedHandlesEmptyListsAndDropsNilHeadlines() {
        #expect(DeviceBatteryRules.merged().isEmpty)
        #expect(DeviceBatteryRules.merged([]).isEmpty)
        #expect(DeviceBatteryRules.merged([], [], []).isEmpty)

        let nilAll = DeviceBattery(id: "nil-1", name: "Dead", symbol: "headphones")
        let invalidAll = DeviceBattery(
            id: "inv-1", name: "Invalid", symbol: "magicmouse",
            level: 0, left: 101, right: -5, caseLevel: 0
        )
        let validCaseOnly = DeviceBattery(
            id: "case-1", name: "AirPods", symbol: "airpods",
            caseLevel: 40
        )
        let validLevel = DeviceBattery(
            id: "lvl-1", name: "Mouse", symbol: "magicmouse",
            level: 75
        )

        let result = DeviceBatteryRules.merged([nilAll, validLevel], [invalidAll, validCaseOnly])
        #expect(result.map(\.id) == ["case-1", "lvl-1"])
    }

    @Test func mergedDeduplicatesByIDAndCaseInsensitiveNamePreferringMorePartsThenFirst() {
        // Equal id: more parts wins regardless of which list appeared first
        let sparseByID = DeviceBattery(id: "pod-1", name: "AirPods Pro", symbol: "airpods.pro", level: 80)
        let richByID = DeviceBattery(
            id: "pod-1", name: "AirPods Pro (BT)", symbol: "airpods.pro",
            left: 80, right: 75, caseLevel: 60
        )

        let sparseFirst = DeviceBatteryRules.merged([sparseByID], [richByID])
        #expect(sparseFirst == [richByID])

        let richFirst = DeviceBatteryRules.merged([richByID], [sparseByID])
        #expect(richFirst == [richByID])

        // Equal id with tied parts count: first wins
        let tieA = DeviceBattery(id: "mouse-1", name: "Mouse A", symbol: "magicmouse", level: 90)
        let tieB = DeviceBattery(id: "mouse-1", name: "Mouse B", symbol: "magicmouse", level: 40)
        #expect(DeviceBatteryRules.merged([tieA], [tieB]) == [tieA])
        #expect(DeviceBatteryRules.merged([tieB], [tieA]) == [tieB])

        // Different ids, case-insensitive equal name: more parts wins
        let ioEntry = DeviceBattery(id: "io-99", name: "magic airpods", symbol: "airpods", level: 70)
        let btEntry = DeviceBattery(id: "bt-11", name: "Magic AirPods", symbol: "airpods", left: 70, right: 68)
        #expect(DeviceBatteryRules.merged([ioEntry], [btEntry]) == [btEntry])
        #expect(DeviceBatteryRules.merged([btEntry], [ioEntry]) == [btEntry])

        // Different ids, case-insensitive equal name, tied parts count: first wins
        let nameTie1 = DeviceBattery(id: "first", name: "Magic Keyboard", symbol: "keyboard", level: 65)
        let nameTie2 = DeviceBattery(id: "second", name: "MAGIC KEYBOARD", symbol: "keyboard", level: 30)
        #expect(DeviceBatteryRules.merged([nameTie1], [nameTie2]) == [nameTie1])
        #expect(DeviceBatteryRules.merged([nameTie2], [nameTie1]) == [nameTie2])

        // Dropped nil-headline entry never blocks a later valid entry with the same id or name
        let dropped = DeviceBattery(id: "shared", name: "Trackpad", symbol: "rectangle.and.hand.point.up.left")
        let alive = DeviceBattery(id: "shared", name: "Trackpad", symbol: "rectangle.and.hand.point.up.left", level: 55)
        #expect(DeviceBatteryRules.merged([dropped], [alive]) == [alive])
        #expect(DeviceBatteryRules.merged([alive], [dropped]) == [alive])
    }

    @Test func mergedSortsAudioFirstThenHeadlineAscendingThenNameAndIsIdempotent() {
        let sony = DeviceBattery(id: "sony", name: "Sony XM5", symbol: "headphones", level: 15)
        let airpodsPro = DeviceBattery(id: "pods", name: "AirPods Pro", symbol: "airpods.pro", left: 40, right: 80, caseLevel: 60)
        let beats = DeviceBattery(id: "beats", name: "Beats Studio", symbol: "beats.headphones", level: 40)
        let airpodsMax = DeviceBattery(id: "max", name: "AirPods Max", symbol: "airpodsmax", level: 95)

        let mouse = DeviceBattery(id: "mouse", name: "Magic Mouse", symbol: "magicmouse", level: 10)
        let pencil = DeviceBattery(id: "pencil", name: "Apple Pencil", symbol: "applepencil", level: 50)
        let keyboard = DeviceBattery(id: "kbd", name: "Magic Keyboard", symbol: "keyboard", level: 50)
        let trackpad = DeviceBattery(id: "pad", name: "Magic Trackpad", symbol: "rectangle.and.hand.point.up.left", level: 85)
        let controller = DeviceBattery(id: "ctrl", name: "Xbox Controller", symbol: "gamecontroller", level: 90)

        let merged = DeviceBatteryRules.merged(
            [controller, mouse, airpodsMax, keyboard],
            [beats, trackpad, sony, pencil, airpodsPro]
        )

        #expect(merged.map(\.id) == [
            // Audio devices first, headline ascending, then name
            "sony",       // headphones, 15%
            "pods",       // hasBuds, 40%, "AirPods Pro"
            "beats",      // beats.headphones, 40%, "Beats Studio"
            "max",        // airpodsmax, 95%
            // Non-audio devices next, headline ascending, then name
            "mouse",      // magicmouse, 10%
            "pencil",     // applepencil, 50%, "Apple Pencil"
            "kbd",        // keyboard, 50%, "Magic Keyboard"
            "pad",        // trackpad, 85%
            "ctrl",       // gamecontroller, 90%
        ])

        // Merging an already-merged list is idempotent
        #expect(DeviceBatteryRules.merged(merged) == merged)
    }

    // MARK: - Concurrency

    @Test func deviceBatteryAndRulesAreSafeUnderConcurrentUse() async {
        let ok = await withTaskGroup(of: Bool.self) { group in
            for i in 0..<16 {
                group.addTask {
                    let level = (i % 100) + 1
                    let name = DeviceBatteryRules.shortName("Sam's AirPods Pro")
                    let symbol = DeviceBatteryRules.symbol(name: name, minorType: "")
                    let pods = DeviceBattery(id: "p-\(i)", name: name, symbol: symbol, left: level, right: 100, caseLevel: 80)
                    let mouse = DeviceBattery(id: "m-\(i)", name: "Magic Mouse", symbol: DeviceBatteryRules.symbol(name: "Magic Mouse", minorType: ""), level: 10)
                    let merged = DeviceBatteryRules.merged([mouse], [pods])
                    return name == "AirPods Pro"
                        && symbol == "airpods.pro"
                        && pods.headline == level
                        && pods.isLow == (level <= 20)
                        && merged.map(\.id) == ["p-\(i)", "m-\(i)"]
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
