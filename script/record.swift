// swift script/record.swift <window number> <seconds> <fps> out.mov
// Films one window with its transparency, for the README. Needs ffmpeg.
import AppKit
import ScreenCaptureKit

let args = CommandLine.arguments, id = CGWindowID(args[1])!, seconds = Double(args[2])!, fps = Int32(args[3])!, out = args[4]

final class Film: NSObject, SCStreamOutput {
    var latest: CVPixelBuffer?
    func stream(_ s: SCStream, didOutputSampleBuffer b: CMSampleBuffer, of t: SCStreamOutputType) { if let i = b.imageBuffer { latest = i } }
}
_ = NSApplication.shared
let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
let window = content.windows.first { $0.windowID == id }!
let c = SCStreamConfiguration(), w = Int(window.frame.width) * 2, h = Int(window.frame.height) * 2
c.width = w; c.height = h; c.pixelFormat = kCVPixelFormatType_32BGRA; c.minimumFrameInterval = CMTime(value: 1, timescale: fps * 2); c.showsCursor = false; c.backgroundColor = .clear; c.ignoreShadowsSingleWindow = true
let queue = DispatchQueue(label: "film"), film = Film()
let stream = SCStream(filter: SCContentFilter(desktopIndependentWindow: window), configuration: c, delegate: nil)
try stream.addStreamOutput(film, type: .screen, sampleHandlerQueue: queue)
let ff = Process(), pipe = Pipe()
ff.executableURL = URL(filePath: "/usr/bin/env")
ff.arguments = ["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "bgra", "-s", "\(w)x\(h)", "-r", "\(fps)", "-i", "-", "-c:v", "qtrle", out]
ff.standardInput = pipe
try ff.run()
try await stream.startCapture()
while queue.sync(execute: { film.latest }) == nil { try await Task.sleep(for: .milliseconds(10)) }
let start = ContinuousClock.now
for i in 0..<Int(seconds * Double(fps)) {
    try await Task.sleep(until: start + .seconds(Double(i) / Double(fps)))
    let b = queue.sync { film.latest! }
    CVPixelBufferLockBaseAddress(b, .readOnly)
    let row = CVPixelBufferGetBytesPerRow(b), base = CVPixelBufferGetBaseAddress(b)!
    var frame = Data(capacity: w * h * 4)
    for y in 0..<h { frame.append(Data(bytes: base + y * row, count: w * 4)) }
    CVPixelBufferUnlockBaseAddress(b, .readOnly)
    pipe.fileHandleForWriting.write(frame)
}
try await stream.stopCapture()
try pipe.fileHandleForWriting.close(); ff.waitUntilExit()
