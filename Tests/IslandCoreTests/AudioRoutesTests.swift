import IslandCore
import Testing

struct AudioRoutesTests {
    private func fourCC(_ text: String) -> UInt32 {
        text.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    @Test func classifiesBuiltInOutputs() {
        let builtIn = fourCC("bltn")
        #expect(AudioRouteList.kind(transport: builtIn, dataSource: nil, name: "MacBook Pro Speakers") == .builtInSpeaker)
        #expect(AudioRouteList.kind(transport: builtIn, dataSource: fourCC("hdpn"), name: "Built-in Output") == .headphones)
        #expect(AudioRouteList.kind(transport: builtIn, dataSource: nil, name: "External Headphones") == .headphones)
        #expect(AudioRouteList.kind(transport: builtIn, dataSource: fourCC("ispk"), name: "Headphones") == .builtInSpeaker)
    }

    @Test(arguments: [
        ("blue", AudioRouteKind.bluetooth), ("blea", .bluetooth), ("airp", .airPlay),
        ("hdmi", .display), ("dprt", .display), ("usb ", .usb), ("????", .other),
    ])
    func classifiesTransports(code: String, expected: AudioRouteKind) {
        #expect(AudioRouteList.kind(transport: fourCC(code), dataSource: nil, name: "Output") == expected)
    }

    @Test(arguments: [
        (AudioRouteKind.builtInSpeaker, "Built-in Speakers", "laptopcomputer"),
        (.headphones, "External Headphones", "headphones"),
        (.bluetooth, "AirPods Pro", "airpods"),
        (.bluetooth, "BEATS Studio Pro", "beats.headphones"),
        (.bluetooth, "Desk Speaker", "hifispeaker.fill"),
        (.bluetooth, "Wireless Audio", "headphones"),
        (.airPlay, "Living Room", "airplayaudio"),
        (.display, "Monitor", "tv"),
        (.usb, "DAC", "cable.connector"),
        (.other, "Output", "speaker.wave.2.fill"),
    ])
    func mapsSymbols(kind: AudioRouteKind, name: String, symbol: String) {
        #expect(AudioRoute(id: "id", name: name, kind: kind).symbol == symbol)
    }

    @Test func sortsCurrentThenBuiltInThenNaturalNameOrder() {
        let current = AudioRoute(id: "z", name: "Zebra", kind: .usb, isCurrent: true)
        let builtIn = AudioRoute(id: "mac", name: "Mac Speakers", kind: .builtInSpeaker)
        let second = AudioRoute(id: "2", name: "Amp 2", kind: .bluetooth)
        let tenth = AudioRoute(id: "10", name: "Amp 10", kind: .airPlay)
        #expect(AudioRouteList.sorted([tenth, builtIn, second, current]) == [current, builtIn, second, tenth])
    }

    @Test func deduplicatesByUIDAndPreservesTheCurrentRoute() {
        let current = AudioRoute(id: "a", name: "Studio", kind: .display, isCurrent: true)
        var stale = current
        stale.isCurrent = false
        let other = AudioRoute(id: "b", name: current.name, kind: .display)
        #expect(AudioRouteList.sorted([stale, other, current, other]) == [current, other])
    }
}
