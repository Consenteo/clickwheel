import AppKit

/// Drives the app from the command line for screenshots and smoke tests:
///   Clickwheel --demo --script "select,down:3,select,wait:1,mark:list"
/// `mark` prints the window number and holds still for a second.
@MainActor
enum TestScript {
    static func runIfAsked(pod: Pod, device: DeviceView, window: NSWindow) {
        guard let i = CommandLine.arguments.firstIndex(of: "--script"), let script = CommandLine.arguments[safe: i + 1] else { return }
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            for step in script.split(separator: ",") {
                let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
                let n = parts.count > 1 ? parts[1] : "1"
                switch parts[0] {
                case "wait": try? await Task.sleep(for: .seconds(Double(n) ?? 1))
                case "down": for _ in 0..<(Int(n) ?? 1) { pod.turn(1, speed: 0) }
                case "up": for _ in 0..<(Int(n) ?? 1) { pod.turn(-1, speed: 0) }
                case "spin": pod.turn(Int(n) ?? 1, speed: 12)
                case "scroll": scroll(device, x: 0, y: Double(n) ?? 0)
                case "flick": scroll(device, x: 0, y: Double(n) ?? 0, glide: true)
                case "type": for c in n { pod.type(String(c)) }
                case "files": pod.add(files: n.split(separator: "|").map { URL(filePath: String($0)) })
                case "finish": pod.finish = Finish(rawValue: n) ?? .black
                case "size": pod.size = PodSize(rawValue: n) ?? .medium
                case "top": pod.hold(.menu)
                case "guide": pod.push(pod.guide())
                case "remove": pod.removeSelected()
                case "menu-items": let m = NSMenu(); device.fill(m); print("MENU \(m.items.map(\.title))"); fflush(stdout)
                case "swipe": scroll(device, x: Double(n) ?? 0, y: 0)
                case "light": device.light(Double(n) ?? 0.5)
                case "hover": pod.dropping = n == "1"
                case "drop":
                    let board = NSPasteboard(name: .init("clickwheel.test")); board.clearContents(); board.setString(n, forType: .string)
                    print("DROP accepted \(device.accept(board))"); fflush(stdout)
                case "spinwheel": drag(device, window, degrees: Double(n) ?? 90)
                case "volume": do { try await pod.source.setVolume(Int(n) ?? 10) } catch { print("ERROR volume \(error)") }
                case "connect": pod.onConnectSpotify(); try? await Task.sleep(for: .seconds(1)); print("MARK setup \(NSApp.windows.first { $0.title == "Full Spotify Library" }?.windowNumber ?? 0)"); fflush(stdout); try? await Task.sleep(for: .seconds(1))
                case "hold": if let b = PodButton(rawValue: n) { pod.hold(b) }
                case "mark":
                    print("MARK \(n) \(window.windowNumber)"); fflush(stdout)
                    try? await Task.sleep(for: .seconds(1))
                case "state":
                    let p = pod.now
                    print("STATE \(pod.top.title) sel=\(pod.top.list.selection)/\(pod.top.rows.count) \(p.state) track=\(p.track?.title ?? "-") at=\(Int(p.position(at: Date()))) vol=\(p.volume) shuffle=\(p.shuffle) repeat=\(p.repeatMode) notice=\(pod.top.notice?.title ?? "-")"); fflush(stdout)
                case "quit": NSApp.terminate(nil)
                default: if let b = PodButton(rawValue: parts[0]) { device.tap(b) }
                }
                try? await Task.sleep(for: .milliseconds(120))
            }
        }
    }
    /// Trackpad events, twelve per gesture, optionally followed by a dying glide.
    private static func scroll(_ device: DeviceView, x: Double, y: Double, glide: Bool = false) {
        func send(_ dx: Double, _ dy: Double, phase: Int64, momentum: Int64) {
            guard let c = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0) else { return }
            c.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            c.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            c.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            if let e = NSEvent(cgEvent: c) { device.scrollWheel(with: e) }
        }
        send(0, 0, phase: 1, momentum: 0)
        for _ in 0..<12 { send(x / 12, y / 12, phase: 2, momentum: 0) }
        send(0, 0, phase: 4, momentum: 0)
        guard glide else { return }
        var v = y / 12
        while abs(v) > 1 { send(0, v, phase: 0, momentum: 2); v *= 0.9 }
        send(0, 0, phase: 0, momentum: 3)
    }
    /// Real mouse events around the ring, through the window's own dispatch.
    private static func drag(_ device: DeviceView, _ window: NSWindow, degrees: Double) {
        let w = DeviceLayout.rect(DeviceLayout.shared.wheel, in: device.bounds.size)
        func send(_ type: NSEvent.EventType, _ deg: Double, _ t: Double) {
            let a = deg * .pi / 180, r = w.width * 0.36
            let p = device.convert(NSPoint(x: w.midX + r * sin(a), y: w.midY - r * cos(a)), to: nil)
            if let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: t, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(e) }
        }
        send(.leftMouseDown, 45, 0)
        let n = max(Int(abs(degrees) / 3), 1)
        for k in 1...n { send(.leftMouseDragged, 45 + degrees * Double(k) / Double(n), Double(k) * 0.02) }
        send(.leftMouseUp, 45 + degrees, Double(n) * 0.02 + 0.02)
    }
}
