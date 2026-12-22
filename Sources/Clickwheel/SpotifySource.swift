import AppKit

/// Plays through the Spotify app. Without a Web API connection it still controls
/// playback and remembers what it has seen you play.
final class SpotifySource: MusicSource {
    let kind = SourceKind.spotify
    let app: ScriptableApp? = ScriptableApp(bundleID: "com.spotify.client")
    let repeatModes: [RepeatMode] = [.off, .all]
    var canBrowse: Bool { SpotifyWeb.isConnected }

    private let spotify = ScriptableApp(bundleID: "com.spotify.client")
    private let control = Worker("spotify.control")
    private let web = SpotifyWeb.shared
    private var current: Track?          // touched only on `control`

    // MARK: Library

    private func id(_ uri: String) -> String { uri.split(separator: ":").last.map(String.init) ?? uri }
    private func connected<T>(_ pages: @autoclosure () -> Pages<T>) -> Pages<T> {
        canBrowse ? pages() : .once { throw PodError.needsSpotifyLogin }
    }
    func playlists() -> Pages<Shelf> { connected(web.pages("me/playlists?limit=50") { (p: Spotify.Playlist) in p.shelf }) }
    func artists() -> Pages<Shelf> {
        connected(web.pages("me/following?type=artist&limit=50", unwrap: { (f: Spotify.Following) in f.artists }) { (a: Spotify.Artist) in a.shelf })
    }
    func albums(by artist: Shelf?) -> Pages<Shelf> {
        if let artist { return connected(web.pages("artists/\(id(artist.id))/albums?include_groups=album,single&limit=10") { (a: Spotify.Album) in a.shelf }) }
        return connected(web.pages("me/albums?limit=50") { (a: Spotify.SavedAlbum) in a.album.shelf })
    }
    func songs() -> Pages<Track> { connected(web.pages("me/tracks?limit=50") { (s: Spotify.SavedSong) in s.track.track() }) }
    func tracks(in shelf: Shelf) -> Pages<Track> {
        switch shelf.kind {
        case .playlist: connected(web.pages("playlists/\(id(shelf.id))/items?limit=50") { (r: Spotify.PlaylistRow) in (r.item ?? r.track)?.track() })
        case .album: connected(web.pages("albums/\(id(shelf.id))/tracks?limit=50") { (s: Spotify.Song) in s.track(album: shelf) })
        case .liked: songs()
        case .artist, .song: .once { [] }
        }
    }
    func artwork(_ ref: ArtRef) async -> NSImage? {
        guard case .url(let url) = ref, let (data, _) = try? await URLSession.shared.data(from: url) else { return nil }
        return NSImage(data: data)
    }

    // MARK: Recently played, kept on this Mac

    static var recents: [Track] {
        get { store.data(forKey: "spotifyRecents").flatMap { try? JSONDecoder().decode([Track].self, from: $0) } ?? [] }
        set { store.set(try? JSONEncoder().encode(Array(newValue.prefix(60))), forKey: "spotifyRecents") }
    }

    /// Liked Songs only plays through its per-user address. The Spotify app keeps
    /// one folder per signed-in account, named after the user.
    static var likedSongs: String? {
        let folder = URL.applicationSupportDirectory.appending(path: "Spotify/Users")
        let users = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func changed(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        guard let latest = users.filter({ $0.lastPathComponent.hasSuffix("-user") }).max(by: { changed($0) < changed($1) }) else { return nil }
        return "spotify:user:\(latest.lastPathComponent.dropLast(5)):collection"
    }

    // MARK: Remote control

    func playback() async throws -> Playback {
        try await control.run { [self] in
            var p = Playback()
            guard spotify.isRunning else { return p }
            p.volume = Int(try spotify.get(.property("pVol"))?.int32Value ?? 50)
            p.state = switch try spotify.get(.property("pPlS"))?.enumCodeValue { case "kPSP".fourCC: .playing; case "kPSp".fourCC: .paused; default: .stopped }
            p.shuffle = (try? spotify.get(.property("pShu")))?.booleanValue ?? false
            p.repeatMode = ((try? spotify.get(.property("pRep")))?.booleanValue ?? false) ? .all : .off
            guard p.state != .stopped else { return p }
            let t = NSAppleEventDescriptor.property("pTrk")
            func text(_ code: String) throws -> String { try spotify.get(.property(code, of: t))?.stringValue ?? "" }
            let uri = try text("ID  ")
            if current?.id != uri {
                let track = Track(id: uri, title: try text("pnam"), artist: try text("pArt"), album: try text("pAlb"),
                                  duration: (try spotify.get(.property("pDur", of: t))?.doubleValue ?? 0) / 1000,
                                  art: URL(string: try text("aUrl")).map { .url($0) })
                guard !track.title.isEmpty else { return p }     // still switching tracks
                current = track
                if uri.hasPrefix("spotify:track:") { Self.recents = [track] + Self.recents.filter { $0.id != uri } }
            }
            p.track = current
            p.position = (try? spotify.get(.property("pPos")))?.doubleValue ?? 0
            p.stamp = Date()
            return p
        }
    }
    private func command(_ body: @escaping (ScriptableApp) throws -> Void) async throws {
        try await control.run { [spotify] in
            try spotify.launchIfNeeded(answering: "pPlS")
            try body(spotify)
        }
    }
    func play(_ track: Track, from tracks: [Track], in shelf: Shelf?) async throws {
        let context: String? = switch shelf?.kind {
        case .playlist, .album: shelf!.id
        case .liked: Self.likedSongs
        default: nil
        }
        try await command { app in
            try app.send("spfyPCtx", .init(string: track.id), context.map { ["cotx": .init(string: $0)] } ?? [:])
        }
    }
    func play(_ shelf: Shelf) async throws {
        try await command { try $0.send("spfyPCtx", .init(string: shelf.id)) }
    }
    func shuffleAll() async throws {
        guard let liked = Self.likedSongs else { throw PodError.message("Sign in to the Spotify app first, then try again.") }
        try await command { app in
            try app.set(.property("pShu"), .init(boolean: true))
            try app.send("spfyPCtx", .init(string: liked))
        }
    }
    func playPause() async throws { try await command { try $0.send("spfyPlPs") } }
    func next() async throws { try await command { try $0.send("spfyNext") } }
    func previous() async throws { try await command { try $0.send("spfyPrev") } }
    func seek(to s: Double) async throws { try await command { try $0.set(.property("pPos"), .init(double: s)) } }
    /// Spotify stores one less than it is given (66 becomes 65), except at the ends.
    func setVolume(_ v: Int) async throws {
        try await command { try $0.set(.property("pVol"), .init(int32: Int32(v > 0 && v < 100 ? v + 1 : v))) }
    }
    func setShuffle(_ on: Bool) async throws { try await command { try $0.set(.property("pShu"), .init(boolean: on)) } }
    func setRepeat(_ mode: RepeatMode) async throws { try await command { try $0.set(.property("pRep"), .init(boolean: mode != .off)) } }
}
