import SwiftUI

/// Every length on the LCD is in the iPod's own 320 x 240 pixels, times `u`.
private struct UnitKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
extension EnvironmentValues { var u: CGFloat { get { self[UnitKey.self] } set { self[UnitKey.self] = newValue } } }

private func face(_ size: CGFloat, _ weight: Font.Weight = .medium) -> Font { .custom("Helvetica Neue", fixedSize: size).weight(weight) }

// The panel is as dark as the glass over it, so the screen has no visible edge.
private let panel = LinearGradient(colors: [Color(red: 0.088, green: 0.090, blue: 0.098), Color(red: 0.040, green: 0.041, blue: 0.046)], startPoint: .top, endPoint: .bottom)
private let lit = Color(red: 0.93, green: 0.935, blue: 0.95)
private let dim = Color(red: 0.60, green: 0.61, blue: 0.64)
private let engraved = Color(red: 0.07, green: 0.07, blue: 0.08)

// MARK: Material

/// A strip of the silver body, straight out of the render.
private let aluminium: Image? = {
    guard let url = Bundle.main.url(forResource: "silver-body", withExtension: "heic"), let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let whole = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
    let spec = DeviceLayout.shared, w = CGFloat(whole.width), h = CGFloat(whole.height)
    let top = spec.glass[1] + spec.glass[3] + 0.012, bottom = spec.wheel[1] - 0.012
    return whole.cropping(to: CGRect(x: 0.08 * w, y: top * h, width: 0.84 * w, height: (bottom - top) * h)).map { Image(decorative: $0, scale: 1) }
}()

/// Machined metal: the texture, a lit top edge, a shaded bottom one, and the room's light.
private struct Metal<S: InsettableShape>: View {
    let shape: S
    var light = 0.5
    @Environment(\.u) private var u
    var body: some View {
        Color(white: 0.74)
            .overlay { if let aluminium { aluminium.resizable().scaledToFill() } }     // an overlay cannot stretch the bar
            .overlay { LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.10), .black.opacity(0.10)], startPoint: .top, endPoint: .bottom) }
            .overlay {
                LinearGradient(stops: [.init(color: .clear, location: light - 0.35), .init(color: .white.opacity(0.42), location: light), .init(color: .clear, location: light + 0.35)],
                               startPoint: .init(x: 0, y: 0.4), endPoint: .init(x: 1, y: 0.6))
            }
        .clipShape(shape)
        .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.95), .white.opacity(0.1), .black.opacity(0.35)], startPoint: .top, endPoint: .bottom), lineWidth: 0.6 * u) }
        .compositingGroup()
        .shadow(color: .black.opacity(0.7), radius: 2 * u, y: 1.2 * u)
    }
}

/// A slot milled into the panel: dark inside, light catching its lower lip.
private struct Groove<S: InsettableShape>: View {
    let shape: S
    @Environment(\.u) private var u
    var body: some View {
        shape.fill(Color(white: 0.018))
            .overlay { shape.strokeBorder(LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom), lineWidth: 1 * u) }
            .background { shape.fill(.white.opacity(0.13)).offset(y: 0.7 * u) }
    }
}

private struct Seam: View {
    @Environment(\.u) private var u
    var body: some View {
        VStack(spacing: 0) { Color.black.opacity(0.75); Color.white.opacity(0.075) }.frame(height: max(1.2 * u, 1))
    }
}

// MARK: Screen

struct LCD: View {
    let pod: Pod

    var body: some View {
        GeometryReader { g in
            let u = g.size.width / 320
            ZStack {
                panel
                ForEach(Array(pod.stack.enumerated()), id: \.element.id) { i, screen in
                    ScreenView(pod: pod, screen: screen)
                        .offset(x: i == pod.stack.count - 1 ? 0 : -g.size.width)
                        .transition(.move(edge: .trailing))
                        .zIndex(Double(i))
                }
                if let letter = pod.letter {
                    Text(letter).font(face((letter.count > 1 ? 30 : 50) * u, .bold)).foregroundStyle(engraved).lineLimit(1).minimumScaleFactor(0.4)
                        .padding(.horizontal, 16 * u).frame(minWidth: 80 * u, maxWidth: 280 * u).fixedSize(horizontal: letter.count < 14, vertical: false)
                        .frame(height: (letter.count > 1 ? 58 : 80) * u)
                        .background { Metal(shape: .rect(cornerRadius: 13 * u), light: pod.light) }
                        .transition(.scale(scale: 0.9).combined(with: .opacity))
                        .zIndex(1000)
                }
                if pod.dropping { DropTarget(light: pod.light).transition(.opacity).zIndex(1001) }
            }
            .animation(.spring(duration: 0.34, bounce: 0), value: pod.stack.map(\.id))
            .animation(.easeOut(duration: 0.16), value: pod.letter == nil)
            .animation(.easeOut(duration: 0.18), value: pod.dropping)
            .environment(\.u, u)
            .overlay { Color.black.opacity(pod.asleep ? 1 : 0).animation(.easeInOut(duration: 0.35), value: pod.asleep) }
            // The panel sits below the glass, so its edges fall into shade.
            .overlay { Rectangle().strokeBorder(.black.opacity(0.8), lineWidth: 2 * u).blur(radius: 2 * u) }
            .clipped()
        }
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .combine)
    }
}

private struct ScreenView: View {
    let pod: Pod
    let screen: Screen
    @Environment(\.u) private var u

    var body: some View {
        Group {
            if screen.split {
                HStack(spacing: 0) {
                    VStack(spacing: 0) { TitleBar(pod: pod, title: screen.title, compact: true); MenuList(pod: pod, screen: screen) }
                        .frame(width: 168 * u)
                    Showcase(pod: pod)
                }
            } else {
                VStack(spacing: 0) {
                    TitleBar(pod: pod, title: screen.title, compact: false)
                    if let n = screen.notice { NoticeView(pod: pod, notice: n) }
                    else if screen.loading && screen.rows.isEmpty { Loading() }
                    else {
                        switch screen.kind {
                        case .menu: MenuList(pod: pod, screen: screen)
                        case .nowPlaying: NowPlaying(pod: pod)
                        case .coverFlow: CoverFlow(pod: pod, screen: screen)
                        case .guide: Guide()
                        }
                    }
                }
                .background { if screen.kind == .nowPlaying, pod.now.track != nil { Ambience(pod: pod) } }
            }
        }
        .frame(width: 320 * u, height: 240 * u, alignment: .top)
        .background(panel)
        .clipped()
    }
}

// MARK: Bars

private struct TitleBar: View {
    let pod: Pod
    let title: String
    let compact: Bool
    @Environment(\.u) private var u

    var body: some View {
        ZStack {
            Text(title).font(face(12 * u, .bold)).foregroundStyle(lit.opacity(0.86)).lineLimit(1).padding(.horizontal, (compact ? 40 : 46) * u)
            HStack {
                Group {
                    switch pod.now.state {
                    case .playing: Image(systemName: "play.fill")
                    case .paused: Image(systemName: "pause.fill")
                    case .stopped: Color.clear.frame(width: 1, height: 1)
                    }
                }
                .font(.system(size: 8.5 * u)).foregroundStyle(lit.opacity(0.86))
                Spacer()
                BatteryIcon(battery: pod.battery)
            }.padding(.horizontal, 9 * u)
        }
        .frame(height: 22 * u)
        .overlay(alignment: .bottom) { Seam() }
    }
}

private struct BatteryIcon: View {
    let battery: Battery
    @Environment(\.u) private var u
    var body: some View {
        let low = battery.level < 0.2 && !battery.charging
        HStack(spacing: 0.8 * u) {
            RoundedRectangle(cornerRadius: 2 * u).strokeBorder(lit.opacity(0.5), lineWidth: 0.8 * u)
                .overlay(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 0.8 * u)
                        .fill(low ? Color(red: 1, green: 0.32, blue: 0.27) : battery.charging ? Color(red: 0.42, green: 0.84, blue: 0.47) : lit.opacity(0.88))
                        .frame(width: max(15.4 * u * battery.level, 1.4 * u)).padding(1.7 * u)
                }
                .frame(width: 18.8 * u, height: 9.4 * u)
            Capsule().fill(lit.opacity(0.5)).frame(width: 1.4 * u, height: 3.6 * u)
        }
    }
}

// MARK: Lists

private struct MenuList: View {
    let pod: Pod
    let screen: Screen
    @Environment(\.u) private var u

    var body: some View {
        let list = screen.list, h = 214 * u / CGFloat(list.visible)
        let isTop = pod.top === screen
        HStack(spacing: 0) {
            ZStack(alignment: .top) {
                if !screen.rows.isEmpty {
                    // One solid bar that slides from row to row.
                    Metal(shape: .rect(cornerRadius: 5.5 * u), light: pod.light)
                        .frame(height: h).padding(.horizontal, 4 * u)
                        .offset(y: CGFloat(list.selection - list.top) * h)
                        .animation(.spring(duration: 0.17, bounce: 0.18), value: list.selection - list.top)
                }
                VStack(spacing: 0) {
                    ForEach(screen.rows[list.range.clamped(to: 0..<screen.rows.count)]) { row in
                        RowView(pod: pod, row: row, selected: row.id == list.selection, tall: screen.tall).frame(height: h)
                    }
                    Spacer(minLength: 0)
                }
            }
            if list.count > list.visible { Scroller(list: list, light: pod.light) }
        }
        .padding(.top, 3 * u)
        .frame(height: 218 * u, alignment: .top)
        .offset(y: isTop ? CGFloat(-pod.strain) * 7 * u : 0)
        .animation(.spring(duration: 0.26, bounce: 0.35), value: pod.strain)
    }
}

private struct RowView: View {
    let pod: Pod
    let row: Row
    let selected: Bool
    let tall: Bool
    @Environment(\.u) private var u

    var body: some View {
        HStack(spacing: 8 * u) {
            if tall, let symbol = row.symbol {
                Image(systemName: symbol).font(.system(size: 16 * u, weight: .semibold)).foregroundStyle(selected ? engraved : lit)
                    .frame(width: 34 * u, height: 34 * u).padding(.leading, -3 * u)
            } else if tall {
                Cover(pod: pod, ref: row.art).frame(width: 34 * u, height: 34 * u).clipShape(.rect(cornerRadius: 2.5 * u))
                    .shadow(color: .black.opacity(0.5), radius: 1.2 * u, y: 0.8 * u).padding(.leading, -3 * u)
            }
            VStack(alignment: .leading, spacing: 1.5 * u) {
                Marquee(text: row.title, font: face(13 * u, selected ? .bold : .medium), active: selected)
                if tall, let s = row.subtitle, !s.isEmpty {
                    Text(s).font(face(10.5 * u, .regular)).foregroundStyle(selected ? engraved.opacity(0.72) : dim).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if let v = row.value { Text(v).font(face(12 * u, .regular)).foregroundStyle(selected ? engraved.opacity(0.75) : dim).lineLimit(1).fixedSize() }
            if let id = row.isCurrent, id == pod.now.track?.id { Image(systemName: "speaker.wave.2.fill").font(.system(size: 9 * u)) }
            if row.ticked { Image(systemName: "checkmark").font(.system(size: 10 * u, weight: .heavy)) }
            if row.opens { Image(systemName: "chevron.right").font(.system(size: 8 * u, weight: .heavy)).foregroundStyle(selected ? engraved.opacity(0.8) : dim.opacity(0.75)) }
        }
        .foregroundStyle(selected ? engraved : lit)
        // Cut into the metal, the letters catch light on their lower edge.
        .shadow(color: selected ? .white.opacity(0.55) : .clear, radius: 0, y: 0.6 * u)
        .padding(.leading, 13 * u).padding(.trailing, 12 * u)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Text that is too long waits a moment, then slides past, like the original.
private struct Marquee: View {
    let text: String
    let font: Font
    let active: Bool
    @State private var full: CGFloat = 0
    @State private var room: CGFloat = 0
    @State private var began = Date()
    @Environment(\.u) private var u

    var body: some View {
        let gap = 34 * u
        let slides = active && full > room + 1
        Text(text).font(font).lineLimit(1).opacity(slides ? 0 : 1)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { Text(text).font(font).fixedSize().hidden().onGeometryChange(for: CGFloat.self) { $0.size.width } action: { full = $0 } }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { room = $0 }
            .overlay(alignment: .leading) {
                if slides {
                    TimelineView(.animation) { t in
                        let loop = full + gap
                        let cycle = 1.4 + Double(loop / (32 * u))
                        let time = t.date.timeIntervalSince(began).truncatingRemainder(dividingBy: cycle)
                        HStack(spacing: gap) { Text(text); Text(text) }.font(font).fixedSize()
                            .offset(x: -CGFloat(max(time - 1.4, 0)) * 32 * u)
                    }
                    .frame(width: room, alignment: .leading).clipped()
                }
            }
            .onChange(of: active) { began = Date() }
            .onChange(of: text) { began = Date() }
    }
}

private struct Scroller: View {
    let list: ListWindow
    let light: Double
    @Environment(\.u) private var u
    var body: some View {
        GeometryReader { g in
            let share = CGFloat(list.visible) / CGFloat(list.count)
            let thumb = max(g.size.height * share, 18 * u)
            let progress = CGFloat(list.top) / CGFloat(max(list.count - list.visible, 1))
            Groove(shape: .capsule)
            Metal(shape: .capsule, light: light).frame(height: thumb).offset(y: (g.size.height - thumb) * progress)
        }
        .frame(width: 5 * u).padding(.trailing, 5 * u).padding(.vertical, 3 * u)
    }
}

private struct NoticeView: View {
    let pod: Pod
    let notice: Screen.Notice
    @Environment(\.u) private var u
    var body: some View {
        VStack(spacing: 7 * u) {
            if let art = notice.art {
                Cover(pod: pod, ref: art).frame(width: 104 * u, height: 104 * u).clipShape(.rect(cornerRadius: 4 * u))
                    .shadow(color: .black.opacity(0.8), radius: 9 * u, y: 5 * u).padding(.bottom, 7 * u)
                    .modifier(DropIn())
            }
            Text(notice.title).font(face(16 * u, .bold)).foregroundStyle(lit).lineLimit(2)
            Text(notice.detail).font(face(12.5 * u, .regular)).foregroundStyle(dim).lineSpacing(2.5 * u)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 34 * u).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
/// A new cover falls into place.
private struct DropIn: ViewModifier {
    @State private var down = false
    @Environment(\.u) private var u
    func body(content: Content) -> some View {
        content.offset(y: down ? 0 : -70 * u).scaleEffect(down ? 1 : 1.25).opacity(down ? 1 : 0)
            .onAppear { withAnimation(.spring(duration: 0.5, bounce: 0.3)) { down = true } }
    }
}

/// The gestures, on one screen.
private struct Guide: View {
    @Environment(\.u) private var u
    private let lines = [("arrow.up.and.down", "Scroll", "Turn the wheel"), ("cursorarrow.click", "Click, or swipe left", "Open"),
                         ("chevron.backward", "Swipe right, or Esc", "Go back"), ("playpause.fill", "Space", "Play or pause"),
                         ("keyboard", "Type a name", "Jump down a list"), ("ellipsis", "Right-click", "Colours, size, more")]
    var body: some View {
        VStack(spacing: 0) {
            ForEach(lines, id: \.1) { symbol, gesture, result in
                HStack(spacing: 10 * u) {
                    Image(systemName: symbol).font(.system(size: 11.5 * u, weight: .semibold)).foregroundStyle(dim).frame(width: 20 * u)
                    Text(gesture).font(face(12.5 * u, .bold)).foregroundStyle(lit)
                    Spacer(minLength: 0)
                    Text(result).font(face(12.5 * u, .regular)).foregroundStyle(dim)
                }.frame(height: 29 * u)
            }
            Spacer(minLength: 0)
            Text("Press the centre button when you are ready").font(face(11 * u, .regular)).foregroundStyle(dim).padding(.bottom, 11 * u)
        }.padding(.horizontal, 18 * u).padding(.top, 8 * u)
    }
}

private struct DropTarget: View {
    let light: Double
    @Environment(\.u) private var u
    var body: some View {
        ZStack {
            Color.black.opacity(0.86)
            VStack(spacing: 14 * u) {
                Metal(shape: .rect(cornerRadius: 8 * u), light: light).frame(width: 92 * u, height: 92 * u)
                    .overlay { Image(systemName: "arrow.down").font(.system(size: 34 * u, weight: .bold)).foregroundStyle(engraved).shadow(color: .white.opacity(0.55), radius: 0, y: 0.8 * u) }
                Text("Drop to Add").font(face(15 * u, .bold)).foregroundStyle(lit)
            }
        }
    }
}

private struct Loading: View {
    @Environment(\.u) private var u
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.08)) { t in
            let step = Int(t.date.timeIntervalSinceReferenceDate / 0.08) % 12
            ZStack {
                ForEach(0..<12, id: \.self) { i in
                    Capsule().fill(lit.opacity(0.12 + 0.75 * Double((i - step + 12) % 12) / 11))
                        .frame(width: 2.6 * u, height: 8 * u).offset(y: -11 * u).rotationEffect(.degrees(Double(i) * 30))
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: Artwork

struct Cover: View {
    let pod: Pod
    let ref: ArtRef?
    @State private var loaded: (ref: ArtRef, image: NSImage)?

    var body: some View {
        // The square stays put; a picture that is not square is cropped to it.
        Color.clear.overlay {
            if let image = ref.flatMap({ r in loaded?.ref == r ? loaded?.image : ArtStore.shared.cached(r) }) {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
            } else { blank }
        }
        .clipped()
        .task(id: ref) {
            guard let ref, let image = await ArtStore.shared.image(ref, from: pod.source), !Task.isCancelled else { return }
            loaded = (ref, image)
        }
    }
    private var blank: some View {
        GeometryReader { g in
            LinearGradient(colors: [Color(white: 0.20), Color(white: 0.11)], startPoint: .top, endPoint: .bottom)
            Image(systemName: "music.note").font(.system(size: g.size.width * 0.38)).foregroundStyle(Color(white: 0.34)).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The right half of the main menus: covers drifting past.
private struct Showcase: View {
    let pod: Pod
    @State private var index = 0
    @State private var drift = false
    @Environment(\.u) private var u

    var body: some View {
        let art = pod.covers.isEmpty ? pod.now.track?.art : pod.covers[index % pod.covers.count]
        ZStack {
            Color(white: 0.06)
            Cover(pod: pod, ref: art).id(art)
                .frame(width: (art == nil ? 152 : 268) * u, height: (art == nil ? 240 : 268) * u)
                .offset(x: art == nil ? 0 : (drift ? -44 : 40) * u, y: art == nil ? 0 : (drift ? 8 : -8) * u)
                .transition(.opacity)
        }
        .frame(width: 152 * u, height: 240 * u).clipped()
        // The picture lies a step lower than the menu.
        .overlay(alignment: .leading) { LinearGradient(colors: [.black.opacity(0.75), .clear], startPoint: .leading, endPoint: .trailing).frame(width: 16 * u) }
        .overlay(alignment: .leading) { Color.white.opacity(0.14).frame(width: max(0.6 * u, 0.5)).offset(x: -0.6 * u) }
        .onAppear { withAnimation(.easeInOut(duration: 11).repeatForever(autoreverses: true)) { drift = true } }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                withAnimation(.easeInOut(duration: 1)) { index += 1 }
            }
        }
    }
}

private struct Reflected<Content: View>: View {
    let height: CGFloat
    var share = 0.28
    @ViewBuilder var content: Content
    var body: some View {
        content.overlay(alignment: .top) {
            content.scaleEffect(y: -1)
                .mask { LinearGradient(stops: [.init(color: .clear, location: 1 - share), .init(color: .white.opacity(0.42), location: 1)], startPoint: .top, endPoint: .bottom).scaleEffect(y: -1) }
                .offset(y: height + 1)
        }
    }
}

// MARK: Now Playing

/// The cover's own colours, thrown on the panel behind it.
private struct Ambience: View {
    let pod: Pod
    @Environment(\.u) private var u
    var body: some View {
        let art = pod.now.track?.art
        ZStack {
            Cover(pod: pod, ref: art).id(art).transition(.opacity)
                .frame(width: 400 * u, height: 400 * u).blur(radius: 48 * u, opaque: true).saturation(1.35).opacity(0.62)
            LinearGradient(colors: [.black.opacity(0.42), .black.opacity(0.30), .black.opacity(0.72)], startPoint: .top, endPoint: .bottom)
        }
        .frame(width: 320 * u, height: 240 * u).clipped()
        .animation(.easeInOut(duration: 0.8), value: art)
    }
}

private struct NowPlaying: View {
    let pod: Pod
    @Environment(\.u) private var u

    var body: some View {
        if let t = pod.now.track {
            VStack(spacing: 0) {
                HStack(alignment: .center, spacing: 15 * u) {
                    Reflected(height: 130 * u) {
                        Cover(pod: pod, ref: t.art).frame(width: 130 * u, height: 130 * u)
                            .overlay { Rectangle().strokeBorder(.white.opacity(0.16), lineWidth: 0.6 * u) }
                    }
                    .rotation3DEffect(.degrees(13), axis: (0, 1, 0), anchor: .leading, perspective: 0.55)
                    .shadow(color: .black.opacity(0.55), radius: 9 * u, x: 3 * u, y: 5 * u)
                    VStack(alignment: .leading, spacing: 4 * u) {
                        Marquee(text: t.title, font: face(16 * u, .bold), active: true).foregroundStyle(lit)
                        Text(t.artist).font(face(12.5 * u)).foregroundStyle(lit.opacity(0.88)).lineLimit(2)
                        Text(t.album).font(face(12 * u, .regular)).foregroundStyle(lit.opacity(0.62)).lineLimit(2)
                        if let p = pod.now.place { Text("\(p.index) of \(p.count)").font(face(11 * u, .regular)).foregroundStyle(lit.opacity(0.62)).padding(.top, 5 * u) }
                        HStack(spacing: 7 * u) {
                            if pod.now.shuffle { Image(systemName: "shuffle") }
                            if pod.now.repeatMode != .off { Image(systemName: pod.now.repeatMode == .one ? "repeat.1" : "repeat") }
                        }.font(.system(size: 10.5 * u, weight: .bold)).foregroundStyle(lit.opacity(0.88)).padding(.top, 2 * u)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 18 * u).padding(.trailing, 12 * u).padding(.top, 13 * u)
                Spacer(minLength: 0)
                footer(t).frame(height: 24 * u).padding(.horizontal, 14 * u).padding(.bottom, 8 * u)
            }
        } else {
            NoticeView(pod: pod, notice: .init(title: "Nothing Playing", detail: "Pick something from Music, or press play to pick up where \(pod.source.kind.label) left off."))
        }
    }

    @ViewBuilder private func footer(_ t: Track) -> some View {
        switch pod.mode {
        case .progress, .scrub:
            TimelineView(.periodic(from: .now, by: 0.25)) { time in
                let at = pod.mode == .scrub ? pod.scrubTo : pod.now.position(at: time.date)
                let share = t.duration > 0 ? at / t.duration : 0
                HStack(spacing: 8 * u) {
                    Text(clock(at)).frame(width: 34 * u, alignment: .trailing)
                    Slider(share: share, knob: pod.mode == .scrub, light: pod.light)
                    Text("-" + clock(max(t.duration - at, 0))).frame(width: 36 * u, alignment: .leading)
                }
            }.font(face(11 * u)).monospacedDigit().foregroundStyle(lit.opacity(0.88))
        case .volume: Meter(level: pod.now.volume)
        case .shuffle: Switches(name: "Shuffle", options: ["Off", "Songs"], on: pod.now.shuffle ? 1 : 0, light: pod.light)
        case .repeating: Switches(name: "Repeat", options: pod.source.repeatModes.map(\.label), on: pod.source.repeatModes.firstIndex(of: pod.now.repeatMode) ?? 0, light: pod.light)
        }
    }
    private func clock(_ s: Double) -> String { String(format: "%d:%02d", Int(s) / 60, Int(s) % 60) }
}

/// The song's progress: metal filling a slot, or a turned knob while scrubbing.
private struct Slider: View {
    let share: Double
    let knob: Bool
    let light: Double
    @Environment(\.u) private var u
    var body: some View {
        GeometryReader { g in
            let w = g.size.width * min(max(share, 0), 1)
            ZStack(alignment: .leading) {
                Groove(shape: .capsule).frame(height: 6 * u)
                Metal(shape: .capsule, light: light).frame(width: max(w, 6 * u), height: 6 * u).opacity(knob ? 0.45 : 1)
                if knob {
                    Metal(shape: .circle, light: light)
                        .overlay { Circle().fill(LinearGradient(colors: [.black.opacity(0.30), .white.opacity(0.35)], startPoint: .top, endPoint: .bottom)).padding(3.2 * u) }
                        .frame(width: 15 * u, height: 15 * u).offset(x: min(max(w - 7.5 * u, 0), g.size.width - 15 * u))
                }
            }.frame(maxHeight: .infinity)
        }.frame(height: 16 * u)
    }
}

/// Volume as a row of lamps, one per three clicks or so of the wheel.
private struct Meter: View {
    let level: Int
    @Environment(\.u) private var u
    var body: some View {
        HStack(spacing: 9 * u) {
            Image(systemName: "speaker.fill")
            HStack(spacing: 0) {
                ForEach(0..<34, id: \.self) { i in
                    let on = Double(level) / 100 * 34 > Double(i) + 0.01
                    Capsule().fill(on ? lit : Color.black.opacity(0.55))
                        .shadow(color: on ? lit.opacity(0.55) : .clear, radius: 2 * u)
                        .frame(width: 2.6 * u, height: (6 + 8 * CGFloat(i) / 33) * u)
                    if i < 33 { Spacer(minLength: 0) }
                }
            }
            Image(systemName: "speaker.wave.3.fill")
        }.font(.system(size: 11 * u)).foregroundStyle(lit.opacity(0.88)).padding(.horizontal, 6 * u)
    }
}

private struct Switches: View {
    let name: String
    let options: [String]
    let on: Int
    let light: Double
    @Environment(\.u) private var u
    var body: some View {
        HStack(spacing: 11 * u) {
            Text(name).font(face(12 * u, .bold)).foregroundStyle(lit)
            HStack(spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.offset) { i, o in
                    Text(o).font(face(11.5 * u, i == on ? .bold : .medium)).foregroundStyle(i == on ? engraved : lit.opacity(0.7)).frame(width: 58 * u, height: 19 * u)
                }
            }
            .background(alignment: .leading) {
                Metal(shape: .rect(cornerRadius: 4.5 * u), light: light).padding(1.5 * u).frame(width: 58 * u).offset(x: CGFloat(on) * 58 * u)
                    .animation(.spring(duration: 0.22, bounce: 0.2), value: on)
            }
            .background { Groove(shape: .rect(cornerRadius: 5.5 * u)) }
        }
    }
}

// MARK: Cover Flow

private struct CoverFlow: View {
    let pod: Pod
    let screen: Screen
    @Environment(\.u) private var u

    var body: some View {
        let sel = screen.list.selection
        VStack(spacing: 0) {
            ZStack {
                ForEach(screen.rows[max(sel - 5, 0)..<min(sel + 6, screen.rows.count)]) { row in
                    let d = CGFloat(row.id - sel)
                    Reflected(height: 128 * u, share: 0.26) {
                        Cover(pod: pod, ref: row.art).frame(width: 128 * u, height: 128 * u)
                            .overlay { Rectangle().strokeBorder(.white.opacity(0.16), lineWidth: 0.6 * u) }
                    }
                    .overlay(alignment: .top) { Color.black.opacity(d == 0 ? 0 : min(0.18 + abs(d) * 0.13, 0.8)).frame(height: 128 * u) }
                    .rotation3DEffect(.degrees(d == 0 ? 0 : d < 0 ? 62 : -62), axis: (0, 1, 0), perspective: 0.6)
                    .scaleEffect(d == 0 ? 1 : 0.84)
                    .offset(x: d == 0 ? 0 : (d < 0 ? -1 : 1) * (84 + (abs(d) - 1) * 30) * u)
                    .shadow(color: .black.opacity(0.6), radius: 8 * u)
                    .zIndex(-Double(abs(d)))
                    .transition(.opacity)
                }
            }
            .frame(width: 320 * u, height: 170 * u, alignment: .center)
            .offset(x: pod.top === screen ? CGFloat(-pod.strain) * 10 * u : 0, y: -11 * u)
            // The floor falls into shade before the reflections run out.
            .mask { LinearGradient(stops: [.init(color: .white, location: 0.86), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom) }
            .animation(.spring(duration: 0.34, bounce: 0.06), value: sel)
            .animation(.spring(duration: 0.26, bounce: 0.35), value: pod.strain)
            VStack(spacing: 2 * u) {
                Text(screen.rows[safe: sel]?.title ?? "").font(face(13.5 * u, .bold)).foregroundStyle(lit)
                Text(screen.rows[safe: sel]?.subtitle ?? "").font(face(12 * u, .regular)).foregroundStyle(dim)
            }.lineLimit(1).padding(.horizontal, 20 * u)
            Spacer(minLength: 0)
        }
    }
}
