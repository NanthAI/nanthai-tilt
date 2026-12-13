import Foundation

/// One gesture owns the contact sequence until the last finger lifts. A third finger
/// can promote an undecided scroll, but cannot turn a committed scroll into a swipe.
struct TrackpadMotion {
    enum Effect: Equatable {
        case input(Input)
        case tap(CGPoint)
        case zoom(CGFloat, CGPoint, CGPoint)
        case pan(CGSize)
        case startDrag
    }
    private enum Mode { case pending, pointer, scroll, pinch, swipe, finished }
    private var mode = Mode.pending
    private var count = 0
    private var start = CGPoint.zero
    private var previous = CGPoint.zero
    private var initialSpan: CGFloat = 0
    private var lastSpan: CGFloat = 0
    private var startTime: TimeInterval = 0
    private var lastTime: TimeInterval = 0
    private var lifted = false
    private var movedPointerAt: TimeInterval?
    private var movingPointer = false

    mutating func begin(_ points: [CGPoint], at time: TimeInterval) {
        guard !lifted, mode == .pending, (1...3).contains(points.count) else {
            mode = .finished
            return
        }
        count = points.count
        start = centre(points)
        previous = start
        initialSpan = span(points)
        lastSpan = initialSpan
        startTime = time
        lastTime = time
    }

    private func centre(_ points: [CGPoint]) -> CGPoint {
        let n = CGFloat(points.count)
        return CGPoint(x: points.map(\.x).reduce(0, +) / n, y: points.map(\.y).reduce(0, +) / n)
    }

    private func span(_ points: [CGPoint]) -> CGFloat {
        guard points.count == 2 else { return 0 }
        return hypot(points[0].x - points[1].x, points[0].y - points[1].y)
    }

    mutating func move(
        _ points: [CGPoint], at time: TimeInterval, dragging: Bool = false,
        viewOnly: Bool = false
    ) -> [Effect] {
        guard !lifted, count > 0, points.count == count, mode != .finished else { return [] }
        let p = centre(points)
        let distance = hypot(p.x - start.x, p.y - start.y)
        let separation = span(points)
        let spread = abs(separation - initialSpan)
        guard p != previous || separation != lastSpan else { return [] }
        var effects: [Effect] = []
        if mode == .pending {
            switch count {
            case 1:
                guard distance >= 5 else { return [] }
                mode = .pointer
                if !viewOnly && !dragging && time - startTime >= 0.38 { effects.append(.startDrag) }
            case 2:
                if spread >= 9 && spread > distance {
                    mode = .pinch
                } else if distance >= 7 {
                    mode = .scroll
                } else {
                    return []
                }
            default: mode = .swipe
            }
        }
        let dx = p.x - previous.x
        let dy = p.y - previous.y
        defer {
            previous = p
            lastSpan = separation
            lastTime = time
        }
        switch mode {
        case .pointer where viewOnly, .scroll where viewOnly:
            effects.append(.pan(CGSize(width: dx, height: dy)))
        case .pointer:
            movingPointer = !dragging && !effects.contains(.startDrag)
            let speed = hypot(dx, dy) / max(1.0 / 120, time - lastTime)
            let gain = 1.1 + min(3, speed / 500)
            effects.append(.input(.move(dx * gain, dy * gain)))
        case .scroll:
            effects.append(.input(.scroll(dx * 2, dy * 2)))
        case .pinch:
            effects.append(.zoom(max(1, separation) / max(1, lastSpan), previous, p))
        case .swipe:
            let x = p.x - start.x
            let y = p.y - start.y
            guard !viewOnly, max(abs(x), abs(y)) >= 48, max(abs(x), abs(y)) > 1.35 * min(abs(x), abs(y))
            else { return [] }
            let key = abs(x) > abs(y) ? (x < 0 ? "right" : "left") : (y < 0 ? "up" : "down")
            mode = .finished
            effects.append(.input(.key(key, [.control])))
        default: break
        }
        return effects
    }

    mutating func end(remaining: Int, at time: TimeInterval, fullScreen: Bool = false) -> Effect? {
        lifted = true
        guard remaining == 0 else { return nil }
        // Only the very next contact can use the pointer. Measure from lift
        // to touch-down, so tap duration doesn't change the destination.
        let arm = fullScreen && mode == .pointer && movingPointer
        defer {
            self = Self()
            if arm { movedPointerAt = time }
        }
        guard mode == .pending, time - startTime < 0.38 else { return nil }
        if count == 1 {
            if fullScreen, let last = movedPointerAt, (0...0.45).contains(startTime - last) {
                return .input(.click(false))
            }
            return .tap(start)
        }
        if count == 2 { return .input(.click(true)) }
        return nil
    }
}
