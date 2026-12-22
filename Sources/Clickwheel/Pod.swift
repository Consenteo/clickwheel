import AppKit
import IOKit.ps
import Observation

enum Finish: String, CaseIterable {
    case black, silver, red, blue, gold, green
    var label: String { rawValue.capitalized }
    var darkWheel: Bool { self == .black || self == .red }
    var swatch: NSColor {
        let h: UInt32 = switch self { case .black: 0x55565A; case .silver: 0xD2D3D6; case .red: 0xC02A30; case .blue: 0x5B93CC; case .gold: 0xCDB48A; case .green: 0x86B78B }
        return NSColor(red: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1)
    }
}
enum PodSize: String, CaseIterable {
    case actual, medium, large
    var label: String { switch self { case .actual: "Actual Size"; case .medium: "Medium"; case .large: "Large" } }
}

struct Row: Identifiable {
    var id: Int = 0
    var title: String
    var subtitle: String?
    var value: String?
    var art: ArtRef?
    var symbol: String?              // an icon where the cover would be
    var opens = false                // shows the chevron
    var ticked = false
    var isCurrent: (Track.ID)?       // shows the speaker while this track plays
    var remove: (@MainActor () -> Void)?
    var action: @MainActor () -> Void
}

@MainActor @Observable
final class Screen: Identifiable {
    enum Kind { case menu, nowPlaying, coverFlow, guide }
    struct Notice { var title: String; var detail: String; var art: ArtRef?; var action: (@MainActor () -> Void)? }

    let id = UUID()
    var title: String
    let kind: Kind
    var split = false
    var rows: [Row] = [] { didSet { list.count = rows.count; list.select(list.selection) } }
    var list: ListWindow
    var loading = false
    var notice: Notice?
    @ObservationIgnored var rebuild: (() -> [Row])?
    @ObservationIgnored var task: Task<Void, Never>?

    let tall: Bool                   // two-line rows with a cover
    init(_ title: String, kind: Kind = .menu, tall: Bool = false) {
        self.title = title; self.kind = kind; self.tall = tall
        list = ListWindow(visible: kind == .coverFlow ? 1 : tall ? 5 : 9)
    }
}

/// Everything the iPod knows. Views read it; the device view feeds it input.
@MainActor @Observable
final class Pod {
    enum Mode { case progress, volume, scrub, shuffle, repeating }

    private(set) var stack: [Screen] = []
    private(set) var source: MusicSource
    private(set) var now = Playback()
    private(set) var mode = Mode.progress
    private(set) var scrubTo = 0.0
    private(set) var asleep = false
    private(set) var letter: String?
    private(set) var battery = Battery.read()
    private(set) var covers: [ArtRef] = []
    /// Where the room's light falls on the device, 0 (left) to 1 (right).
    var light = 0.5
    /// Which way the list just hit its end; the screen gives a little and springs back.
    private(set) var strain = 0
    /// Something is being dragged over the device.
    var dropping = false
    var finish = Finish(rawValue: store.string(forKey: "finish") ?? "") ?? .black { didSet { save(finish.rawValue, "finish"); onLook() } }
    var size = PodSize(rawValue: store.string(forKey: "size") ?? "") ?? .medium { didSet { save(size.rawValue, "size"); onLook() } }
    var onTop = store.bool(forKey: "onTop") { didSet { save(onTop, "onTop"); onLook() } }
    var clicker = store.object(forKey: "clicker") as? Bool ?? true { didSet { save(clicker, "clicker") } }

    @ObservationIgnored var onLook: () -> Void = {}
    @ObservationIgnored var onConnectSpotify: () -> Void = {}
    @ObservationIgnored private var holdVolumeUntil = Date.distantPast
    @ObservationIgnored private var holdStateUntil = Date.distantPast
    @ObservationIgnored private var modeTimer: Task<Void, Never>?
    @ObservationIgnored private var letterTimer: Task<Void, Never>?
    @ObservationIgnored private var volumeSend: Task<Void, Never>?
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var toldNotAllowed = false
    @ObservationIgnored private var typed = (text: "", at: Date.distantPast)

    var top: Screen { stack[stack.count - 1] }

    init(source: MusicSource) {
        self.source = source
        stack = [mainMenu()]
        if store.string(forKey: "source") == nil, source.kind != .demo { stack.append(sourcePicker(welcome: true)) }
        for name in ["com.apple.Music.playerInfo", "com.spotify.client.PlaybackStateChanged"] {
            observers.append(DistributedNotificationCenter.default().addObserver(forName: .init(name), object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in await self?.refresh() }
            })
        }
        polling = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                self?.battery = Battery.read()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        loadCovers()
    }

    static func preferredSource() -> MusicSource {
        if CommandLine.arguments.contains("--demo") { return DemoSource() }
        let music = AppleMusic(), spotify = SpotifySource()
        switch store.string(forKey: "source") {
        case "music": return music
        case "spotify": return spotify
        case "files": return FilesSource()
        default: break
        }
        // First launch: whichever is open, otherwise whichever is installed.
        if spotify.app!.isRunning { return spotify }
        if music.app!.isRunning { return music }
        return spotify.app!.isInstalled ? spotify : music
    }

    private func save(_ v: Any, _ key: String) { store.set(v, forKey: key) }

    // MARK: Player state

    func refresh() async {
        let asked = source
        do {
            var p = try await asked.playback()
            guard asked === source else { return }
            if Date() < holdVolumeUntil { p.volume = now.volume }
            if Date() < holdStateUntil { p.state = now.state }
            let had = now.track != nil
            // Without a library, the covers on the main menu come from what has been played.
            if !asked.canBrowse, let art = p.track?.art, art != now.track?.art { covers = [art] + covers.filter { $0 != art } }
            now = p
            toldNotAllowed = false
            if had != (p.track != nil) { refreshRows() }
        } catch let f as ScriptableApp.Failure where f.notAllowed {
            guard !toldNotAllowed else { return }
            toldNotAllowed = true
            show(error: f)
        } catch {}
    }

    private func perform(_ work: @escaping (MusicSource) async throws -> Void) {
        let s = source
        Task {
            do { try await work(s); await refresh() } catch { show(error: error) }
        }
    }

    private func show(error: Error) {
        let name = source.kind.label
        let screen = Screen(name)
        switch error {
        case let f as ScriptableApp.Failure where f.notAllowed:
            screen.notice = .init(title: "Allow Access", detail: "Turn on \(name) for Clickwheel in Privacy & Security, under Automation. Press the centre button to open it.") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
            }
        case is ScriptableApp.Failure where source.app?.isInstalled == false:
            screen.notice = .init(title: "\(name) Is Not Installed", detail: "Press the centre button to get it, or pick another source under Settings.") {
                NSWorkspace.shared.open(URL(string: "https://www.spotify.com/download/mac/")!)
            }
        case is ScriptableApp.Failure:
            screen.notice = .init(title: "\(name) Is Not Responding", detail: "Open \(name), check that it can play music, and try again.")
        default:
            screen.notice = notice(for: error)
        }
        if top.notice?.title != screen.notice?.title { push(screen) }
    }
    private func notice(for error: Error) -> Screen.Notice {
        switch error {
        case PodError.needsSpotifyLogin:
            .init(title: "Connect Spotify", detail: "Your playlists and albums need a one-time sign-in. Press the centre button to start.") { [weak self] in self?.onConnectSpotify() }
        case PodError.message(let m): .init(title: "Cannot Load", detail: m)
        default: .init(title: "Cannot Load", detail: error.localizedDescription)
        }
    }

    // MARK: Input

    func press(_ b: PodButton) {
        click()
        if wake() { return }
        switch b {
        case .menu:
            if mode != .progress { setMode(.progress) } else { pop() }
        case .play:
            now.position = now.position(at: Date()); now.stamp = Date()
            now.state = now.state == .playing ? .paused : .playing
            holdStateUntil = Date().addingTimeInterval(0.8)
            perform { try await $0.playPause() }
        case .next: perform { try await $0.next() }
        case .prev: perform { try await $0.previous() }
        case .select: select()
        }
    }

    /// Press and hold, as on the original: MENU goes home, PLAY sleeps, the
    /// skip keys run through the song.
    func hold(_ b: PodButton) {
        switch b {
        case .menu: if stack.count > 1 { stack[1...].forEach { $0.task?.cancel() }; stack.removeSubrange(1...) }; setMode(.progress)
        case .play:
            if now.state == .playing { perform { try await $0.playPause() } }
            asleep = true
        case .next: skip(10)
        case .prev: skip(-10)
        case .select: break
        }
    }
    private func skip(_ s: Double) {
        guard let t = now.track else { return }
        now.position = min(max(now.position(at: Date()) + s, 0), max(t.duration - 1, 0)); now.stamp = Date()
        let to = now.position
        perform { try await $0.seek(to: to) }
    }

    @discardableResult func wake() -> Bool {
        defer { asleep = false }
        return asleep
    }

    @discardableResult func turn(_ steps: Int, speed: Double) -> Bool {
        guard steps != 0, !asleep else { return false }
        switch top.kind {
        case .guide: return false
        case .menu, .coverFlow:
            guard top.notice == nil else { return false }
            let boost = WheelTracker.acceleration(speed: speed, count: top.rows.count)
            guard top.list.move(by: steps * boost) else { return false }
            click()
            if boost > 1, top.kind == .menu, let c = top.rows[safe: top.list.selection]?.title.filing.first { flash(String(c).uppercased()) }
        case .nowPlaying:
            guard now.track != nil || mode == .volume else { return false }
            switch mode {
            case .progress, .volume:
                let v = min(max(now.volume + steps * 3, 0), 100)
                let moved = v != now.volume
                if moved { click() }
                now.volume = v
                holdVolumeUntil = Date().addingTimeInterval(1.5)
                setMode(.volume)
                volumeSend?.cancel()
                volumeSend = Task {
                    try? await Task.sleep(for: .milliseconds(40))
                    if !Task.isCancelled { try? await source.setVolume(v) }
                }
                return moved
            case .scrub:
                click()
                let length = now.track?.duration ?? 0
                scrubTo = min(max(scrubTo + Double(steps) * max(length / 80, 1), 0), length)
                setMode(.scrub)
            case .shuffle:
                click()
                let on = steps > 0
                if now.shuffle != on { now.shuffle = on; perform { try await $0.setShuffle(on) } }
                setMode(.shuffle)
            case .repeating:
                click()
                let all = source.repeatModes, i = all.firstIndex(of: now.repeatMode) ?? 0
                let m = all[min(max(i + steps.signum(), 0), all.count - 1)]
                if m != now.repeatMode { now.repeatMode = m; perform { try await $0.setRepeat(m) } }
                setMode(.repeating)
            }
        }
        return true
    }
    /// The hard stop at either end of a list.
    func endStop(_ direction: Int) {
        guard strain == 0, !asleep, top.notice == nil else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        strain = direction
        Task { try? await Task.sleep(for: .milliseconds(90)); strain = 0 }
    }
    /// Volume, scrubbing and the switches stop with the fingers; lists may coast.
    var coasts: Bool { top.kind != .nowPlaying }
    /// A swipe to the left opens the highlighted row, but never starts a song.
    func open() {
        guard top.kind == .menu, top.rows[safe: top.list.selection]?.opens == true else { return }
        press(.select)
    }

    private func select() {
        if let n = top.notice { n.action?(); return }
        switch top.kind {
        case .guide: pop()
        case .menu, .coverFlow:
            top.rows[safe: top.list.selection]?.action()
            refreshRows()
        case .nowPlaying:
            guard now.track != nil else { return }
            switch mode {
            case .progress, .volume: scrubTo = now.position(at: Date()); setMode(.scrub)
            case .scrub: commitScrub(); setMode(.shuffle)
            case .shuffle: setMode(.repeating)
            case .repeating: setMode(.progress)
            }
        }
    }
    private func commitScrub() {
        guard abs(scrubTo - now.position(at: Date())) > 1 else { return }
        let to = scrubTo
        now.position = to; now.stamp = Date()
        perform { try await $0.seek(to: to) }
    }
    private func setMode(_ m: Mode) {
        mode = m
        modeTimer?.cancel()
        guard m != .progress else { return }
        modeTimer = Task {
            try? await Task.sleep(for: .seconds(m == .volume ? 1.6 : 4))
            guard !Task.isCancelled else { return }
            if m == .scrub { commitScrub() }
            mode = .progress
        }
    }
    /// Typing on the Mac's keyboard jumps to the row that starts that way.
    var isTyping: Bool { Date().timeIntervalSince(typed.at) < 1.2 }
    func type(_ s: String) {
        guard !wake(), top.kind == .menu || top.kind == .coverFlow, top.notice == nil else { return }
        let text = (isTyping ? typed.text : "") + s
        guard let i = Self.find(text, in: top.rows.map(\.title)) else { typed.at = .distantPast; return endStop(1) }
        typed = (text, Date())
        if top.list.select(i) { click() }
        flash(text.capitalized)
    }
    nonisolated static func find(_ text: String, in titles: [String]) -> Int? {
        func starts(_ s: String) -> Bool { s.range(of: text, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil }
        return titles.firstIndex { starts($0.filing) || starts($0) } ?? titles.firstIndex { $0.split(separator: " ").contains { starts(String($0)) } }
    }
    private func flash(_ s: String) {
        letter = s
        letterTimer?.cancel()
        letterTimer = Task { try? await Task.sleep(for: .seconds(0.7)); if !Task.isCancelled { letter = nil } }
    }
    private func click() {
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        if clicker { Clicker.shared.tick() }
    }

    // MARK: Navigation

    func push(_ s: Screen) { stack.append(s) }
    private func pop() {
        guard stack.count > 1 else { return }
        stack.removeLast().task?.cancel()
        refreshRows()
    }
    func openNowPlaying() {
        if top.kind != .nowPlaying { push(Screen("Now Playing", kind: .nowPlaying)) }
    }
    private func refreshRows() { for s in stack { if let r = s.rebuild { s.rows = r() } } }

    private func menu(_ title: String, split: Bool = false, _ rows: @escaping () -> [Row]) -> Screen {
        let s = Screen(title)
        s.split = split
        s.rebuild = { rows().enumerated().map { var r = $1; r.id = $0; return r } }
        s.rows = s.rebuild!()
        return s
    }
    /// A screen that fills in as pages arrive.
    private func list<T>(_ title: String, tall: Bool = false, kind: Screen.Kind = .menu, empty: String, _ pages: Pages<T>, _ row: @escaping (T, _ all: @escaping () -> [T]) -> Row) -> Screen {
        let s = Screen(title, kind: kind, tall: tall)
        s.loading = true
        s.task = Task { [weak self, weak s] in
            var all: [T] = []
            let box = Box<[T]>([])
            do {
                for try await page in pages {
                    guard let s else { return }
                    let start = all.count
                    all += page; box.value = all
                    s.rows += page.enumerated().map { var r = row($1) { box.value }; r.id = start + $0; return r }
                    if !all.isEmpty { s.loading = false }
                }
                s?.loading = false
                if all.isEmpty { s?.notice = .init(title: "Nothing Here", detail: empty) }
            } catch is CancellationError {
            } catch {
                s?.loading = false
                if all.isEmpty { s?.notice = self?.notice(for: error) }
            }
        }
        return s
    }

    private func mainMenu() -> Screen {
        menu("Clickwheel", split: true) { [unowned self] in
            var rows = [
                Row(title: "Music", opens: true) { [unowned self] in push(musicMenu()) },
                Row(title: "Settings", opens: true) { [unowned self] in push(settings()) },
                Row(title: "Shuffle Songs") { [unowned self] in perform { try await $0.shuffleAll() }; openNowPlaying() },
            ]
            if now.track != nil { rows.append(Row(title: "Now Playing", opens: true) { [unowned self] in openNowPlaying() }) }
            return rows
        }
    }

    private func musicMenu() -> Screen {
        menu("Music", split: true) { [unowned self] in
            let spotify = source.kind == .spotify
            var rows: [Row] = []
            if source.canBrowse {
                rows += [
                    Row(title: "Cover Flow", opens: true) { [unowned self] in push(coverFlow()) },
                    Row(title: "Playlists", opens: true) { [unowned self] in
                        push(shelves("Playlists", empty: source.kind == .files ? "Drop a folder of songs here and it becomes a playlist." : "No playlists in \(source.kind.label) yet.", source.playlists()))
                    },
                    Row(title: "Artists", opens: true) { [unowned self] in
                        push(shelves("Artists", empty: spotify ? "Artists you follow on Spotify show up here." : emptyLibrary, source.artists()))
                    },
                    Row(title: "Albums", opens: true) { [unowned self] in
                        push(shelves("Albums", empty: emptyLibrary, source.albums(by: nil)))
                    },
                    Row(title: spotify ? "Liked Songs" : "Songs", opens: true) { [unowned self] in
                        push(tracks(spotify ? "Liked Songs" : "Songs", in: spotify ? Self.liked : nil, source.songs()))
                    },
                ]
            }
            if spotify {
                if !source.canBrowse, !Added.shelves.isEmpty || !SpotifySource.recents.isEmpty {
                    rows.append(Row(title: "Cover Flow", opens: true) { [unowned self] in push(spotifyCoverFlow()) })
                }
                rows.append(Row(title: "Added Music", opens: true) { [unowned self] in push(addedMusic()) })
                if !source.canBrowse { rows.append(Row(title: "Liked Songs") { [unowned self] in perform { try await $0.shuffleAll() }; openNowPlaying() }) }
                rows.append(Row(title: "Recently Played", opens: true) { [unowned self] in
                    push(tracks("Recently Played", in: nil, .once { SpotifySource.recents }))
                })
            }
            return rows
        }
    }
    private var emptyLibrary: String { source.kind == .files ? "Drop some songs or a folder here." : "Your \(source.kind.label) library is empty." }
    private static let liked = Shelf(id: "liked", kind: .liked, title: "Liked Songs")

    private func shelves(_ title: String, empty: String, _ pages: Pages<Shelf>) -> Screen {
        list(title, tall: true, empty: empty, pages) { [unowned self] shelf, _ in shelfRow(shelf) }
    }
    private func shelfRow(_ shelf: Shelf) -> Row {
        Row(title: shelf.title, subtitle: shelf.subtitle, art: shelf.art, opens: true, remove: (source as? FilesSource).map { s in { s.remove(shelf) } }) { [unowned self] in
            push(shelf.kind == .artist
                 ? shelves(shelf.title, empty: "No albums by this artist.", source.albums(by: shelf))
                 : tracks(shelf.title, in: shelf, source.tracks(in: shelf)))
        }
    }
    private func tracks(_ title: String, in shelf: Shelf?, _ pages: Pages<Track>) -> Screen {
        list(title, empty: source.kind == .files ? emptyLibrary : "No songs here yet.", pages) { [unowned self] track, all in
            Row(title: track.title, isCurrent: track.id, remove: (source as? FilesSource).map { s in { s.remove(track) } }) { [unowned self] in
                perform { try await $0.play(track, from: all(), in: shelf) }
                now.track = track; now.position = 0; now.stamp = Date(); now.state = .playing
                holdStateUntil = Date().addingTimeInterval(1.5)
                openNowPlaying()
            }
        }
    }
    private func coverFlow() -> Screen {
        list("Cover Flow", kind: .coverFlow, empty: source.kind == .files ? emptyLibrary : "Albums you save show up here.", source.albums(by: nil)) { [unowned self] shelf, _ in shelfRow(shelf) }
    }

    private func settings() -> Screen {
        menu("Settings") { [unowned self] in
            var rows: [Row] = [
                Row(title: "Music From", value: source.kind.label, opens: true) { [unowned self] in push(sourcePicker()) },
                Row(title: "Shuffle", value: now.shuffle ? "Songs" : "Off") { [unowned self] in
                    now.shuffle.toggle(); let on = now.shuffle; perform { try await $0.setShuffle(on) }
                },
                Row(title: "Repeat", value: now.repeatMode.label) { [unowned self] in
                    let all = source.repeatModes
                    now.repeatMode = all[((all.firstIndex(of: now.repeatMode) ?? 0) + 1) % all.count]
                    let m = now.repeatMode; perform { try await $0.setRepeat(m) }
                },
                Row(title: "Finish", value: finish.label) { [unowned self] in finish = Finish.allCases[(Finish.allCases.firstIndex(of: finish)! + 1) % Finish.allCases.count] },
                Row(title: "Size", value: size.label) { [unowned self] in size = PodSize.allCases[(PodSize.allCases.firstIndex(of: size)! + 1) % 3] },
                Row(title: "Clicker", value: clicker ? "On" : "Off") { [unowned self] in clicker.toggle() },
                Row(title: "Keep on Top", value: onTop ? "On" : "Off") { [unowned self] in onTop.toggle() },
                Row(title: "Controls", opens: true) { [unowned self] in push(guide()) },
            ]
            if source.kind == .spotify {
                rows.append(Row(title: "Full Spotify Library", value: SpotifyWeb.isConnected ? "On" : "Off") { [unowned self] in onConnectSpotify() })
            }
            rows.append(Row(title: "About", opens: true) { [unowned self] in push(about()) })
            return rows
        }
    }
    private func about() -> Screen {
        menu("About") { [unowned self] in [
            Row(title: "Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "") {},
            Row(title: "Battery", value: "\(Int((battery.level * 100).rounded()))%") {},
            Row(title: "Made By", value: "Consenteo") { NSWorkspace.shared.open(URL(string: "https://consenteo.com")!) },
            Row(title: "License", value: "MIT") {},
            Row(title: "Source Code", value: "GitHub") { NSWorkspace.shared.open(Self.home) },
        ] }
    }
    static let home = URL(string: "https://github.com/Consenteo/clickwheel")!

    func guide() -> Screen { Screen("Controls", kind: .guide) }

    /// Shown once on the first launch, then under Settings.
    private func sourcePicker(welcome: Bool = false) -> Screen {
        let s = Screen(welcome ? "Welcome" : "Music From", tall: true)
        s.rebuild = { [unowned self] in SourceKind.choices.enumerated().map { i, kind in
            let detail = switch kind {
            case .spotify: ScriptableApp(bundleID: "com.spotify.client").isInstalled ? "Plays through the Spotify app" : "Needs the Spotify app"
            case .music: "Your library in the Music app"
            default: "Songs and folders you drop here"
            }
            return Row(id: i, title: kind.label, subtitle: detail, symbol: kind.symbol, ticked: !welcome && kind == source.kind) { [unowned self] in
                store.set(kind.rawValue, forKey: "source")
                switchSource(to: kind)
                if welcome { stack.removeSubrange(1...); push(guide()) } else if top === s { pop() }
            }
        } }
        s.rows = s.rebuild!()
        if let i = SourceKind.choices.firstIndex(of: source.kind) { s.list.select(i) }
        return s
    }

    // MARK: Dropped from Spotify

    private func addedRow(_ shelf: Shelf) -> Row {
        Row(title: shelf.title, subtitle: shelf.subtitle, art: shelf.art, remove: { Added.remove(shelf.id) }) { [unowned self] in playAdded(shelf) }
    }
    private func playAdded(_ shelf: Shelf) {
        perform { try await $0.play(shelf) }
        openNowPlaying()
    }
    private func addedMusic() -> Screen {
        let s = Screen("Added Music", tall: true)
        s.rebuild = { [unowned self] in Added.shelves.enumerated().map { var r = addedRow($1); r.id = $0; return r } }
        s.rows = s.rebuild!()
        if s.rows.isEmpty {
            s.notice = .init(title: "Drop Music Here", detail: "Drag a playlist, album or song from Spotify and drop it here. Or copy its link and press \u{2318}V.")
        }
        return s
    }
    private func spotifyCoverFlow() -> Screen {
        let s = Screen("Cover Flow", kind: .coverFlow)
        var seen = Set<ArtRef>()
        let recent = SpotifySource.recents.filter { $0.art.map { seen.insert($0).inserted } ?? false }
        let rows = Added.shelves.map(addedRow) + recent.map { t in
            Row(title: t.title, subtitle: t.artist, art: t.art) { [unowned self] in perform { try await $0.play(t, from: [t], in: nil) }; openNowPlaying() }
        }
        s.rows = rows.enumerated().map { var r = $1; r.id = $0; return r }
        return s
    }
    /// The highlighted row, when it can be taken off the iPod.
    var removable: Row? { top.notice == nil ? top.rows[safe: top.list.selection].flatMap { $0.remove == nil ? nil : $0 } : nil }
    func removeSelected() {
        guard let row = removable else { return }
        row.remove?()
        if top.rebuild == nil { top.rows = top.rows.filter { $0.id != row.id }.enumerated().map { var r = $1; r.id = $0; return r } } else { refreshRows() }
        // Nothing left inside: the row that led here goes too.
        if top.rows.isEmpty { pop(); return removable == nil ? loadCovers() : removeSelected() }
        loadCovers()
    }

    /// Music files and folders: read their tags, then put them on the iPod.
    func add(files urls: [URL]) {
        guard urls.contains(where: FilesSource.isMusic) else { return }
        wake()
        let screen = Screen("Adding")
        screen.loading = true
        push(screen)
        screen.task = Task { [unowned self] in
            let files = await Task.detached { FilesSource.gather(urls) }.value
            let songs = await FilesSource.read(files) { screen.title = "Adding \($0) of \(files.count)" }
            guard !Task.isCancelled else { return }
            screen.loading = false
            screen.title = "Music Files"
            guard let first = songs.first else { screen.notice = .init(title: "Nothing to Play", detail: "There are no songs in there that a Mac can play."); return }
            if source.kind != .files { switchSource(to: .files); if !stack.contains(where: { $0 === screen }) { push(screen) } }
            guard let files = source as? FilesSource else { return }
            files.add(songs)
            loadCovers()
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            screen.notice = .init(title: songs.count == 1 ? first.track.title : "\(songs.count) Songs Added", detail: "Press the centre button to play.", art: first.track.art) { [unowned self] in
                pop()
                perform { try await $0.play(first.track, from: songs.map(\.track), in: nil) }
                openNowPlaying()
            }
        }
    }

    func add(_ links: [SpotifyLink]) {
        guard !links.isEmpty else { return }
        wake()
        let screen = Screen("Adding")
        screen.loading = true
        push(screen)
        screen.task = Task { [unowned self] in
            var got: [Shelf] = [], problem: Error?
            for link in links.prefix(50) { do { got.append(try await link.lookUp()) } catch { problem = error } }
            guard !Task.isCancelled else { return }
            screen.loading = false
            screen.title = "Added Music"
            guard let first = got.first else { screen.notice = notice(for: problem ?? PodError.message("Spotify is not answering.")); return }
            Added.add(got)
            if source.kind == .music { switchSource(to: .spotify); if !stack.contains(where: { $0 === screen }) { push(screen) } }
            covers = got.compactMap(\.art) + covers.filter { c in !got.contains { $0.art == c } }
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
            screen.notice = .init(title: got.count == 1 ? first.title : "\(got.count) Added", detail: got.count == 1 ? "Added. Press the centre button to play." : "Find them in Added Music.", art: first.art) { [unowned self] in
                pop()
                if got.count == 1 { playAdded(first) } else { push(addedMusic()) }
            }
            refreshRows()
        }
    }

    // MARK: Source

    func switchSource(to kind: SourceKind) {
        guard kind != source.kind else { return }
        source.retire()
        source = kind.make()
        save(kind.rawValue, "source")
        now = Playback()
        toldNotAllowed = false
        libraryChanged()
        Task { await refresh() }
    }
    /// Lists built from the old library are dropped; Settings stays where it is.
    func libraryChanged() {
        if stack.count > 1, stack[1].title != "Settings" { stack.removeSubrange(1...) }
        refreshRows()
        loadCovers()
    }
    private func loadCovers() {
        covers = []
        let s = source
        Task {
            var found: [ArtRef] = []
            if s.canBrowse {
                do { for try await page in s.albums(by: nil) { found += page.compactMap(\.art); if found.count > 40 { break } } } catch {}
            } else { found = (Added.shelves.compactMap(\.art) + SpotifySource.recents.compactMap(\.art)) }
            var seen = Set<ArtRef>()
            if s === source { covers = found.filter { seen.insert($0).inserted }.shuffled() }
        }
    }
}

final class Box<T> { var value: T; init(_ v: T) { value = v } }
extension Array { subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil } }

/// The Mac's own battery, shown on the iPod.
struct Battery: Equatable {
    var level = 1.0
    var charging = false
    static func read() -> Battery {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return .init() }
        for s in list {
            guard let d = IOPSGetPowerSourceDescription(blob, s)?.takeUnretainedValue() as? [String: Any],
                  let c = d[kIOPSCurrentCapacityKey] as? Double, let m = d[kIOPSMaxCapacityKey] as? Double, m > 0 else { continue }
            return Battery(level: c / m, charging: d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue)
        }
        return .init()
    }
}

/// Covers in memory; each is fetched once.
@MainActor
final class ArtStore {
    static let shared = ArtStore()
    private let cache = NSCache<NSString, NSImage>()
    private var inFlight: [ArtRef: Task<NSImage?, Never>] = [:]
    init() { cache.countLimit = 400 }
    func cached(_ ref: ArtRef) -> NSImage? { cache.object(forKey: "\(ref)" as NSString) }
    func image(_ ref: ArtRef, from source: MusicSource) async -> NSImage? {
        if let hit = cached(ref) { return hit }
        if let t = inFlight[ref] { return await t.value }
        let t = Task { await source.artwork(ref) }
        inFlight[ref] = t
        let image = await t.value
        inFlight[ref] = nil
        if let image { cache.setObject(image, forKey: "\(ref)" as NSString) }
        return image
    }
}
