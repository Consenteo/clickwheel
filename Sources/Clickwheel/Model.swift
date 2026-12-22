import AppKit

enum ArtRef: Hashable, Codable {
    case url(URL)
    case item(String)       // a track in the Music library
    case file(String)       // the cover inside a music file
    case demo(Int)
}

struct Track: Identifiable, Hashable, Codable {
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: Double = 0
    var art: ArtRef?
}

/// A playlist, album or artist.
struct Shelf: Identifiable, Hashable, Codable {
    enum Kind: String, Codable { case playlist, album, artist, liked, song }
    var id: String
    var kind: Kind
    var title: String
    var subtitle: String = ""
    var art: ArtRef?
}

enum PlayState { case stopped, paused, playing }

enum RepeatMode: String, CaseIterable {
    case off, one, all
    var label: String { rawValue.capitalized }
}

struct Playback {
    var state: PlayState = .stopped
    var track: Track?
    var position: Double = 0
    var stamp = Date()
    var volume = 50
    var shuffle = false
    var repeatMode: RepeatMode = .off
    var place: (index: Int, count: Int)?

    func position(at date: Date) -> Double {
        let p = position + (state == .playing ? date.timeIntervalSince(stamp) : 0)
        return min(max(p, 0), track?.duration ?? p)
    }
}

enum SourceKind: String, CaseIterable {
    case music, spotify, files, demo
    var label: String {
        switch self { case .music: "Apple Music"; case .spotify: "Spotify"; case .files: "Music Files"; case .demo: "Demo" }
    }
    var symbol: String {
        switch self { case .music: "music.note"; case .spotify: "dot.radiowaves.left.and.right"; case .files: "folder.fill"; case .demo: "sparkles" }
    }
    /// What the listener can choose from.
    static let choices: [SourceKind] = [.spotify, .music, .files]
    func make() -> MusicSource {
        switch self { case .music: AppleMusic(); case .spotify: SpotifySource(); case .files: FilesSource(); case .demo: DemoSource() }
    }
}

enum PodError: Error {
    case needsSpotifyLogin
    case message(String)
}

typealias Pages<T> = AsyncThrowingStream<[T], Error>

/// One music app: its library, and the remote control for it.
protocol MusicSource: AnyObject {
    var kind: SourceKind { get }
    var app: ScriptableApp? { get }
    var repeatModes: [RepeatMode] { get }
    /// Whether playlists, albums and artists can be listed right now.
    var canBrowse: Bool { get }

    func playlists() -> Pages<Shelf>
    func artists() -> Pages<Shelf>
    func albums(by artist: Shelf?) -> Pages<Shelf>
    func songs() -> Pages<Track>
    func tracks(in shelf: Shelf) -> Pages<Track>
    func artwork(_ ref: ArtRef) async -> NSImage?

    func playback() async throws -> Playback
    func play(_ track: Track, from tracks: [Track], in shelf: Shelf?) async throws
    func play(_ shelf: Shelf) async throws
    func shuffleAll() async throws
    func playPause() async throws
    func next() async throws
    func previous() async throws
    func seek(to seconds: Double) async throws
    func setVolume(_ v: Int) async throws
    func setShuffle(_ on: Bool) async throws
    func setRepeat(_ mode: RepeatMode) async throws
    /// Another source is taking over.
    @MainActor func retire()
}

extension MusicSource {
    func play(_ shelf: Shelf) async throws {}      // only Spotify takes dropped links
    @MainActor func retire() {}
}

/// Runs blocking Apple Event work in order, away from the main thread.
final class Worker: @unchecked Sendable {
    private let queue: DispatchQueue
    init(_ label: String) { queue = DispatchQueue(label: label, qos: .userInitiated) }
    func run<T>(_ body: @escaping () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { c in
            queue.async { c.resume(with: Result { try body() }) }
        }
    }
}

extension AsyncThrowingStream where Failure == Error {
    static func once(_ body: @escaping () async throws -> Element) -> Self {
        Self { c in
            let t = Task {
                do { c.yield(try await body()); c.finish() } catch { c.finish(throwing: error) }
            }
            c.onTermination = { _ in t.cancel() }
        }
    }
}

/// "1 song", "12 songs".
func counted(_ n: Int, _ noun: String) -> String { "\(n) \(noun)\(n == 1 ? "" : "s")" }

extension String {
    /// "The Knife" files under K, as in Music.
    var filing: String {
        for article in ["The ", "A ", "An "] where hasPrefix(article) && count > article.count { return String(dropFirst(article.count)) }
        return self
    }
    func files(before other: String) -> Bool { filing.localizedStandardCompare(other.filing) == .orderedAscending }
}
