import AppKit
import iTunesLibrary

/// Reads the library with iTunesLibrary, plays it through the Music app.
final class AppleMusic: MusicSource {
    let kind = SourceKind.music
    let app: ScriptableApp? = ScriptableApp(bundleID: "com.apple.Music")
    let repeatModes = RepeatMode.allCases
    let canBrowse = true

    private let music = ScriptableApp(bundleID: "com.apple.Music")
    private let control = Worker("music.control")
    private let reading = Worker("music.library")

    // Touched only on `control`.
    private var queue: PlayQueue?
    private var queueStarted = Date.distantPast
    private var shuffle = false
    private var repeatMode = RepeatMode.off

    // MARK: Library (touched only on `reading`)

    private struct Library {
        var lib: ITLibrary
        var songs: [Track] = []
        var items: [String: ITLibMediaItem] = [:]
        var albums: [Shelf] = []
        var albumTracks: [String: [Track]] = [:]
        var artists: [Shelf] = []
        var artistAlbums: [String: [Shelf]] = [:]
        var playlists: [Shelf] = []
        var playlistTracks: [String: [Track]] = [:]
    }
    private var cache: (library: Library, loaded: Date)?

    private func library() throws -> Library {
        if let cache, Date().timeIntervalSince(cache.loaded) < 120 { return cache.library }
        let lib = try ITLibrary(apiVersion: "1.1")
        var l = Library(lib: lib)
        let media = lib.allMediaItems.filter { $0.mediaKind == .kindSong }
        func track(_ i: ITLibMediaItem) -> Track {
            let id = Self.hex(i.persistentID)
            return Track(id: id, title: i.title, artist: i.artist?.name ?? "Unknown Artist", album: i.album.title ?? "Unknown Album",
                         duration: Double(i.totalTime) / 1000, art: .item(id))
        }
        for i in media { l.items[Self.hex(i.persistentID)] = i }
        l.songs = media.map(track).sorted { $0.title.files(before: $1.title) }

        for (id, items) in Dictionary(grouping: media, by: { Self.hex($0.album.persistentID) }) {
            let sorted = items.sorted { ($0.album.discNumber, $0.trackNumber) < ($1.album.discNumber, $1.trackNumber) }
            let first = sorted[0]
            let artist = first.album.isCompilation ? "Various Artists" : (first.album.albumArtist ?? first.artist?.name ?? "Unknown Artist")
            let withArt = sorted.first { $0.hasArtworkAvailable } ?? first
            let shelf = Shelf(id: id, kind: .album, title: first.album.title ?? "Unknown Album", subtitle: artist, art: .item(Self.hex(withArt.persistentID)))
            l.albums.append(shelf)
            l.albumTracks[id] = sorted.map(track)
            l.artistAlbums[artist, default: []].append(shelf)
        }
        l.albums.sort { $0.title.files(before: $1.title) }
        l.artists = l.artistAlbums.map { name, albums in
            Shelf(id: name, kind: .artist, title: name, subtitle: counted(albums.count, "album"), art: albums.first?.art)
        }.sorted { $0.title.files(before: $1.title) }

        for p in lib.allPlaylists where !p.isPrimary && p.distinguishedKind == .kindNone && p.kind != .folder {
            let tracks = p.items.filter { $0.mediaKind == .kindSong }.map(track)
            guard !tracks.isEmpty else { continue }
            let id = Self.hex(p.persistentID)
            l.playlists.append(Shelf(id: id, kind: .playlist, title: p.name, subtitle: counted(tracks.count, "song"), art: tracks.first?.art))
            l.playlistTracks[id] = tracks
        }
        l.playlists.sort { $0.title.files(before: $1.title) }
        cache = (l, Date())
        return l
    }
    static func hex(_ n: NSNumber) -> String { String(format: "%016llX", n.uint64Value) }

    private func read<T>(_ pick: @escaping (Library) -> [T]) -> Pages<T> {
        .once { [self] in try await reading.run { pick(try self.library()) } }
    }
    func playlists() -> Pages<Shelf> { read { $0.playlists } }
    func artists() -> Pages<Shelf> { read { $0.artists } }
    func albums(by artist: Shelf?) -> Pages<Shelf> { read { l in artist.map { l.artistAlbums[$0.id] ?? [] } ?? l.albums } }
    func songs() -> Pages<Track> { read { $0.songs } }
    func tracks(in shelf: Shelf) -> Pages<Track> {
        read { l in
            switch shelf.kind {
            case .playlist: l.playlistTracks[shelf.id] ?? []
            case .album: l.albumTracks[shelf.id] ?? []
            case .artist: (l.artistAlbums[shelf.id] ?? []).flatMap { l.albumTracks[$0.id] ?? [] }
            case .liked, .song: []
            }
        }
    }

    func artwork(_ ref: ArtRef) async -> NSImage? {
        guard case .item(let id) = ref else { return nil }
        if let image = try? await reading.run({ try self.library().items[id]?.artwork?.image }) { return image }
        // Streamed tracks keep their cover in the app, and only for what is playing.
        return try? await control.run { [music] in
            guard music.isRunning, try music.get(.property("pPIS", of: .property("pTrk")))?.stringValue == id else { return nil }
            let art = NSAppleEventDescriptor.element("cArt", 1, of: .property("pTrk"))
            return try music.get(.property("pRaw", of: art)).flatMap { NSImage(data: $0.data) }
        }
    }

    // MARK: Remote control (touched only on `control`)

    func playback() async throws -> Playback {
        try await control.run { [self] in
            var p = Playback()
            guard music.isRunning else { return p }
            p.volume = Int(try music.get(.property("pVol"))?.int32Value ?? 50)
            p.state = try state()
            // Music forgets shuffle and repeat while nothing plays, so then ours count.
            if queue == nil, p.state != .stopped {
                shuffle = try music.get(.property("pShE"))?.booleanValue ?? false
                repeatMode = switch try music.get(.property("pRpt"))?.enumCodeValue { case "kRp1".fourCC: .one; case "kAll".fourCC: .all; default: .off }
            }
            let settled = Date().timeIntervalSince(queueStarted) > 2.5
            if queue != nil, settled, p.state == .stopped {
                // The queued track finished: Music was asked to play it once.
                if let next = queue?.advance(repeatMode, byUser: false) { try start(next); p.state = .playing } else { queue = nil }
            }
            if p.state != .stopped, let track = try? currentTrack() {
                p.track = track
                p.position = (try? music.get(.property("pPos")))?.doubleValue ?? 0
                if let q = queue, settled, q.current.id != track.id { queue = nil }   // something else took over
            }
            if let queue { p.place = (queue.index + 1, queue.order.count) }
            p.shuffle = shuffle
            p.repeatMode = repeatMode
            p.stamp = Date()
            return p
        }
    }
    private func state() throws -> PlayState {
        switch try music.get(.property("pPlS"))?.enumCodeValue {
        case "kPSP".fourCC, "kPSF".fourCC, "kPSR".fourCC: .playing
        case "kPSp".fourCC: .paused
        default: .stopped
        }
    }
    private func currentTrack() throws -> Track {
        let t = NSAppleEventDescriptor.property("pTrk")
        func text(_ code: String) throws -> String { try music.get(.property(code, of: t))?.stringValue ?? "" }
        let id = try text("pPIS")
        return Track(id: id, title: try text("pnam"), artist: try text("pArt"), album: try text("pAlb"),
                     duration: try music.get(.property("pDur", of: t))?.doubleValue ?? 0, art: .item(id))
    }
    private func applyModes() throws {
        try music.set(.property("pShE"), .init(boolean: shuffle))
        let code = switch repeatMode { case .off: "kRpO"; case .one: "kRp1"; case .all: "kAll" }
        try music.set(.property("pRpt"), .init(enumCode: code.fourCC))
    }
    private func start(_ track: Track) throws {
        queueStarted = Date()
        let object = NSAppleEventDescriptor.first("cTrk", where: "pPIS", is: track.id, of: .element("cLiP", 1))
        try music.send("hookPlay", object, ["POne": .init(boolean: true)])
    }
    private func command(_ body: @escaping () throws -> Void) async throws {
        try await control.run { [music] in
            try music.launchIfNeeded(answering: "pPlS")
            try body()
        }
    }

    func play(_ track: Track, from tracks: [Track], in shelf: Shelf?) async throws {
        try await command { [self] in
            if let shelf, shelf.kind == .playlist {
                queue = nil
                let playlist = NSAppleEventDescriptor.first("cPly", where: "pPIS", is: shelf.id)
                try music.send("hookPlay", .first("cTrk", where: "pPIS", is: track.id, of: playlist))
                try? applyModes()
            } else {
                queue = PlayQueue(tracks, startingAt: track, shuffled: shuffle)
                try start(track)
            }
        }
    }
    func shuffleAll() async throws {
        let all = try await reading.run { try self.library().songs }
        guard let first = all.randomElement() else { throw PodError.message("There are no songs in your Music library yet.") }
        try await command { [self] in
            shuffle = true
            queue = PlayQueue(all, startingAt: first, shuffled: true)
            try start(first)
        }
    }
    func playPause() async throws { try await command { [music] in try music.send("hookPlPs") } }
    func next() async throws {
        try await command { [self] in
            if queue == nil { try music.send("hookNext") }
            else if let t = queue?.advance(repeatMode, byUser: true) { try start(t) }
            else { queue = nil; try music.send("hookStop") }
        }
    }
    func previous() async throws {
        try await command { [self] in
            let position = (try? music.get(.property("pPos")))?.doubleValue ?? 0
            if queue != nil, position < 3, let t = queue?.back() { try start(t) }
            else { try music.send("hookBack") }
        }
    }
    func seek(to s: Double) async throws { try await command { [music] in try music.set(.property("pPos"), .init(double: s)) } }
    func setVolume(_ v: Int) async throws { try await command { [music] in try music.set(.property("pVol"), .init(int32: Int32(v))) } }
    func setShuffle(_ on: Bool) async throws {
        try await command { [self] in
            shuffle = on
            queue = queue?.shuffled(on)
            try applyModes()
        }
    }
    func setRepeat(_ mode: RepeatMode) async throws {
        try await command { [self] in
            repeatMode = mode
            try applyModes()
        }
    }
}
