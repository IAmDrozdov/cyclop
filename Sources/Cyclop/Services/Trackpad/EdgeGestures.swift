import Foundation

/// A side of the trackpad.
enum TrackpadEdge: String, CaseIterable, Sendable {
    case left, right, top, bottom

    /// The finger slides up and down on the left and right edges, sideways on the other two.
    var isVertical: Bool { self == .left || self == .right }
}

enum TrackpadCorner: String, CaseIterable, Sendable {
    case topLeft, topRight, bottomLeft, bottomRight
}

/// One finger on the trackpad, in millimetres from the bottom-left corner.
struct TrackpadTouch: Equatable, Sendable {
    var id: Int32
    var x: Double
    var y: Double
    /// Axes of the contact ellipse in millimetres; zero when the device reports none.
    var major: Double = 0
    var minor: Double = 0
}

/// Every finger that is down at one moment; none after the last one lifts.
struct TrackpadFrame: Equatable, Sendable {
    var touches: [TrackpadTouch]
    var time: Double
    var width: Double
    var height: Double
}

enum EdgeEvent: Equatable, Sendable {
    /// The finger is sliding along an edge that has an action.
    case began(TrackpadEdge)
    /// Millimetres since the last event, up or right positive.
    case moved(TrackpadEdge, Double)
    case ended(TrackpadEdge)
    case doubleTapped(TrackpadCorner)
}

/// Tells a slide along an edge and a double tap in a corner from ordinary pointing.
/// A pure state machine: frames in, events out. See docs/architecture.md, "Trackpad edges".
struct EdgeRecognizer: Sendable {
    struct Setup: Equatable, Sendable {
        /// Width of the strip a slide has to start in, in millimetres.
        var stripWidth: Double = 8
        var edges: Set<TrackpadEdge> = []
        var corners: Set<TrackpadCorner> = []
    }

    /// Travel that decides between a slide and pointing.
    static let decisionTravel = 3.0
    /// How many times further along the edge than across it a slide has to go.
    static let straightness = 2.0
    static let cornerSize = 14.0
    static let tapDuration = 0.25
    static let tapPause = 0.35
    static let tapTravel = 2.0
    /// A contact this wide or this long is a palm.
    static let palmWidth = 12.0
    static let palmLength = 18.0

    var setup = Setup()

    private enum State {
        case idle
        /// One finger came down in a strip or a corner and has not said yet what it wants.
        case watching(Landing)
        case sliding(TrackpadEdge, id: Int32, last: Double)
        /// Nothing counts until every finger is up.
        case ignoring
    }

    private struct Landing {
        var touch: TrackpadTouch
        var time: Double
        var edges: [TrackpadEdge]
        var corner: TrackpadCorner?
        /// The furthest the finger has been from where it landed.
        var travel = 0.0
    }

    private var state = State.idle
    private var lastTap: (corner: TrackpadCorner, time: Double)?

    /// Whether a touch that may still become a gesture is down.
    var isWatching: Bool { if case .watching = state { true } else { false } }
    var isSliding: Bool { if case .sliding = state { true } else { false } }

    /// `isBlocked` is asked when a finger lands in a strip or a corner and on every frame after:
    /// true while a mouse button is down, and at the landing also right after typing.
    mutating func handle(_ frame: TrackpadFrame, isBlocked: (_ landing: Bool) -> Bool) -> [EdgeEvent] {
        guard let touch = frame.touches.first else { return lift(at: frame.time) }
        guard frame.touches.count == 1, !Self.isPalm(touch) else { return cancel() }

        switch state {
        case .ignoring:
            return []

        case .idle:
            let edges = setup.edges.filter { distance(of: touch, to: $0, in: frame) <= setup.stripWidth }
            let corner = corner(of: touch, in: frame)
            guard !edges.isEmpty || corner != nil, !isBlocked(true) else {
                state = .ignoring
                return []
            }
            state = .watching(Landing(touch: touch, time: frame.time, edges: Array(edges), corner: corner))
            return []

        case .watching(var landing):
            guard touch.id == landing.touch.id, !isBlocked(false) else { return cancel() }
            let dx = touch.x - landing.touch.x, dy = touch.y - landing.touch.y
            guard max(abs(dx), abs(dy)) >= Self.decisionTravel else {
                landing.travel = max(landing.travel, hypot(dx, dy))
                state = .watching(landing)
                return []
            }
            let vertical = abs(dy) > abs(dx)
            let along = vertical ? abs(dy) : abs(dx), across = vertical ? abs(dx) : abs(dy)
            guard along >= across * Self.straightness,
                  let edge = landing.edges.first(where: { $0.isVertical == vertical }) else { return cancel() }
            state = .sliding(edge, id: touch.id, last: vertical ? touch.y : touch.x)
            return [.began(edge)]

        case .sliding(let edge, let id, let last):
            guard touch.id == id, !isBlocked(false) else { return cancel() }
            let position = edge.isVertical ? touch.y : touch.x
            guard position != last else { return [] }
            state = .sliding(edge, id: id, last: position)
            return [.moved(edge, position - last)]
        }
    }

    /// Ends whatever is under way and waits for the fingers to lift.
    mutating func cancel() -> [EdgeEvent] {
        defer { state = .ignoring }
        lastTap = nil
        if case .sliding(let edge, _, _) = state { return [.ended(edge)] }
        return []
    }

    private mutating func lift(at time: Double) -> [EdgeEvent] {
        defer { state = .idle }
        switch state {
        case .sliding(let edge, _, _):
            lastTap = nil
            return [.ended(edge)]
        case .watching(let landing):
            guard let corner = landing.corner, time - landing.time <= Self.tapDuration,
                  landing.travel <= Self.tapTravel else {
                lastTap = nil
                return []
            }
            if let lastTap, lastTap.corner == corner, landing.time - lastTap.time <= Self.tapPause {
                self.lastTap = nil
                return [.doubleTapped(corner)]
            }
            lastTap = (corner, time)
            return []
        case .ignoring:
            lastTap = nil
            return []
        case .idle:
            return []
        }
    }

    private static func isPalm(_ touch: TrackpadTouch) -> Bool {
        touch.minor >= palmWidth || touch.major >= palmLength
    }

    private func distance(of touch: TrackpadTouch, to edge: TrackpadEdge, in frame: TrackpadFrame) -> Double {
        switch edge {
        case .left: touch.x
        case .right: frame.width - touch.x
        case .top: frame.height - touch.y
        case .bottom: touch.y
        }
    }

    private func corner(of touch: TrackpadTouch, in frame: TrackpadFrame) -> TrackpadCorner? {
        setup.corners.first { corner in
            let x = corner == .topLeft || corner == .bottomLeft ? touch.x : frame.width - touch.x
            let y = corner == .bottomLeft || corner == .bottomRight ? touch.y : frame.height - touch.y
            return x <= Self.cornerSize && y <= Self.cornerSize
        }
    }
}
