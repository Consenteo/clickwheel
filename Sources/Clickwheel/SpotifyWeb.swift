import AppKit
import CryptoKit
import Network
import Security

/// Spotify's Web API, read-only, used for one thing: listing the library.
/// Signs in with PKCE, so there is no client secret anywhere.
actor SpotifyWeb {
    static let shared = SpotifyWeb()
    static let port: UInt16 = 8917
    static let redirect = "http://127.0.0.1:\(port)/callback"
    static let scopes = "playlist-read-private playlist-read-collaborative user-library-read user-follow-read"

    nonisolated static var clientID: String {
        get { store.string(forKey: "spotifyClientID") ?? "" }
        set { store.set(newValue, forKey: "spotifyClientID") }
    }
    /// The first word of exactly 32 hex digits in whatever was pasted.
    nonisolated static func clientID(in text: String) -> String? {
        let words = text.components(separatedBy: CharacterSet.alphanumerics.inverted)
        return words.first { $0.count == 32 && $0.allSatisfy { "0123456789abcdef".contains($0) } }
    }
    nonisolated static var isConnected: Bool { store.bool(forKey: "spotifyConnected") }

    private var access: (token: String, expires: Date)?
    private var refreshing: Task<String, Error>?

    // MARK: Sign in

    func connect(clientID: String) async throws {
        let verifier = Self.base64url(Data((0..<64).map { _ in UInt8.random(in: 0...255) }))
        let state = UUID().uuidString
        var c = URLComponents(string: "https://accounts.spotify.com/authorize")!
        c.queryItems = [
            .init(name: "client_id", value: clientID), .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Self.redirect), .init(name: "scope", value: Self.scopes), .init(name: "state", value: state),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: Self.base64url(Data(SHA256.hash(data: Data(verifier.utf8))))),
        ]
        let url = c.url!
        let code = try await LoopbackListener(port: Self.port, state: state).waitForCode { NSWorkspace.shared.open(url) }
        Self.clientID = clientID
        try await token(["grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirect,
                         "client_id": clientID, "code_verifier": verifier])
        store.set(true, forKey: "spotifyConnected")
    }
    func disconnect() {
        access = nil
        Keychain.save(nil)
        store.set(false, forKey: "spotifyConnected")
    }

    private struct TokenReply: Decodable { var access_token: String; var expires_in: Double; var refresh_token: String? }

    @discardableResult
    private func token(_ form: [String: String]) async throws -> String {
        var r = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var safe = CharacterSet.alphanumerics; safe.insert(charactersIn: "-._~")
        r.httpBody = Data(form.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: safe)!)" }.joined(separator: "&").utf8)
        let (data, response) = try await URLSession.shared.data(for: r)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            // 400 means the grant itself is dead. Anything else may pass, so stay signed in.
            if status == 400, form["grant_type"] == "refresh_token" { disconnect(); throw PodError.needsSpotifyLogin }
            throw PodError.message("Spotify did not accept the sign-in (error \(status)).")
        }
        let reply = try JSONDecoder().decode(TokenReply.self, from: data)
        access = (reply.access_token, Date().addingTimeInterval(reply.expires_in - 60))
        if let refresh = reply.refresh_token { Keychain.save(refresh) }
        return reply.access_token
    }
    private func validToken() async throws -> String {
        if let access, access.expires > Date() { return access.token }
        if let refreshing { return try await refreshing.value }
        guard let refresh = Keychain.load() else { throw PodError.needsSpotifyLogin }
        let t = Task { try await token(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": Self.clientID]) }
        refreshing = t
        defer { refreshing = nil }
        return try await t.value
    }
    private static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    // MARK: Requests

    func get(_ url: URL) async throws -> Data {
        for attempt in 0..<4 {
            var r = URLRequest(url: url)
            r.setValue("Bearer \(try await validToken())", forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: r)
            let http = response as? HTTPURLResponse
            switch http?.statusCode ?? 0 {
            case 200: return data
            case 401 where attempt == 0: access = nil
            case 429:
                let wait = Double(http?.value(forHTTPHeaderField: "Retry-After") ?? "") ?? 2
                guard wait < 15 else { throw PodError.message("Spotify asked for a break. Try again in a few minutes.") }
                try await Task.sleep(for: .seconds(wait))
            case 403: throw PodError.message("Spotify refused. The account that owns the client ID needs Premium.")
            case 404: throw PodError.message("Spotify keeps this list private.")
            case let code: throw PodError.message("Spotify answered with error \(code).")
            }
        }
        throw PodError.message("Spotify is not answering.")
    }

    /// Follows `next` links and hands over each page as it lands.
    nonisolated func pages<Item: Decodable & SendableMetatype, Out>(_ path: String, _ map: @escaping (Item) -> Out?) -> Pages<Out> {
        pages(path, unwrap: { (p: Paging<Item>) in p }, map)
    }
    nonisolated func pages<Envelope: Decodable & SendableMetatype, Item, Out>(_ path: String, unwrap: @escaping (Envelope) -> Paging<Item>, _ map: @escaping (Item) -> Out?) -> Pages<Out> {
        Pages<Out> { c in
            let task = Task {
                do {
                    var url = URL(string: "https://api.spotify.com/v1/" + path)
                    while let u = url {
                        try Task.checkCancellation()
                        let page = unwrap(try JSONDecoder().decode(Envelope.self, from: await self.get(u)))
                        c.yield(page.items.compactMap { $0.value.flatMap(map) })
                        url = page.next.flatMap(URL.init)
                    }
                    c.finish()
                } catch { c.finish(throwing: error) }
            }
            c.onTermination = { _ in task.cancel() }
        }
    }
}

// MARK: Payloads

/// Playlists contain holes (removed songs, local files); one bad row must not sink the page.
struct Lossy<T: Decodable>: Decodable {
    var value: T?
    init(from d: Decoder) throws { value = try? d.singleValueContainer().decode(T.self) }
}
struct Paging<T: Decodable>: Decodable { var items: [Lossy<T>]; var next: String? }

enum Spotify {
    struct Image: Decodable { var url: URL; var width: Int? }
    struct Name: Decodable { var name: String }
    struct Album: Decodable {
        var id: String?; var uri: String?; var name: String
        var artists: [Name]?; var images: [Image]?
        var shelf: Shelf? {
            guard let uri else { return nil }
            return Shelf(id: uri, kind: .album, title: name, subtitle: artists?.first?.name ?? "", art: images.cover)
        }
    }
    struct Artist: Decodable {
        var uri: String; var name: String; var images: [Image]?
        var shelf: Shelf { Shelf(id: uri, kind: .artist, title: name, art: images.cover) }
    }
    struct Playlist: Decodable {
        struct Count: Decodable { var total: Int? }
        var uri: String; var name: String; var images: [Image]?; var items: Count?; var tracks: Count?
        var shelf: Shelf {
            let n = items?.total ?? tracks?.total
            return Shelf(id: uri, kind: .playlist, title: name, subtitle: n.map { counted($0, "song") } ?? "", art: images.cover)
        }
    }
    struct Song: Decodable {
        var uri: String; var name: String; var duration_ms: Double; var artists: [Name]?; var album: Album?
        func track(album fallback: Shelf? = nil) -> Track {
            Track(id: uri, title: name, artist: artists?.map(\.name).joined(separator: ", ") ?? fallback?.subtitle ?? "",
                  album: album?.name ?? fallback?.title ?? "", duration: duration_ms / 1000, art: album?.images.cover ?? fallback?.art)
        }
    }
    struct SavedSong: Decodable { var track: Song }
    struct SavedAlbum: Decodable { var album: Album }
    /// The song sits in `item`; `track` is the older name for the same field.
    struct PlaylistRow: Decodable { var item: Song?; var track: Song? }
    struct Following: Decodable { var artists: Paging<Artist> }
}
extension Optional where Wrapped == [Spotify.Image] {
    /// Smallest image that still looks sharp on a Retina screen.
    var cover: ArtRef? {
        guard let images = self else { return nil }
        let best = images.filter { ($0.width ?? 640) >= 300 }.min { ($0.width ?? 640) < ($1.width ?? 640) } ?? images.first
        return best.map { .url($0.url) }
    }
}

// MARK: Plumbing

/// Accepts exactly one browser redirect on 127.0.0.1.
final class LoopbackListener: @unchecked Sendable {
    private let port: UInt16, state: String
    private let queue = DispatchQueue(label: "spotify.callback")
    private var listener: NWListener?
    private var done: ((Result<String, Error>) -> Void)?

    init(port: UInt16, state: String) { self.port = port; self.state = state }

    func waitForCode(ready: @escaping () -> Void) async throws -> String {
        try await withCheckedThrowingContinuation { c in
            queue.async { [self] in
                done = { [self] result in
                    done = nil
                    c.resume(with: result)
                    queue.asyncAfter(deadline: .now() + 1) { [self] in listener?.cancel() }
                }
                do {
                    let p = NWParameters.tcp
                    p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .init(rawValue: port)!)
                    p.allowLocalEndpointReuse = true
                    let l = try NWListener(using: p)
                    listener = l
                    l.stateUpdateHandler = { [self] in
                        if case .ready = $0 { ready() }
                        if case .failed = $0 { done?(.failure(PodError.message("Port \(port) is in use by another app."))) }
                    }
                    l.newConnectionHandler = { [self] in handle($0) }
                    l.start(queue: queue)
                } catch { done?(.failure(error)) }
                queue.asyncAfter(deadline: .now() + 300) { [self] in done?(.failure(PodError.message("The sign-in timed out."))) }
            }
        }
    }
    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16384) { [self] data, _, _, _ in
            let line = data.flatMap { String(data: $0, encoding: .utf8) }?.split(separator: "\r\n").first.map(String.init) ?? ""
            let parts = line.split(separator: " ")
            let query = parts.count > 1 ? URLComponents(string: "http://127.0.0.1" + parts[1]) : nil
            let values = Dictionary((query?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
            guard query?.path == "/callback", values["state"] == state else { return connection.cancel() }
            let ok = values["code"] != nil
            let body = "<meta charset=utf-8><title>Clickwheel</title><body style='font:17px -apple-system;display:grid;place-items:center;height:90vh'>"
                + (ok ? "Connected. You can close this tab." : "Spotify was not connected. You can close this tab.")
            let reply = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n" + body
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
            done?(values["code"].map { .success($0) } ?? .failure(PodError.message("Spotify access was not granted.")))
        }
    }
}

private enum Keychain {
    static let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Clickwheel", kSecAttrAccount as String: "spotify-refresh-token"]
    static func save(_ token: String?) {
        SecItemDelete(query as CFDictionary)
        guard let token else { return }
        SecItemAdd(query.merging([kSecValueData as String: Data(token.utf8)]) { a, _ in a } as CFDictionary, nil)
    }
    static func load() -> String? {
        var out: CFTypeRef?
        SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { a, _ in a } as CFDictionary, &out)
        return (out as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }
}
