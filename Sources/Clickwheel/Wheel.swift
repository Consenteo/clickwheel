import Foundation

enum PodButton: String { case menu, next, prev, play, select }

/// Turns finger angles into detents. Angles are radians, clockwise positive.
struct WheelTracker {
    static let detent = 2 * Double.pi / 24
    static let slop = 7 * Double.pi / 180        // travel before a press becomes a scroll

    private var last: Double?
    private var lastTime: TimeInterval = 0
    private var carry = 0.0
    private var travel = 0.0
    private(set) var speed = 0.0                 // radians per second, smoothed
    private(set) var scrolling = false

    mutating func begin(angle: Double, time: TimeInterval) {
        self = WheelTracker()
        last = angle
        lastTime = time
    }

    /// Whole detents crossed since the previous call.
    mutating func move(to angle: Double, time: TimeInterval) -> Int {
        guard let last else { return 0 }
        var d = angle - last
        if d > .pi { d -= 2 * .pi } else if d < -.pi { d += 2 * .pi }
        self.last = angle
        let dt = max(time - lastTime, 1.0 / 240)
        lastTime = time
        speed = speed * 0.7 + abs(d) / dt * 0.3
        travel += d
        if !scrolling {
            guard abs(travel) > Self.slop else { return 0 }
            scrolling = true
        }
        carry += d
        let steps = Int(carry / Self.detent)
        carry -= Double(steps) * Self.detent
        return steps
    }

    /// Fast spins cover more rows, as on the real thing.
    static func acceleration(speed: Double, count: Int) -> Int {
        guard count > 30 else { return 1 }
        switch speed {
        case ..<7: return 1
        case ..<11: return 3
        case ..<16: return count > 200 ? 10 : 5
        default: return min(max(count / 40, 6), 60)
        }
    }

    /// Which legend an angle belongs to; 0 is straight up, clockwise.
    static func button(at angle: Double) -> PodButton {
        let quarter = Int((angle / (.pi / 2)).rounded())
        return [.menu, .next, .play, .prev][((quarter % 4) + 4) % 4]
    }
}

/// Two fingers on the trackpad. The first bit of travel decides whether they turn the
/// wheel or swipe across; after that the gesture keeps its meaning.
struct SwipeTracker {
    enum Axis { case undecided, along, across }
    enum Move: Equatable { case none, steps(Int), back, open }
    static let detent = 15.0        // points of travel per click
    static let lock = 5.0
    static let reach = 60.0         // travel that counts as a swipe

    private(set) var axis = Axis.undecided
    private var x = 0.0, y = 0.0, carry = 0.0, swiped = false

    /// `x` and `y` are how far the content would have scrolled. `sideways` makes left
    /// and right turn the wheel too, for Cover Flow.
    mutating func move(x dx: Double, y dy: Double, sideways: Bool) -> Move {
        x += dx; y += dy
        if axis == .undecided {
            guard max(abs(x), abs(y)) > Self.lock else { return .none }
            axis = abs(x) > abs(y) * 1.4 ? .across : .along
        }
        switch axis {
        case .undecided: return .none
        case .across where !sideways:
            guard !swiped, abs(x) > Self.reach else { return .none }
            swiped = true
            return x > 0 ? .back : .open
        case .across: carry -= dx
        case .along: carry -= dy
        }
        let steps = Int(carry / Self.detent)
        carry -= Double(steps) * Self.detent
        return .steps(steps)
    }
}

/// The highlighted row and the slice of rows on screen. The highlight walks to
/// the edge first, then the list moves underneath it.
struct ListWindow: Equatable {
    var count = 0
    var visible: Int
    private(set) var selection = 0
    private(set) var top = 0

    init(visible: Int, count: Int = 0) { self.visible = visible; self.count = count }

    var range: Range<Int> { top..<min(top + visible, max(count, top)) }

    @discardableResult
    mutating func move(by n: Int) -> Bool { select(selection + n) }

    @discardableResult
    mutating func select(_ i: Int) -> Bool {
        let new = min(max(i, 0), max(count - 1, 0))
        let changed = new != selection
        selection = new
        if new < top { top = new }
        if new >= top + visible { top = new - visible + 1 }
        top = min(max(top, 0), max(count - visible, 0))
        return changed
    }
}

/// Play order for things Music has no native playlist for (an album, an artist).
struct PlayQueue: Equatable {
    private(set) var order: [Track]
    private(set) var index: Int
    private let natural: [Track]

    init(_ tracks: [Track], startingAt track: Track, shuffled: Bool) {
        natural = tracks
        if shuffled {
            order = [track] + tracks.filter { $0.id != track.id }.shuffled()
            index = 0
        } else {
            order = tracks
            index = tracks.firstIndex { $0.id == track.id } ?? 0
        }
    }
    var current: Track { order[index] }
    func shuffled(_ on: Bool) -> PlayQueue { PlayQueue(natural, startingAt: current, shuffled: on) }

    /// The next track, or nil when the queue has run out.
    mutating func advance(_ mode: RepeatMode, byUser: Bool) -> Track? {
        if mode == .one && !byUser { return current }
        if index + 1 < order.count { index += 1 }
        else if mode == .all || (mode == .one && order.count > 1) { index = 0 }
        else { return nil }
        return current
    }
    mutating func back() -> Track {
        index = max(index - 1, 0)
        return current
    }
}
