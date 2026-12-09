import Testing
@testable import IslandCore

@Suite struct DeviceBatteryTests {
    @Test func budsShowEachSideAndTheLowerOneLeads() {
        let pods = DeviceBattery(id: "a", name: "AirPods Pro", symbol: "airpods.pro", left: 86, right: 40, caseLevel: 54)
        #expect(pods.headline == 40)
        #expect(pods.parts.map(\.label) == ["L", "R", "Case"])
        #expect(pods.accessibilityText == "AirPods Pro, left 86%, right 40%, case 54%")
    }

    @Test func singleBatteryShowsOneNumber() {
        let mouse = DeviceBattery(id: "m", name: "Magic Mouse", symbol: "magicmouse", level: 18)
        #expect(mouse.parts.map(\.level) == [18])
        #expect(mouse.parts.first?.label == "")
        #expect(mouse.isLow)
    }

    @Test func zeroAndOutOfRangeMeanUnknown() {
        let d = DeviceBattery(id: "x", name: "AirPods", symbol: "airpods", left: 0, right: 101, caseLevel: 0)
        #expect(d.headline == nil)
        #expect(d.parts.isEmpty)
    }

    @Test func mergeDedupesSortsAndDropsUnknown() {
        let bt = [DeviceBattery(id: "aa", name: "AirPods Pro", symbol: "airpods.pro", left: 90, right: 91),
                  DeviceBattery(id: "kb", name: "Magic Keyboard", symbol: "keyboard", level: 60)]
        let reg = [DeviceBattery(id: "kb", name: "Magic Keyboard", symbol: "keyboard", level: 61),
                   DeviceBattery(id: "mm", name: "Magic Mouse", symbol: "magicmouse", level: 20),
                   DeviceBattery(id: "zz", name: "Nothing", symbol: "headphones")]
        let merged = DeviceBatteryRules.merged(bt, reg)
        #expect(merged.map(\.id) == ["aa", "mm", "kb"])   // audio first, then lowest charge
    }

    @Test func symbolsAndShortNames() {
        #expect(DeviceBatteryRules.symbol(name: "Sam's AirPods Max") == "airpodsmax")
        #expect(DeviceBatteryRules.symbol(name: "Magic Trackpad") == "rectangle.and.hand.point.up.left")
        #expect(DeviceBatteryRules.symbol(name: "MX Master 3S", minorType: "Mouse") == "computermouse")
        #expect(DeviceBatteryRules.shortName("Sam's AirPods Pro") == "AirPods Pro")
        #expect(DeviceBatteryRules.shortName("Sam’s Magic Keyboard") == "Magic Keyboard")
        #expect(DeviceBatteryRules.shortName("Magic Mouse") == "Magic Mouse")
    }

    @Test func aBridgingRecordJoinsTwoGroups() {   // Codex review r1 #6
        let merged = DeviceBatteryRules.merged([
            DeviceBattery(id: "a", name: "Alpha", symbol: "keyboard", level: 50),
            DeviceBattery(id: "b", name: "Beta", symbol: "keyboard", level: 60),
            DeviceBattery(id: "a", name: "Beta", symbol: "airpods", left: 70, right: 71),
        ])
        #expect(merged.count == 1)
        #expect(merged.first?.left == 70)
    }

    @Test func controllersAreNotHeadphones() {
        #expect(DeviceBatteryRules.symbol(name: "Arcade Joystick") == "gamecontroller")
        #expect(DeviceBatteryRules.symbol(name: "Pad", minorType: "Gamepad") == "gamecontroller")
    }
}
