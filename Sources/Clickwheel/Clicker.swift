import AVFoundation

/// The wheel's tick. A handful of ready players, so fast spins never cut off.
@MainActor
final class Clicker {
    static let shared = Clicker()
    private var players: [AVAudioPlayer] = []
    private var next = 0
    private var last = 0.0
    init() {
        guard let url = Bundle.main.url(forResource: "tick", withExtension: "wav") else { return }
        players = (0..<6).compactMap { _ in try? AVAudioPlayer(contentsOf: url) }
        players.forEach { $0.volume = 0.22; $0.prepareToPlay() }
    }
    func tick() {
        let t = CACurrentMediaTime()
        guard !players.isEmpty, t - last > 0.02 else { return }
        last = t
        next = (next + 1) % players.count
        players[next].currentTime = 0
        players[next].play()
    }
}
