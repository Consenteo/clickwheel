import AppKit
import SwiftUI

/// Where things are on the render, as fractions of its size. Written by ipod.py.
struct DeviceLayout: Decodable {
    var pixels: [CGFloat], millimetres: [CGFloat]
    var lcd: [CGFloat], glass: [CGFloat], wheel: [CGFloat], button: [CGFloat], wheelCrop: [CGFloat]

    static let shared: DeviceLayout = {
        let url = Bundle.main.url(forResource: "layout", withExtension: "json")!
        return try! JSONDecoder().decode(DeviceLayout.self, from: Data(contentsOf: url))
    }()
    var aspect: CGFloat { pixels[0] / pixels[1] }
    static func rect(_ f: [CGFloat], in s: CGSize) -> CGRect { CGRect(x: f[0] * s.width, y: f[1] * s.height, width: f[2] * s.width, height: f[3] * s.height) }
}

/// The whole iPod: one Blender render, the LCD on top of it, and the hands-on part.
final class DeviceView: NSView {
    private let pod: Pod
    private let spec = DeviceLayout.shared
    private let body = CALayer(), pressed = CALayer()
    private var images: [String: CGImage] = [:]
    private var lcd: NSHostingView<LCD>!

    private var tracker = WheelTracker()
    private var held: PodButton?
    private var holdTimer: Timer?
    private var didHold = false
    private var swipe = SwipeTracker()
    private var swipeScreen: Screen.ID?        // a glide ends when the screen changes
    private var twist = 0.0
    private let shine = Shine()

    init(pod: Pod) {
        self.pod = pod
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        for l in [body, pressed] {
            l.minificationFilter = .trilinear
            l.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
            layer!.addSublayer(l)
        }
        pressed.opacity = 0
        lcd = NSHostingView(rootView: LCD(pod: pod))
        lcd.sizingOptions = []
        addSubview(lcd)
        addSubview(shine)
        registerForDraggedTypes([.fileURL, .URL, .string])
        setAccessibilityRole(.group)
        setAccessibilityLabel("Clickwheel music player")
        applyFinish()
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    private func image(_ name: String) -> CGImage? {
        let key = "\(pod.finish.rawValue)-\(name)"
        if let i = images[key] { return i }
        guard let url = Bundle.main.url(forResource: key, withExtension: "heic"),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil), let i = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        images[key] = i
        return i
    }
    func applyFinish() {
        body.contents = image("body")
        shine.glints = (0..<5).map { image("glint-\($0)") }
        shine.dark = pod.finish.darkWheel
        shine.light(pod.light)
    }
    /// The room's light stays put while the iPod is carried around, so its reflection
    /// slides over the metal and the glass.
    func roomLight() {
        guard let window, let screen = window.screen ?? NSScreen.main else { return }
        let f = screen.frame
        let across = (window.frame.midX - f.minX) / f.width
        let toward = window.isVisible && bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
            ? (convert(window.mouseLocationOutsideOfEventStream, from: nil).x / bounds.width - 0.5) * 0.3 : 0
        light(1 - across + toward)
    }
    func light(_ t: Double) {
        pod.light = min(max(t, 0), 1)
        shine.light(pod.light)
    }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        body.frame = bounds
        pressed.frame = DeviceLayout.rect(spec.wheelCrop, in: bounds.size)
        CATransaction.commit()
        lcd.frame = backingAlignedRect(DeviceLayout.rect(spec.lcd, in: bounds.size), options: .alignAllEdgesNearest)
        shine.frame = bounds
    }

    // MARK: Wheel

    private enum Zone { case wheel(Double), button, body }
    private func zone(_ e: NSEvent) -> Zone {
        let p = convert(e.locationInWindow, from: nil)
        let w = DeviceLayout.rect(spec.wheel, in: bounds.size)
        let dx = p.x - w.midX, dy = p.y - w.midY, r = hypot(dx, dy)
        if r < w.width / 2 * (spec.button[2] / spec.wheel[2]) { return .button }
        return r < w.width / 2 ? .wheel(atan2(dx, -dy)) : .body
    }

    override func mouseDown(with e: NSEvent) {
        didHold = false
        switch zone(e) {
        case .body: window?.performDrag(with: e)
        case .button: down(.select)
        case .wheel(let a):
            tracker.begin(angle: a, time: e.timestamp)
            down(WheelTracker.button(at: a))
        }
    }
    override func mouseDragged(with e: NSEvent) {
        guard let held, held != .select, !didHold else { return }
        // Once a turn has started the finger may wander off the ring.
        let p = convert(e.locationInWindow, from: nil), w = DeviceLayout.rect(spec.wheel, in: bounds.size)
        let angle = atan2(p.x - w.midX, -(p.y - w.midY))
        let steps = tracker.move(to: angle, time: e.timestamp)
        if tracker.scrolling { holdTimer?.invalidate(); show(nil); shine.finger(at: angle) }
        pod.wake()
        spin(steps, speed: tracker.speed)
    }
    override func mouseUp(with e: NSEvent) {
        holdTimer?.invalidate()
        show(nil)
        if let held, !didHold, held == .select || !tracker.scrolling { pod.press(held) }
        held = nil
    }
    private func down(_ b: PodButton) {
        held = b
        show(b)
        holdTimer?.invalidate()
        holdTimer = .scheduledTimer(withTimeInterval: 0.7, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, b != .select else { return t.invalidate() }
                self.didHold = true
                self.pod.hold(b)
                if b == .menu || b == .play { t.invalidate() }
            }
        }
    }
    private func show(_ b: PodButton?) {
        CATransaction.begin()
        CATransaction.setAnimationDuration(b == nil ? 0.12 : 0.03)
        if let b { pressed.contents = image("press-\(b.rawValue)") }
        pressed.opacity = b == nil ? 0 : 1
        CATransaction.commit()
    }

    /// Turns the wheel; false once the list has nowhere left to go.
    @discardableResult private func spin(_ steps: Int, speed: Double) -> Bool {
        guard steps != 0 else { return true }
        if pod.turn(steps, speed: speed) { return true }
        if pod.coasts { pod.endStop(steps.signum()) }
        return false
    }

    override func scrollWheel(with e: NSEvent) {
        let dx = Double(e.scrollingDeltaX), dy = Double(e.scrollingDeltaY)
        guard e.hasPreciseScrollingDeltas else {
            let step = dy < 0 ? 1 : dy > 0 ? -1 : 0
            if step != 0 { shine.nudge(by: Double(step) * WheelTracker.detent) }
            spin(step, speed: abs(dy) * 2)
            return
        }
        if e.phase == .began || e.phase == .mayBegin { swipe = SwipeTracker(); swipeScreen = pod.top.id; pod.wake() }
        if !e.momentumPhase.isEmpty {
            // Let go mid-flick and a list keeps ticking past, slower and slower.
            guard pod.coasts, swipeScreen == pod.top.id, !e.momentumPhase.contains(.ended) else { return }
        }
        switch swipe.move(x: dx, y: dy, sideways: pod.top.kind == .coverFlow) {
        case .none: break
        case .back: tap(.menu)
        case .open: pod.open()
        case .steps(let n):
            let travel = swipe.axis == .across ? dx : dy
            shine.nudge(by: -travel / SwipeTracker.detent * WheelTracker.detent)
            if !spin(n, speed: abs(travel) / 3), pod.coasts { swipeScreen = nil }
        }
    }
    /// Two fingers twisting on the trackpad are two fingers on the wheel.
    override func rotate(with e: NSEvent) {
        if e.phase == .began { twist = 0; pod.wake() }
        let turn = -Double(e.rotation) * .pi / 180
        shine.nudge(by: turn)
        twist += turn
        let steps = Int(twist / WheelTracker.detent)
        twist -= Double(steps) * WheelTracker.detent
        spin(steps, speed: 0)
    }

    override func updateTrackingAreas() {
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        super.updateTrackingAreas()
    }
    override func mouseMoved(with e: NSEvent) { roomLight() }
    override func mouseExited(with e: NSEvent) { roomLight() }

    // MARK: Dropping music in

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let board = sender.draggingPasteboard
        guard !SpotifyLink.find(on: board).isEmpty || Self.files(on: board).contains(where: FilesSource.isMusic) else { return [] }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        pod.wake()
        pod.dropping = true
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { pod.dropping = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { pod.dropping = false }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { accept(sender.draggingPasteboard) }
    @objc func paste(_ sender: Any?) { if !accept(.general) { NSSound.beep() } }
    @discardableResult func accept(_ board: NSPasteboard) -> Bool {
        pod.dropping = false
        let files = Self.files(on: board).filter(FilesSource.isMusic)
        guard files.isEmpty else { pod.add(files: files); return true }
        let links = SpotifyLink.find(on: board)
        pod.add(links)
        return !links.isEmpty
    }

    private static func files(on board: NSPasteboard) -> [URL] {
        board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    // MARK: Keyboard

    override func keyDown(with e: NSEvent) {
        switch e.specialKey {
        case .upArrow?: shine.nudge(by: -WheelTracker.detent); spin(-1, speed: e.isARepeat ? 8 : 0)
        case .downArrow?: shine.nudge(by: WheelTracker.detent); spin(1, speed: e.isARepeat ? 8 : 0)
        case .rightArrow? where e.modifierFlags.contains(.command): tap(.next)
        case .leftArrow? where e.modifierFlags.contains(.command): tap(.prev)
        case .rightArrow?, .carriageReturn?, .enter?: tap(.select)
        case .leftArrow?, .delete?, .backspace?: tap(.menu)
        default:
            switch e.keyCode {
            case 53: tap(.menu)
            case 49 where !pod.isTyping: tap(.play)
            default:
                guard e.modifierFlags.isDisjoint(with: [.command, .control, .option]), let s = e.characters, s.allSatisfy({ $0.isLetter || $0.isNumber || $0 == " " }), !s.isEmpty else { return super.keyDown(with: e) }
                pod.type(s)
            }
        }
    }
    func tap(_ b: PodButton) {
        show(b)
        pod.press(b)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.09) { [weak self] in self?.show(nil) }
    }

    // MARK: Right-click

    override func menu(for event: NSEvent) -> NSMenu? {
        let m = NSMenu()
        fill(m)
        m.addItem(.separator())
        m.addItem(ClosureItem("Quit Clickwheel") { NSApp.terminate(nil) })
        return m
    }
    /// The same menu serves the right click and the menu bar.
    func fill(_ m: NSMenu) {
        func item(_ title: String, on: Bool = false, _ run: @escaping () -> Void) -> NSMenuItem {
            let i = ClosureItem(title, run); i.state = on ? .on : .off; return i
        }
        func sub(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
            let i = NSMenuItem(title: title, action: nil, keyEquivalent: ""), s = NSMenu(); s.items = items; i.submenu = s; return i
        }
        let pod = pod
        m.removeAllItems()
        if let t = pod.now.track {
            m.addItem(item(pod.now.state == .playing ? "Pause" : "Play") { [weak self] in self?.tap(.play) })
            m.addItem(item("Next Song") { [weak self] in self?.tap(.next) })
            m.addItem(item("Previous Song") { [weak self] in self?.tap(.prev) })
            if pod.source.kind == .spotify, let id = t.id.split(separator: ":").last, t.id.hasPrefix("spotify:track:") {
                m.addItem(item("Copy Song Link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString("https://open.spotify.com/track/\(id)", forType: .string) })
                m.addItem(item("Show in Spotify") { NSWorkspace.shared.open(URL(string: t.id)!) })
            } else if pod.source.kind == .files {
                m.addItem(item("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: t.id)]) })
            }
            m.addItem(.separator())
        }
        m.addItem(item("Add Music Files…") { [weak self] in self?.chooseFiles() })
        m.addItem(item("Paste Spotify Link") { [weak self] in self?.paste(nil) })
        if let row = pod.removable { m.addItem(item("Remove “\(row.title)”") { pod.removeSelected() }) }
        m.addItem(.separator())
        m.addItem(sub("Music From", SourceKind.choices.map { k in item(k.label, on: pod.source.kind == k) { pod.switchSource(to: k) } }))
        m.addItem(sub("Finish", Finish.allCases.map { f in
            let i = item(f.label, on: pod.finish == f) { pod.finish = f }
            i.image = NSImage(size: NSSize(width: 14, height: 14), flipped: false) { r in
                let dot = NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1))
                f.swatch.setFill(); dot.fill(); NSColor.black.withAlphaComponent(0.25).setStroke(); dot.stroke()
                return true
            }
            return i
        }))
        m.addItem(sub("Size", PodSize.allCases.map { s in item(s.label, on: pod.size == s) { pod.size = s } }))
        m.addItem(item("Keep on Top", on: pod.onTop) { pod.onTop.toggle() })
        m.addItem(.separator())
        m.addItem(item("Controls") { if pod.top.kind != .guide { pod.push(pod.guide()) } })
        if pod.source.kind == .spotify { m.addItem(item("Full Spotify Library…") { pod.onConnectSpotify() }) }
    }
    private func chooseFiles() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.audio, .folder]
        panel.message = "Choose songs, or whole folders. They stay where they are."
        panel.prompt = "Add"
        NSApp.activate()
        if panel.runModal() == .OK { pod.add(files: panel.urls) }
    }
}
extension DeviceView: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu) }
}

/// Everything light does on top of the device: rendered glints on the metal, a sweep
/// across the glass, and the sheen under a finger on the wheel.
private final class Shine: NSView {
    private let spec = DeviceLayout.shared
    private let layers = (0..<5).map { _ in CALayer() }
    private let glass = CALayer(), sweep = CAGradientLayer(), haze = CAGradientLayer()
    private let ring = CALayer(), ringMask = CAShapeLayer(), touch = CAGradientLayer()
    private var angle = 0.0
    private var lift: Timer?

    var glints: [CGImage?] = [] { didSet { quietly { for (l, i) in zip(layers, glints) { l.contents = i } } } }
    var dark = true { didSet { quietly { paint() } } }

    override var isFlipped: Bool { true }
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for l in layers { l.minificationFilter = .trilinear; l.opacity = 0; layer!.addSublayer(l) }
        glass.masksToBounds = true
        haze.startPoint = .init(x: 0.2, y: 0); haze.endPoint = .init(x: 0.45, y: 1)
        haze.colors = [0.075, 0.02, 0].map { NSColor(white: 1, alpha: $0).cgColor }; haze.locations = [0, 0.45, 0.75]
        // Leans like the strip light that made the glints.
        sweep.startPoint = .init(x: 0, y: 0.38); sweep.endPoint = .init(x: 1, y: 0.62)
        sweep.colors = [0, 0.015, 0.10, 0.12, 0.05, 0.02, 0].map { NSColor(white: 1, alpha: $0).cgColor }
        sweep.locations = [0.28, 0.40, 0.47, 0.52, 0.56, 0.66, 0.78]
        glass.addSublayer(haze); glass.addSublayer(sweep)
        layer!.addSublayer(glass)
        touch.type = .conic
        touch.startPoint = .init(x: 0.5, y: 0.5); touch.endPoint = .init(x: 0.5, y: 0)
        ringMask.fillRule = .evenOdd
        ring.mask = ringMask; ring.opacity = 0
        ring.addSublayer(touch)
        layer!.addSublayer(ring)
        paint()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func quietly(_ body: () -> Void) { CATransaction.begin(); CATransaction.setDisableActions(true); body(); CATransaction.commit() }
    private func paint() {
        let peak = dark ? NSColor(white: 1, alpha: 0.20) : NSColor(white: 0, alpha: 0.13)
        let mid = peak.withAlphaComponent(peak.alphaComponent * 0.4), none = peak.withAlphaComponent(0)
        touch.colors = [peak, mid, none, none, mid, peak].map(\.cgColor)
        touch.locations = [0, 0.06, 0.17, 0.83, 0.94, 1]
    }
    override func layout() {
        super.layout()
        quietly {
            layers.forEach { $0.frame = bounds }
            glass.frame = DeviceLayout.rect(spec.glass, in: bounds.size)
            glass.cornerRadius = glass.bounds.width * 0.03
            haze.frame = glass.bounds
            sweep.bounds = CGRect(x: 0, y: 0, width: glass.bounds.width * 1.5, height: glass.bounds.height)
            ring.frame = DeviceLayout.rect(spec.wheel, in: bounds.size)
            touch.frame = ring.bounds
            let path = CGMutablePath(), hole = ring.bounds.width * (1 - spec.button[2] / spec.wheel[2]) / 2
            path.addEllipse(in: ring.bounds.insetBy(dx: 1, dy: 1)); path.addEllipse(in: ring.bounds.insetBy(dx: hole - 1, dy: hole - 1))
            ringMask.frame = ring.bounds; ringMask.path = path
        }
        light(at)
    }

    private var at = 0.5
    func light(_ t: Double) {
        at = t
        let p = 0.35 + t * 3.3
        CATransaction.begin(); CATransaction.setAnimationDuration(0.22); CATransaction.setAnimationTimingFunction(.init(name: .easeOut))
        for (i, l) in layers.enumerated() { l.opacity = Float(max(0, 1 - abs(Double(i) - p))) }
        sweep.position = CGPoint(x: glass.bounds.width * (0.05 + 0.9 * t), y: glass.bounds.midY)
        CATransaction.commit()
    }
    func nudge(by a: Double) { finger(at: angle + a) }
    func finger(at a: Double) {
        angle = a
        quietly { touch.setAffineTransform(.init(rotationAngle: a)) }
        ring.opacity = 1
        lift?.invalidate()
        lift = .scheduledTimer(withTimeInterval: 0.35, repeats: false) { [ring] _ in
            CATransaction.begin(); CATransaction.setAnimationDuration(0.5); ring.opacity = 0; CATransaction.commit()
        }
    }
}

final class ClosureItem: NSMenuItem {
    private let run: () -> Void
    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }
    required init(coder: NSCoder) { fatalError() }
    @objc private func fire() { run() }
}

/// No title bar, no background: only the pixels of the device exist.
final class DeviceWindow: NSWindow {
    init(content: NSView, size: CGSize) {
        super.init(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .miniaturizable], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        title = "Clickwheel"
        contentView = content
        collectionBehavior = [.fullScreenAuxiliary]
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}
