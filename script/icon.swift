// swift script/icon.swift Resources/black-body.heic Resources/AppIcon.icns
import AppKit
let device = NSImage(contentsOfFile: CommandLine.arguments[1])!, out = CommandLine.arguments[2]
let set = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(getpid()).iconset")
try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
func png(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep); NSGraphicsContext.current!.imageInterpolation = .high
    let s = CGFloat(px) / 1024
    let tile = NSBezierPath(roundedRect: NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s), xRadius: 186 * s, yRadius: 186 * s)
    NSGradient(starting: NSColor(white: 0.98, alpha: 1), ending: NSColor(white: 0.80, alpha: 1))!.draw(in: tile, angle: -90)
    let h = 700 * s, w = h * device.size.width / device.size.height
    let shadow = NSShadow(); shadow.shadowBlurRadius = 28 * s; shadow.shadowOffset = NSSize(width: 0, height: -14 * s); shadow.shadowColor = .black.withAlphaComponent(0.45); shadow.set()
    let r = NSRect(x: (1024 * s - w) / 2, y: (1024 * s - h) / 2, width: w, height: h)
    device.draw(in: r)
    NSShadow().set()
    // lit screen
    let lcd = NSRect(x: r.minX + 0.0954 * w, y: r.maxY - (0.0592 + 0.3651) * h, width: 0.8093 * w, height: 0.3651 * h)
    NSGradient(starting: NSColor(white: 0.17, alpha: 1), ending: NSColor(white: 0.05, alpha: 1))!.draw(in: lcd, angle: -90)
    // the metal bar, two rows down
    for (row, alpha) in [(0, 0.30), (1, 1.0), (2, 0.30), (3, 0.30)] {
        let bh = lcd.height * 0.17, bar = NSRect(x: lcd.minX + lcd.width * 0.07, y: lcd.maxY - lcd.height * (0.10 + 0.21 * CGFloat(row)) - bh, width: lcd.width * (row == 1 ? 0.86 : 0.55), height: row == 1 ? bh : bh * 0.45).offsetBy(dx: 0, dy: row == 1 ? 0 : bh * 0.27)
        NSGradient(starting: NSColor(white: 0.97, alpha: alpha), ending: NSColor(white: 0.66, alpha: alpha))!.draw(in: NSBezierPath(roundedRect: bar, xRadius: bar.height * 0.25, yRadius: bar.height * 0.25), angle: -90)
    }
    return rep.representation(using: .png, properties: [:])!
}
for p in [16, 32, 128, 256, 512] { for k in [1, 2] { try! png(p * k).write(to: set.appendingPathComponent("icon_\(p)x\(p)\(k == 2 ? "@2x" : "").png")) } }
let t = Process(); t.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil"); t.arguments = ["-c", "icns", set.path, "-o", out]; try! t.run(); t.waitUntilExit()
try? FileManager.default.removeItem(at: set)
