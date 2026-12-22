import AVFoundation
import AppKit
import MediaPlayer
import UniformTypeIdentifiers

/// Your own music files. They stay where they are: the iPod remembers their paths and
/// tags, and plays them itself. A dropped folder becomes a playlist.
final class FilesSource: NSObject, MusicSource, AVAudioPlayerDelegate {
    let kind = SourceKind.files
    let app: ScriptableApp? = nil
    let repeatModes = RepeatMode.allCases
    let canBrowse = true

    struct Song: Codable, Equatable {
        var track: Track            // the id is the file's path
        var albumArtist: String?
        var disc = 1, number = 0
        var folder: String?

        var place: String { (track.id as NSString).deletingLastPathComponent }
        /// Without an album artist, songs belong together when they share a folder.
        var albumKey: String { track.album + "\n" + (albumArtist ?? place) }
    }

    // MARK: What is on the iPod

    private static let index: URL = {
        let base = CommandLine.arguments.contains("--sandbox") ? URL.temporaryDirectory.appending(path: "clickwheel-sandbox") : .applicationSupportDirectory.appending(path: "Clickwheel")
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base.appending(path: "files.json")
    }()
    static func clearSandbox() { if CommandLine.arguments.contains("--sandbox") { try? FileManager.default.removeItem(at: index) } }

    private(set) var library: [Song] = (try? JSONDecoder().decode([Song].self, from: Data(contentsOf: index))) ?? [] {
        didSet { try? JSONEncoder().encode(library).write(to: Self.index, options: .atomic) }
    }
    func add(_ new: [Song]) {
        let paths = Set(new.map(\.track.id))
        library = library.filter { !paths.contains($0.track.id) } + new
    }
    /// Takes songs off the iPod. The files themselves are left alone.
    func remove(_ shelf: Shelf) { let gone = Set(songs(in: shelf).map(\.track.id)); library.removeAll { gone.contains($0.track.id) } }
    func remove(_ track: Track) { library.removeAll { $0.track.id == track.id } }

    nonisolated static func albums(of songs: [Song]) -> [Shelf] {
        Dictionary(grouping: songs, by: \.albumKey).map { key, all in
            let first = all.min { ($0.disc, $0.number) < ($1.disc, $1.number) }!
            let artist = first.albumArtist ?? (Set(all.map(\.track.artist)).count == 1 ? first.track.artist : "Various Artists")
            return Shelf(id: key, kind: .album, title: first.track.album, subtitle: artist, art: first.track.art)
        }.sorted { $0.title.files(before: $1.title) }
    }
    private func songs(in shelf: Shelf) -> [Song] {
        switch shelf.kind {
        case .album: library.filter { $0.albumKey == shelf.id }.sorted { ($0.disc, $0.number, $0.track.title) < ($1.disc, $1.number, $1.track.title) }
        case .playlist: library.filter { $0.folder == shelf.id }.sorted { $0.track.id.localizedStandardCompare($1.track.id) == .orderedAscending }
        case .artist: library.filter { ($0.albumArtist ?? $0.track.artist) == shelf.id }
        case .liked, .song: []
        }
    }
    func playlists() -> Pages<Shelf> {
        .once { [library] in
            Dictionary(grouping: library.filter { $0.folder != nil }, by: { $0.folder! })
                .map { Shelf(id: $0, kind: .playlist, title: ($0 as NSString).lastPathComponent, subtitle: counted($1.count, "song"), art: $1[0].track.art) }
                .sorted { $0.title.files(before: $1.title) }
        }
    }
    func artists() -> Pages<Shelf> {
        .once { [library] in
            Dictionary(grouping: library, by: { $0.albumArtist ?? $0.track.artist })
                .map { Shelf(id: $0, kind: .artist, title: $0, subtitle: counted(Self.albums(of: $1).count, "album"), art: $1[0].track.art) }
                .sorted { $0.title.files(before: $1.title) }
        }
    }
    func albums(by artist: Shelf?) -> Pages<Shelf> { let found = Self.albums(of: artist.map(songs(in:)) ?? library); return .once { found } }
    func songs() -> Pages<Track> { .once { [library] in library.map(\.track).sorted { $0.title.files(before: $1.title) } } }
    func tracks(in shelf: Shelf) -> Pages<Track> { let found = songs(in: shelf).map(\.track); return .once { found } }

    nonisolated func artwork(_ ref: ArtRef) async -> NSImage? {
        guard case .file(let path) = ref else { return nil }
        let url = URL(filePath: path)
        if let meta = try? await AVURLAsset(url: url).load(.commonMetadata),
           let item = AVMetadataItem.metadataItems(from: meta, filteredByIdentifier: .commonIdentifierArtwork).first,
           let data = try? await item.load(.dataValue), let image = NSImage(data: data) { return image }
        // Rips often keep the cover next to the songs instead.
        let near = (try? FileManager.default.contentsOfDirectory(at: url.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
        return near.first { ["cover", "folder", "front", "artwork"].contains($0.deletingPathExtension().lastPathComponent.lowercased()) && ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
            .flatMap { NSImage(contentsOf: $0) }
    }

    // MARK: Reading what was dropped

    /// Not every app ends a folder's path in a slash.
    private nonisolated static func isFolder(_ url: URL) -> Bool { url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
    nonisolated static func isMusic(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        return isFolder(url) || UTType(filenameExtension: url.pathExtension)?.conforms(to: .audio) == true
    }
    /// Every audio file under what was dropped, with the folder it came in.
    nonisolated static func gather(_ dropped: [URL]) -> [(file: URL, folder: String?)] {
        dropped.flatMap { url -> [(URL, String?)] in
            guard isFolder(url) else { return isMusic(url) ? [(url, nil)] : [] }
            let all = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles, .skipsPackageDescendants])
            return (all?.compactMap { $0 as? URL } ?? []).filter { !isFolder($0) && isMusic($0) }
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }.map { ($0, url.path) }
        }
    }
    /// "03 - Night Bus" is song 3, "Night Bus".
    nonisolated static func parse(fileName: String) -> (number: Int, title: String) {
        guard let m = fileName.wholeMatch(of: #/(\d{1,3})(?:\s*[-._)]\s*|\s+)(\S.*)/#) else { return (0, fileName) }
        return (Int(m.1) ?? 0, String(m.2))
    }
    nonisolated static func read(_ url: URL, folder: String?) async -> Song? {
        let asset = AVURLAsset(url: url)
        guard let (length, playable, meta) = try? await asset.load(.duration, .isPlayable, .metadata), playable, length.seconds > 0 else { return nil }
        func item(_ ids: [AVMetadataIdentifier]) -> AVMetadataItem? { ids.lazy.compactMap { AVMetadataItem.metadataItems(from: meta, filteredByIdentifier: $0).first }.first }
        func text(_ ids: AVMetadataIdentifier...) async -> String? {
            guard let s = try? await item(ids)?.load(.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
            return s
        }
        /// "3/12" in MP3s, the second pair of bytes in M4As.
        func number(_ ids: AVMetadataIdentifier...) async -> Int? {
            guard let found = item(ids) else { return nil }
            if let d = try? await found.load(.dataValue), d.count >= 4, found.identifier?.rawValue.hasPrefix("itsk") == true { return Int(d[d.startIndex + 2]) << 8 | Int(d[d.startIndex + 3]) }
            return (try? await found.load(.stringValue)).flatMap { $0 }?.split(separator: "/").first.flatMap { Int($0) }
        }
        let name = parse(fileName: url.deletingPathExtension().lastPathComponent)
        let track = Track(id: url.path, title: await text(.commonIdentifierTitle, .id3MetadataTitleDescription, .iTunesMetadataSongName) ?? name.title,
                          artist: await text(.commonIdentifierArtist, .id3MetadataLeadPerformer, .iTunesMetadataArtist) ?? "Unknown Artist",
                          album: await text(.commonIdentifierAlbumName, .id3MetadataAlbumTitle, .iTunesMetadataAlbum) ?? "Unknown Album",
                          duration: length.seconds, art: .file(url.path))
        return Song(track: track, albumArtist: await text(.id3MetadataBand, .iTunesMetadataAlbumArtist),
                    disc: await number(.id3MetadataPartOfASet, .iTunesMetadataDiscNumber) ?? 1,
                    number: await number(.id3MetadataTrackNumber, .iTunesMetadataTrackNumber) ?? name.number, folder: folder)
    }
    /// Reads eight files at a time and reports how far it is.
    nonisolated static func read(_ files: [(file: URL, folder: String?)], progress: @escaping @MainActor (Int) -> Void) async -> [Song] {
        await withTaskGroup(of: (Int, Song?).self) { group in
            var next = 0, done = 0, found: [Int: Song] = [:]
            func feed() { if next < files.count { let i = next, f = files[i]; next += 1; group.addTask { (i, await read(f.file, folder: f.folder)) } } }
            for _ in 0..<8 { feed() }
            while let (i, song) = await group.next() {
                found[i] = song; done += 1
                let count = done; await progress(count)
                feed()
            }
            return found.sorted { $0.key < $1.key }.map(\.value)
        }
    }

    // MARK: Player

    private var now = Playback(volume: store.object(forKey: "filesVolume") as? Int ?? 60)
    private var queue: PlayQueue?
    private var player: AVAudioPlayer?
    private var remotes: [(MPRemoteCommand, Any)] = []

    override init() {
        super.init()
        // The keyboard's media keys, AirPods and Control Center.
        let c = MPRemoteCommandCenter.shared()
        func on(_ command: MPRemoteCommand, _ run: @escaping @MainActor (FilesSource) async throws -> Void) {
            remotes.append((command, command.addTarget { [weak self] _ in
                guard let self else { return .commandFailed }
                Task { @MainActor in try? await run(self) }
                return .success
            }))
        }
        on(c.togglePlayPauseCommand) { try await $0.playPause() }
        on(c.playCommand) { if $0.now.state != .playing { try await $0.playPause() } }
        on(c.pauseCommand) { if $0.now.state == .playing { try await $0.playPause() } }
        on(c.nextTrackCommand) { try await $0.next() }
        on(c.previousTrackCommand) { try await $0.previous() }
    }
    @MainActor func retire() {
        remotes.forEach { $0.0.removeTarget($0.1) }
        remotes = []
        stop()
    }

    @MainActor func playback() async throws -> Playback {
        if let player { now.position = player.currentTime }
        now.stamp = Date()
        now.place = queue.map { ($0.index + 1, $0.order.count) }
        return now
    }
    @MainActor private func start(_ t: Track) throws {
        guard FileManager.default.fileExists(atPath: t.id) else { throw PodError.message("“\(t.title)” is not where it was. Drop it here again.") }
        player?.delegate = nil; player?.stop()
        let p = try AVAudioPlayer(contentsOf: URL(filePath: t.id))
        p.delegate = self
        p.volume = Self.gain(now.volume)
        p.play()
        player = p
        now.track = t; now.position = 0; now.stamp = Date(); now.state = .playing
        announce()
    }
    @MainActor private func stop() {
        player?.delegate = nil; player?.stop(); player = nil; queue = nil
        now.track = nil; now.state = .stopped; now.position = 0
        announce()
    }
    /// Files that have gone missing are passed over.
    @MainActor private func advance(byUser: Bool) {
        for _ in 0..<(queue?.order.count ?? 0) {
            guard let t = queue?.advance(now.repeatMode, byUser: byUser) else { break }
            if (try? start(t)) != nil { return }
        }
        stop()
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in if self.player === player { advance(byUser: false) } }
    }
    /// Ears hear loudness in ratios; squaring spreads the quiet end of the wheel.
    nonisolated static func gain(_ v: Int) -> Float { let x = Float(v) / 100; return x * x }

    @MainActor private func announce() {
        let center = MPNowPlayingInfoCenter.default()
        guard let t = now.track else { center.nowPlayingInfo = nil; center.playbackState = .stopped; return }
        center.nowPlayingInfo = [MPMediaItemPropertyTitle: t.title, MPMediaItemPropertyArtist: t.artist, MPMediaItemPropertyAlbumTitle: t.album,
                                 MPMediaItemPropertyPlaybackDuration: t.duration, MPNowPlayingInfoPropertyElapsedPlaybackTime: player?.currentTime ?? 0,
                                 MPNowPlayingInfoPropertyPlaybackRate: now.state == .playing ? 1.0 : 0.0]
        center.playbackState = now.state == .playing ? .playing : .paused
    }

    @MainActor func play(_ t: Track, from tracks: [Track], in shelf: Shelf?) async throws { queue = PlayQueue(tracks, startingAt: t, shuffled: now.shuffle); try start(t) }
    @MainActor func shuffleAll() async throws {
        let all = library.map(\.track)
        guard let first = all.randomElement() else { throw PodError.message("Drop some songs or a folder here first.") }
        now.shuffle = true
        try await play(first, from: all, in: nil)
    }
    @MainActor func playPause() async throws {
        guard let player else { return try await shuffleAll() }
        if player.isPlaying { player.pause(); now.state = .paused } else { player.play(); now.state = .playing }
        announce()
    }
    @MainActor func next() async throws { if queue != nil { advance(byUser: true) } }
    @MainActor func previous() async throws { if let player, player.currentTime < 3, let t = queue?.back() { try start(t) } else { try await seek(to: 0) } }
    @MainActor func seek(to s: Double) async throws { player?.currentTime = s; announce() }
    @MainActor func setVolume(_ v: Int) async throws { now.volume = v; player?.volume = Self.gain(v); store.set(v, forKey: "filesVolume") }
    @MainActor func setShuffle(_ on: Bool) async throws { now.shuffle = on; queue = queue?.shuffled(on) }
    @MainActor func setRepeat(_ mode: RepeatMode) async throws { now.repeatMode = mode }
}
