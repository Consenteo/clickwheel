import AppKit

/// Sleeves for the invented albums: six motifs, each in two colourways.
enum DemoArt {
    private static let palettes: [[UInt32]] = [
        [0x1B2A49, 0xF26B4E, 0xF9B45C, 0xFCE3B4, 0x3A5683], [0xE9E2D0, 0x2F5D50, 0xD9653B, 0xE8A93A, 0x1D2B2A], [0x0F3D4C, 0x1F7A8C, 0x5FB3B3, 0xF2E8CF, 0xE07A5F],
        [0xF4EDE1, 0xD8412F, 0x1D4E89, 0xF0B429, 0x22223B], [0x5A1E12, 0xB5452A, 0xE38B4F, 0xF6D0A2, 0x2B0F0A], [0x0B1026, 0x3D5AFE, 0x9FB4FF, 0xF5C04A, 0x1A2352],
        [0x2A1A3E, 0xE05780, 0xFF9B85, 0xFFE1C6, 0x5C3D7A], [0x10151F, 0x8AA6A3, 0xEAE3D2, 0xD9A441, 0x34495E], [0x101B6B, 0x2B4BE0, 0x5E8BFF, 0xDDE7FF, 0xFF6B5E],
        [0xDDE3E1, 0x38618C, 0x35A7A0, 0xF2B5A7, 0x20304A], [0x14342B, 0x4F9D69, 0xBFD96B, 0xF7F3D7, 0xE86A4A], [0x1C1C1F, 0xE4572E, 0xF3A712, 0xF1EDE4, 0x5B5B66],
    ]
    static func cover(_ n: Int, title: String, artist: String) -> NSImage {
        NSImage(size: NSSize(width: 600, height: 600), flipped: true) { r in
            let p = palettes[n % 12].map { h in NSColor(red: CGFloat(h >> 16) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
            let twin = n % 12 >= 6
            func disc(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ c: NSColor) { c.setFill(); NSBezierPath(ovalIn: NSRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2)).fill() }
            p[0].setFill(); r.fill()
            switch n % 6 {
            case 0:         // a sun going down over water
                NSGradient(colors: [p[0], p[4], p[1]])!.draw(in: NSRect(x: 0, y: 0, width: 600, height: 390), angle: 90)
                disc(twin ? 200 : 340, 380, 135, p[2])
                p[0].setFill(); NSRect(x: 0, y: 390, width: 600, height: 210).fill()
                for i in 0..<9 { let w = CGFloat(260 - i * 24 + (i * 37) % 50); p[i % 2 == 0 ? 2 : 3].withAlphaComponent(0.9 - CGFloat(i) * 0.08).setFill(); NSRect(x: (twin ? 200 : 340) - w / 2 + CGFloat((i * 53) % 30) - 15, y: 402 + CGFloat(i * 20), width: w, height: 7).fill() }
            case 1:         // a garden of dots
                for x in 0..<9 { for y in 0..<7 { let s = sin(Double(x * (twin ? 5 : 3) + y * 7 + n)) * cos(Double(x - y * 2)); disc(CGFloat(60 + x * 60), CGFloat(180 + y * 60), 9 + 19 * CGFloat(abs(s)), p[1 + (x * 2 + y * 3 + n) % 4]) } }
            case 2:         // tides
                for i in 0..<7 {
                    let path = NSBezierPath(), top = 170 + CGFloat(i) * 62; path.move(to: NSPoint(x: 0, y: 600))
                    for x in stride(from: 0.0, through: 600, by: 6) { path.line(to: NSPoint(x: x, y: top + 26 * sin(x / (twin ? 62 : 88) + Double(i) * 1.1) + 10 * sin(x / 34 + Double(i)))) }
                    path.line(to: NSPoint(x: 600, y: 600)); path.close(); p[[1, 2, 3, 4, 2, 1, 0][i]].setFill(); path.fill()
                }
            case 3:         // nine small rooms
                for x in 0..<3 { for y in 0..<3 {
                    let cell = NSRect(x: 60 + CGFloat(x) * 160, y: 100 + CGFloat(y) * 160, width: 160, height: 160), k = (x * 5 + y * 3 + (twin ? 2 : 0)) % 4
                    p[1 + (x + y * 2) % 4].setFill(); cell.fill()
                    NSGraphicsContext.saveGraphicsState(); NSBezierPath(rect: cell).addClip()
                    disc(k % 2 == 0 ? cell.minX : cell.maxX, k < 2 ? cell.minY : cell.maxY, twin ? 110 : 160, p[1 + (x + y * 2 + 1 + k % 2) % 4])
                    NSGraphicsContext.restoreGraphicsState()
                } }
            case 4:         // overlapping suns
                for (i, c) in [(210.0, 330.0, 170.0), (390, 330, 170), (300, 450, 170), (300, 330, 60)].enumerated() { disc(c.0, c.1, c.2 * (twin ? 0.94 : 1), p[[1, 2, 3, 4][i]].withAlphaComponent(i == 3 ? 1 : 0.82)) }
            default:        // headlights
                for i in stride(from: 13, through: 1, by: -1) { disc(twin ? 600 : 300, 600, CGFloat(i) * 36, p[[1, 0, 2, 4, 3][(i + (twin ? 1 : 0)) % 5]]) }
            }
            let light = p[0].usingColorSpace(.sRGB)!.brightnessComponent < 0.7 ? p[3] : p[4]
            func type(_ s: String, _ size: CGFloat, _ weight: String, _ y: CGFloat) { (s as NSString).draw(at: NSPoint(x: 40, y: y), withAttributes: [.font: NSFont(name: weight, size: size)!, .foregroundColor: light, .kern: -0.5]) }
            if n % 6 != 3 { type(title, 46, "HelveticaNeue-Bold", 34); type(artist, 27, "HelveticaNeue", 90) } else { type(title, 34, "HelveticaNeue-Bold", 38) }
            return true
        }
    }
}
