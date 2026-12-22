import AppKit

/// `--sandbox` keeps test runs away from the settings of the installed app.
let store: UserDefaults = CommandLine.arguments.contains("--sandbox") ? UserDefaults(suiteName: "com.consenteo.clickwheel.sandbox")! : .standard

/// A playlist, album, artist or song, as Spotify shares it. Dropping one of these on
/// the iPod is all it takes to add music: names and covers are public, so there is
/// nothing to sign in to.
struct SpotifyLink: Hashable {
    let kind: Shelf.Kind
    let id: String

    var uri: String { "spotify:\(kind == .song ? "track" : kind.rawValue):\(id)" }
    var url: URL { URL(string: "https://open.spotify.com/\(kind == .song ? "track" : kind.rawValue)/\(id)")! }

    static func find(in text: String) -> [SpotifyLink] {
        let pattern = #/(?:open\.spotify\.com\/(?:intl-[a-zA-Z-]+\/)?|spotify:)(playlist|album|artist|track)[\/:]([A-Za-z0-9]{22})(?![A-Za-z0-9])/#
        var seen = Set<SpotifyLink>()
        return text.matches(of: pattern).compactMap { m in
            let kind = m.1 == "track" ? Shelf.Kind.song : Shelf.Kind(rawValue: String(m.1))
            guard let kind else { return nil }
            let link = SpotifyLink(kind: kind, id: String(m.2))
            return seen.insert(link).inserted ? link : nil
        }
    }
    static func find(on board: NSPasteboard) -> [SpotifyLink] {
        let texts = (board.pasteboardItems ?? []).flatMap { item in [.string, .URL].compactMap { item.string(forType: $0) } }
        return find(in: texts.joined(separator: "\n"))
    }

    private struct Card: Decodable { var title: String; var thumbnail_url: URL? }
    /// Spotify's public link preview: the name and the cover.
    func lookUp() async throws -> Shelf {
        var c = URLComponents(string: "https://open.spotify.com/oembed")!
        c.queryItems = [.init(name: "url", value: url.absoluteString)]
        let (data, response) = try await URLSession.shared.data(from: c.url!)
        guard (response as? HTTPURLResponse)?.statusCode == 200, let card = try? JSONDecoder().decode(Card.self, from: data) else {
            throw PodError.message("Spotify does not share this one publicly. Private playlists need the full library sign-in.")
        }
        let what = switch kind { case .playlist: "Playlist"; case .album: "Album"; case .artist: "Artist"; default: "Song" }
        return Shelf(id: uri, kind: kind, title: card.title, subtitle: what, art: card.thumbnail_url.map { .url($0) })
    }
}

/// What has been dropped on the iPod, newest first.
enum Added {
    static var shelves: [Shelf] {
        get { store.data(forKey: "spotifyAdded").flatMap { try? JSONDecoder().decode([Shelf].self, from: $0) } ?? [] }
        set { store.set(try? JSONEncoder().encode(newValue), forKey: "spotifyAdded") }
    }
    static func add(_ new: [Shelf]) { shelves = new + shelves.filter { s in !new.contains { $0.id == s.id } } }
    static func remove(_ id: Shelf.ID) { shelves.removeAll { $0.id == id } }
}
