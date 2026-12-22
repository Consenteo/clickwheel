import Foundation
import Testing
@testable import Clickwheel

private func tracks(_ n: Int) -> [Track] { (0..<n).map { Track(id: "\($0)", title: "T\($0)", artist: "A", album: "B") } }

@Suite struct WheelTests {
    @Test func aFullTurnIs24Detents() {
        for direction in [1.0, -1.0] {
            var w = WheelTracker(); w.begin(angle: 0, time: 0)
            var steps = 0
            for i in 1...360 {
                var a = direction * Double(i) * .pi / 180
                if a > .pi { a -= 2 * .pi }; if a < -.pi { a += 2 * .pi }       // as atan2 reports it
                steps += w.move(to: a, time: Double(i) * 0.01)
            }
            #expect(abs(abs(steps) - 24) <= 1)
            #expect(steps.signum() == Int(direction))
        }
    }
    @Test func aWobblyPressIsNotAScroll() {
        var w = WheelTracker(); w.begin(angle: 1, time: 0)
        for (i, d) in [0.05, -0.04, 0.08, 0.0].enumerated() { #expect(w.move(to: 1 + d, time: Double(i) * 0.05) == 0) }
        #expect(!w.scrolling)
    }
    @Test func legends() {
        #expect(WheelTracker.button(at: 0.3) == .menu); #expect(WheelTracker.button(at: .pi / 2) == .next)
        #expect(WheelTracker.button(at: 3.1) == .play); #expect(WheelTracker.button(at: -3.1) == .play); #expect(WheelTracker.button(at: -.pi / 2) == .prev)
    }
}

@Suite struct ListTests {
    @Test func highlightWalksThenListMoves() {
        var l = ListWindow(visible: 9, count: 20)
        l.move(by: 8); #expect(l.top == 0)
        l.move(by: 1); #expect(l.top == 1 && l.selection == 9)
        l.move(by: -8); #expect(l.top == 1)
        l.move(by: 500); #expect(l.selection == 19 && l.range == 11..<20)
        l.move(by: -500); #expect(l.selection == 0 && l.top == 0)
    }
    @Test func emptyAndShrinking() {
        var l = ListWindow(visible: 9)
        #expect(l.move(by: 3) == false); #expect(l.range.isEmpty)
        l.count = 20; l.select(19); l.count = 3; l.select(l.selection)
        #expect(l.selection == 2 && l.top == 0)
    }
}

@Suite struct QueueTests {
    @Test func playsToTheEndThenStops() {
        let t = tracks(3)
        var q = PlayQueue(t, startingAt: t[1], shuffled: false)
        #expect(q.advance(.off, byUser: false)?.id == "2"); #expect(q.advance(.off, byUser: false) == nil)
        #expect(q.advance(.all, byUser: false)?.id == "0")
        #expect(q.advance(.one, byUser: false)?.id == "0"); #expect(q.advance(.one, byUser: true)?.id == "1")
        #expect(q.back().id == "0"); #expect(q.back().id == "0")
    }
    @Test func shuffleKeepsEverySongAndCanBeUndone() {
        let t = tracks(40)
        let q = PlayQueue(t, startingAt: t[7], shuffled: true)
        #expect(q.current.id == "7"); #expect(Set(q.order) == Set(t)); #expect(q.order != t)
        let back = q.shuffled(false)
        #expect(back.order == t && back.current.id == "7")
    }
}

@Suite struct SpotifyPayloadTests {
    @Test func playlistRowsOldAndNewWithHoles() throws {
        let song = #"{"uri":"spotify:track:1","name":"Song","duration_ms":61000,"type":"track","artists":[{"name":"A"},{"name":"B"}],"album":{"id":"x","uri":"spotify:album:x","name":"Album","images":[{"url":"https://i/640","width":640},{"url":"https://i/300","width":300},{"url":"https://i/64","width":64}]}}"#
        let json = #"{"items":[{"item":\#(song)},{"track":\#(song)},{"item":null},{"item":{"name":"broken"}}],"next":"https://api.spotify.com/v1/more"}"#
        let page = try JSONDecoder().decode(Paging<Spotify.PlaylistRow>.self, from: Data(json.utf8))
        let songs = page.items.compactMap { ($0.value?.item ?? $0.value?.track)?.track() }
        #expect(songs.count == 2); #expect(page.next != nil)
        #expect(songs[0].artist == "A, B" && songs[0].duration == 61 && songs[0].art == .url(URL(string: "https://i/300")!))
    }
    @Test func playlistsWithoutImages() throws {
        let json = #"{"items":[{"uri":"spotify:playlist:1","name":"P","images":null,"items":{"total":12}},null],"next":null}"#
        let page = try JSONDecoder().decode(Paging<Spotify.Playlist>.self, from: Data(json.utf8))
        #expect(page.items.compactMap(\.value).map(\.shelf.subtitle) == ["12 songs"])
    }
}

@Suite struct AppleEventTests {
    @Test func specifiersAreWellFormed() {
        let d = NSAppleEventDescriptor.first("cTrk", where: "pPIS", is: "00AB", of: .element("cLiP", 1))
        #expect(d.descriptorType == "obj ".fourCC)
        let test = d.coerce(toDescriptorType: "reco".fourCC)?.forKeyword("from".fourCC)?.coerce(toDescriptorType: "reco".fourCC)
        #expect(test?.forKeyword("seld".fourCC)?.descriptorType == "cmpd".fourCC)
    }
    @Test func filing() { #expect("The Knife".filing == "Knife"); #expect("A".filing == "A"); #expect("The Zoo".files(before: "Apple") == false) }
}

@Suite struct SignInTests {
    @Test func callbackIgnoresStrangersAndReturnsTheCode() async throws {
        let port: UInt16 = 18917
        let listener = LoopbackListener(port: port, state: "s1")
        let base = "http://127.0.0.1:\(port)/callback"
        let code = try await listener.waitForCode {
            Task {
                _ = try? await URLSession.shared.data(from: URL(string: base + "?code=evil&state=wrong")!)
                guard let (page, _) = try? await URLSession.shared.data(from: URL(string: base + "?code=good&state=s1")!) else { Issue.record("no reply"); return }
                #expect(String(decoding: page, as: UTF8.self).contains("Connected"))
            }
        }
        #expect(code == "good")
    }
}

@Suite struct Links {
    let id = "37i9dQZF1DXcBWIGoYBM5M"
    @Test func findsEveryShape() {
        let text = "https://open.spotify.com/playlist/\(id)?si=abc\nspotify:album:\(id) https://open.spotify.com/intl-de/track/\(id)\nhttps://open.spotify.com/artist/\(id)"
        #expect(SpotifyLink.find(in: text).map(\.uri) == ["spotify:playlist:\(id)", "spotify:album:\(id)", "spotify:track:\(id)", "spotify:artist:\(id)"])
    }
    @Test func dropsRepeatsAndStrangers() {
        #expect(SpotifyLink.find(in: "spotify:album:\(id)\nhttps://open.spotify.com/album/\(id)").count == 1)
        #expect(SpotifyLink.find(in: "https://example.com/album/\(id) spotify:album:short spotify:album:\(id)TOOLONG").isEmpty)
    }
    @Test func clientIDs() {
        let good = String(repeating: "0a", count: 16)
        #expect(SpotifyWeb.clientID(in: " Client ID\n\(good) ") == good)
        #expect(SpotifyWeb.clientID(in: SpotifyWeb.redirect) == nil)
        #expect(SpotifyWeb.clientID(in: good + "0") == nil)
    }
}

@Suite struct Swipes {
    private func run(_ moves: [(Double, Double)], sideways: Bool = false) -> [SwipeTracker.Move] {
        var t = SwipeTracker()
        return moves.map { t.move(x: $0.0, y: $0.1, sideways: sideways) }
    }
    private func total(_ m: [SwipeTracker.Move]) -> Int { m.reduce(0) { if case .steps(let n) = $1 { $0 + n } else { $0 } } }

    @Test func upAndDownTurnTheWheel() {
        #expect(total(run(Array(repeating: (0, -10), count: 9))) == 6)
        #expect(total(run(Array(repeating: (0, 10), count: 9))) == -6)
    }
    @Test func acrossGoesBackOrOpensOnce() {
        #expect(run(Array(repeating: (20, 1), count: 10)).filter { $0 == .back }.count == 1)
        #expect(run(Array(repeating: (-20, 1), count: 10)).filter { $0 == .open }.count == 1)
    }
    @Test func aScrollNeverTurnsIntoASwipe() {
        let m = run([(0, -20)] + Array(repeating: (40, -2), count: 10))
        #expect(!m.contains(.back) && !m.contains(.open))
    }
    @Test func coverFlowTurnsSideways() { #expect(total(run(Array(repeating: (-10, 0), count: 9), sideways: true)) == 6) }
}

@Suite struct MusicFiles {
    private func song(_ path: String, _ album: String, artist: String = "A", albumArtist: String? = nil, number: Int = 0) -> FilesSource.Song {
        .init(track: Track(id: path, title: path, artist: artist, album: album), albumArtist: albumArtist, number: number)
    }
    @Test func fileNames() {
        #expect(FilesSource.parse(fileName: "03 - Night Bus") == (3, "Night Bus")); #expect(FilesSource.parse(fileName: "12. Salt") == (12, "Salt"))
        #expect(FilesSource.parse(fileName: "7 Rings") == (7, "Rings")); #expect(FilesSource.parse(fileName: "1999") == (0, "1999")); #expect(FilesSource.parse(fileName: "Halogen") == (0, "Halogen"))
    }
    @Test func onlyAudioAndFoldersAreMusic() {
        for name in ["a.mp3", "b.M4A", "c.flac", "d.wav", "e.aiff"] { #expect(FilesSource.isMusic(URL(filePath: "/x/" + name))) }
        for name in ["a.jpg", "b.txt", "c"] { #expect(!FilesSource.isMusic(URL(filePath: "/x/" + name, directoryHint: .notDirectory))) }
        #expect(FilesSource.isMusic(URL(filePath: "/x/", directoryHint: .isDirectory))); #expect(!FilesSource.isMusic(URL(string: "https://example.com/a.mp3")!))
    }
    @Test func albumsHoldTogether() {
        let found = FilesSource.albums(of: [song("/a/1", "Hits", artist: "X"), song("/a/2", "Hits", artist: "Y"), song("/b/1", "Hits", artist: "Z"),
                                            song("/c/1", "Duets", artist: "X & Y", albumArtist: "X"), song("/d/1", "Duets", artist: "X", albumArtist: "X")])
        #expect(found.map(\.title) == ["Duets", "Hits", "Hits"])
        #expect(Set(found.map(\.subtitle)) == ["X", "Various Artists", "Z"])
    }
    @Test func volumeCurve() { #expect(FilesSource.gain(0) == 0); #expect(FilesSource.gain(100) == 1); #expect(FilesSource.gain(50) == 0.25) }
}

@Suite struct Typing {
    private let titles = ["Afterglow", "Blue Hour", "The Knife", "Örnek", "Slow Train to Lisbon"]
    @Test func jumps() {
        #expect(Pod.find("b", in: titles) == 1); #expect(Pod.find("KN", in: titles) == 2); #expect(Pod.find("the k", in: titles) == 2)
        #expect(Pod.find("orn", in: titles) == 3); #expect(Pod.find("lis", in: titles) == 4); #expect(Pod.find("zz", in: titles) == nil)
    }
    @Test func plurals() { #expect(counted(1, "song") == "1 song"); #expect(counted(0, "album") == "0 albums") }
}
