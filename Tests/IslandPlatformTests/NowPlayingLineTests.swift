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

@MainActor @Test func helperExitClearsMetadataAndRestartsWithAFreshLineBuffer() async throws {
    var launches = 0
    let service = NowPlayingService {
        launches += 1
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        // Publish a complete track, then leave an unfinished record. A command ends this helper.
        p.arguments = ["-c", #"printf '{"title":"Track %d"}\n{"title":' "$1"; read -r command; exit 1"#, "helper", String(launches)]
        return p
    }
    var received: [String?] = []
    let reader = Task { @MainActor in
        for await value in service.updates {
            received.append(value?.title)
            if received.count == 1 { service.send(.next) }
        }
    }
    service.start()
    defer { reader.cancel(); service.stop() }
    let deadline = ContinuousClock.now + .seconds(8)
    while received.count < 3, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(20)) }
    #expect(received == ["Track 1", nil, "Track 2"])
    #expect(launches == 2)
}

@Test func unrepresentableMediaDurationUsesTheLiveLayout() throws {
    let data = Data(#"{"title":"Sample broadcast","duration":1e30,"playing":true}"#.utf8)
    let track = try #require(NowPlayingLine.parse(data, previous: nil)?.value)
    #expect(track.duration == nil)
}

@Test func backgroundDecoderPreservesArtworkAcrossPipeChunksAndClearsItOnIdle() {
    let reader = NowPlayingDecoder()
    var tracks: [NowPlayingInfo?] = []
    reader.decode(Data(#"{"title":"Track","artworkChanged":true,"artwork":"AQID"}"#.utf8)) { tracks.append($0) }
    #expect(tracks.isEmpty)
    reader.decode(Data(("\n" + #"{"invalid":true}"# + "\n" + #"{"title":"Track","playing":true}"# + "\n").utf8)) {
        tracks.append($0)
    }
    reader.decode(Data((#"{"none":true}"# + "\n" + #"{"title":"Next"}"# + "\n").utf8)) { tracks.append($0) }

    #expect(tracks.map { $0?.title } == ["Track", "Track", nil, "Next"])
    #expect(tracks.compactMap { $0?.artwork } == [Data([1, 2, 3]), Data([1, 2, 3])])
    #expect(tracks.last.flatMap { $0 }?.artwork == nil)
}
