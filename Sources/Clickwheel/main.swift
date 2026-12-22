import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var pod: Pod!
    private var device: DeviceView!
    private var window: DeviceWindow!
    private var setup: NSWindow?
    private let player = NSMenu(title: "Player")

    func applicationDidFinishLaunching(_ n: Notification) {
        pod = Pod(source: Pod.preferredSource())
        device = DeviceView(pod: pod)
        window = DeviceWindow(content: device, size: size())
        if store !== UserDefaults.standard { window.center() } else {
            if !window.setFrameUsingName("Device", force: true) { window.center() }
            window.setFrameAutosaveName("Device")
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: window, queue: .main) { [device] _ in
            MainActor.assumeIsolated { device?.roomLight() }
        }
        pod.onLook = { [weak self] in self?.applyLook() }
        pod.onConnectSpotify = { [weak self] in self?.showSetup() }
        applyLook()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(device)
        device.roomLight()
        NSApp.activate()
        player.delegate = device
        TestScript.runIfAsked(pod: pod, device: device, window: window)
    }

    private func size() -> CGSize {
        let layout = DeviceLayout.shared
        let screen = window?.screen ?? NSScreen.main ?? NSScreen.screens[0]
        let height: CGFloat
        switch pod.size {
        case .actual:
            let id = screen.deviceDescription[.init("NSScreenNumber")] as? CGDirectDisplayID ?? CGMainDisplayID()
            let mm = CGDisplayScreenSize(id).height
            height = mm > 0 ? layout.millimetres[1] * screen.frame.height / mm : 500
        case .medium: height = 680
        case .large: height = 860
        }
        let h = min(height, screen.visibleFrame.height - 8).rounded()
        return CGSize(width: (h * layout.aspect).rounded(), height: h)
    }
    private func applyLook() {
        device.applyFinish()
        window.level = pod.onTop ? .floating : .normal
        let s = size(), old = window.frame
        if old.size != s {
            // Grow around the middle, but stay on the screen.
            var f = CGRect(x: old.midX - s.width / 2, y: old.midY - s.height / 2, width: s.width, height: s.height)
            if let v = window.screen?.visibleFrame {
                f.origin.x = min(max(f.minX, v.minX), max(v.maxX - f.width, v.minX))
                f.origin.y = min(max(f.minY, v.minY), max(v.maxY - f.height, v.minY))
            }
            window.setFrame(f, display: true)
        }
        DispatchQueue.main.async { [window] in window?.invalidateShadow() }
    }

    private func showSetup() {
        if setup == nil {
            let view = SpotifySetup { [weak self] in
                self?.setup?.close()
                self?.pod.switchSource(to: .spotify)
                self?.pod.libraryChanged()
            }
            let w = NSWindow(contentViewController: NSHostingController(rootView: view))
            w.title = "Full Spotify Library"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            setup = w
        }
        setup?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func applicationShouldHandleReopen(_ s: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        return false
    }

    func buildMenu() {
        let bar = NSMenu()
        let app = NSMenu(), edit = NSMenu(title: "Edit"), win = NSMenu(title: "Window"), help = NSMenu(title: "Help")
        app.addItem(withTitle: "About Clickwheel", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Clickwheel", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Clickwheel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        help.addItem(ClosureItem("Clickwheel on GitHub") { NSWorkspace.shared.open(Pod.home) })
        help.addItem(ClosureItem("Report a Problem") { NSWorkspace.shared.open(Pod.home.appending(path: "issues")) })
        for m in [app, edit, player, win, help] { let i = NSMenuItem(title: m.title, action: nil, keyEquivalent: ""); i.submenu = m; bar.addItem(i) }
        NSApp.mainMenu = bar
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.setActivationPolicy(.regular)
    app.delegate = delegate
    delegate.buildMenu()
    withExtendedLifetime(delegate) { app.run() }
}
