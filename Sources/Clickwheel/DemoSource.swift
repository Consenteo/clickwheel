import AppKit

/// Invented albums and a pretend player (`--demo`), for working on the app
/// without a library or an account.
final class DemoSource: MusicSource {
    let kind = SourceKind.demo
    let app: ScriptableApp? = nil
    let repeatModes = RepeatMode.allCases
    let canBrowse = true

    private var now = Playback(volume: 60)
    private var queue: PlayQueue?

    private static let names = [("Harbour Lights", "Ines Valdor"), ("Static Garden", "The Paper Moths"), ("Low Tide Radio", "Coastal Drive"),
        ("Nine Small Rooms", "Oda Lind"), ("Copper Season", "Marlow & Finch"), ("Night Bus Atlas", "Kite Theory"), ("Soft Machines", "Vera Holt"),
        ("Paper Satellites", "The Paper Moths"), ("Ultramarine", "Juno Park"), ("Slow Weather", "Oda Lind"), ("Glass Orchard", "Tomas Reyes"), ("Afterimage", "Kite Theory")]
    private static let titles = ["Morning Signal", "Lantern Street", "Undertow", "Postcard from Oslo", "Halogen", "Meridian", "Driftwood Hotel", "The Telephone Song",
        "Window Seat", "Small Hours", "Paper Boats", "Northbound", "Salt", "Tin Roof", "Satellite Town", "Blue Hour", "Slow Train to Lisbon", "Weathervane",
        "Second Floor", "Low Sun", "Everything After the Rain That Night", "Orchard Road", "Afterglow", "Long Way Home"]

    private let shelves: [Shelf] = names.enumerated().map { Shelf(id: "a\($0)", kind: .album, title: $1.0, subtitle: $1.1, art: .demo($0)) }
    private func album(_ s: Shelf) -> [Track] {
        let n = Int(s.id.dropFirst()) ?? 0
        return (0..<10).map { i in
            Track(id: "\(s.id)-\(i)", title: Self.titles[(n * 7 + i) % 24], artist: s.subtitle, album: s.title, duration: Double(150 + (n * 37 + i * 53) % 160), art: s.art)
        }
    }
    func playlists() -> Pages<Shelf> { .once { ["Evening Walk", "Focus", "Kitchen", "On-The-Go"].enumerated().map { Shelf(id: "p\($0)", kind: .playlist, title: $1, subtitle: "30 songs", art: .demo($0 * 3)) } } }
    func artists() -> Pages<Shelf> {
        .once { Dictionary(grouping: self.shelves, by: \.subtitle).map { Shelf(id: $0, kind: .artist, title: $0, subtitle: counted($1.count, "album"), art: $1[0].art) }.sorted { $0.title.files(before: $1.title) } }
    }
    func albums(by artist: Shelf?) -> Pages<Shelf> { .once { self.shelves.filter { artist == nil || $0.subtitle == artist!.id } } }
    func songs() -> Pages<Track> { .once { self.shelves.flatMap(self.album).sorted { $0.title.files(before: $1.title) } } }
    func tracks(in s: Shelf) -> Pages<Track> {
        .once { s.kind == .album ? self.album(s) : self.shelves.dropFirst((Int(s.id.dropFirst()) ?? 0) * 2).prefix(3).flatMap(self.album) }
    }

    func artwork(_ ref: ArtRef) async -> NSImage? {
        guard case .demo(let n) = ref else { return nil }
        return DemoArt.cover(n, title: Self.names[n % 12].0, artist: Self.names[n % 12].1)
    }

    @MainActor func playback() async throws -> Playback {
        now.position = now.position(at: Date()); now.stamp = Date()
        if let t = now.track, now.position >= t.duration, let n = queue?.advance(now.repeatMode, byUser: false) { start(n) }
        now.place = queue.map { ($0.index + 1, $0.order.count) }
        return now
    }
    @MainActor private func start(_ t: Track) { now.track = t; now.position = 0; now.stamp = Date(); now.state = .playing }
    @MainActor func play(_ t: Track, from tracks: [Track], in shelf: Shelf?) async throws { queue = PlayQueue(tracks, startingAt: t, shuffled: now.shuffle); start(t) }
    @MainActor func shuffleAll() async throws {
        now.shuffle = true
        let all = shelves.flatMap(album)
        try await play(all.randomElement()!, from: all, in: nil)
    }
    @MainActor func playPause() async throws { guard now.track != nil else { return }; now.position = now.position(at: Date()); now.stamp = Date(); now.state = now.state == .playing ? .paused : .playing }
    @MainActor func next() async throws { if let t = queue?.advance(now.repeatMode, byUser: true) { start(t) } }
    @MainActor func previous() async throws { if now.position(at: Date()) < 3, let t = queue?.back() { start(t) } else { try await seek(to: 0) } }
    @MainActor func seek(to s: Double) async throws { now.position = s; now.stamp = Date() }
    @MainActor func setVolume(_ v: Int) async throws { now.volume = v }
    @MainActor func setShuffle(_ on: Bool) async throws { now.shuffle = on; queue = queue?.shuffled(on) }
    @MainActor func setRepeat(_ mode: RepeatMode) async throws { now.repeatMode = mode }
}
