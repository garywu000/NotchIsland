import Foundation
import IslandCore
import Testing
@testable import IslandPlatform

private func parse(_ json: String, previous: NowPlayingInfo? = nil) -> NowPlayingLine.Parsed? {
    NowPlayingLine.parse(Data(json.utf8), previous: previous)
}

@Test func nowPlayingLineParsesMetadata() throws {
    let info = try #require(parse(#"{"title":"Track","artist":"Artist","album":"Album","duration":120.5,"elapsed":32.25,"timestamp":1700000000,"playing":true,"bundleID":"com.example.player"}"#)?.value)
    #expect(info.title == "Track")
    #expect(info.artist == "Artist")
    #expect(info.album == "Album")
    #expect(info.duration == 120.5)
    #expect(info.elapsed == 32.25)
    #expect(info.elapsedTimestamp == Date(timeIntervalSince1970: 1700000000))
    #expect(info.isPlaying)
    #expect(info.bundleID == "com.example.player")
}

@Test func nowPlayingLineDistinguishesNoneFromInvalidJSON() throws {
    let previous = NowPlayingInfo(title: "Track", artist: "Artist", isPlaying: true)
    let none = try #require(parse(#"{"none":true}"#, previous: previous))
    #expect(none.value == nil)
    #expect(parse(#"{"artist":"Artist"}"#) == nil)
    #expect(parse(#"{"title":"Track"#) == nil)
}

@Test func nowPlayingLinePreservesAndClearsArtwork() throws {
    let artwork = Data([1, 2, 3])
    let tint = RGB(r: 0.2, g: 0.4, b: 0.6)
    let previous = NowPlayingInfo(title: "Track", artist: "Artist", isPlaying: true, artwork: artwork, artworkTint: tint)
    let unchanged = try #require(parse(#"{"title":"Track","artworkChanged":false,"artwork":"BAUG"}"#, previous: previous)?.value)
    #expect(unchanged.artwork == artwork)
    #expect(unchanged.artworkTint == tint)

    let cleared = try #require(parse(#"{"title":"Next","artworkChanged":true}"#, previous: previous)?.value)
    #expect(cleared.artwork == nil)
    #expect(cleared.artworkTint == nil)

    let replaced = try #require(parse(#"{"title":"Next","artworkChanged":true,"artwork":"BAUG"}"#, previous: previous)?.value)
    #expect(replaced.artwork == Data([4, 5, 6]))
    #expect(replaced.artworkTint == nil)
}

@Test(arguments: ["true", "false", "1", "0"])
func nowPlayingLineAcceptsBooleanAndIntegerPlaying(playing: String) throws {
    let info = try #require(parse("{\"title\":\"Track\",\"playing\":\(playing)}")?.value)
    #expect(info.isPlaying == (playing == "true" || playing == "1"))
}
