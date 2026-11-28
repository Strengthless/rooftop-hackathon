import Foundation
import CoreGraphics

/// Preserve small relative movements until they add up to a whole cursor point.
/// Rounding each sensor update independently can discard an entire slow stroke.
struct RelativePointerAccumulator {
    private var remainder = SIMD2<Double>.zero

    mutating func consume(_ delta: SIMD2<Double>) -> SIMD2<Double> {
        guard delta.x.isFinite, delta.y.isFinite else { reset(); return .zero }
        let total = remainder + delta
        let whole = SIMD2(Self.whole(total.x), Self.whole(total.y))
        remainder = total - whole
        return whole
    }

    mutating func reset() { remainder = .zero }

    private static func whole(_ value: Double) -> Double {
        (value < 0 ? -1 : 1) * floor(abs(value) + 1e-9)
    }
}

/// Keep high-rate relative updates correct even if the OS has not yet applied
/// the preceding synthetic event. Rebase after an idle interval or reset.
struct CursorStreamPosition {
    private var target: CGPoint?
    private var lastPostTime = 0.0

    func baseline(at time: TimeInterval, actual: () -> CGPoint?) -> CGPoint? {
        if let target, time >= lastPostTime, time - lastPostTime < 0.08 { return target }
        return actual()
    }

    mutating func posted(_ point: CGPoint, at time: TimeInterval) {
        target = point; lastPostTime = time
    }

    mutating func reset() { target = nil }
}

enum PointerMapping {
    static func scaled(_ delta: SIMD2<Double>, speed: Double, reverseX: Bool, reverseY: Bool, rotated180: Bool = false) -> SIMD2<Double> {
        SIMD2(max(-400, min(400, delta.x * speed * (reverseX != rotated180 ? -1 : 1))),
              max(-400, min(400, delta.y * speed * (reverseY != rotated180 ? -1 : 1))))
    }
}

enum PointerGeometry {
    static func clamp(_ point: CGPoint, to displays: [CGRect]) -> CGPoint {
        if displays.contains(where: { $0.contains(point) }) { return point }
        return displays.map { bounds in
            CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX - 1), y: min(max(point.y, bounds.minY), bounds.maxY - 1))
        }.min { a, b in
            hypot(a.x - point.x, a.y - point.y) < hypot(b.x - point.x, b.y - point.y)
        } ?? point
    }
}

struct ClickSequence {
    private var lastDown: TimeInterval = -.infinity
    private var lastLocation = CGPoint.zero
    private(set) var count = 1

    mutating func register(at location: CGPoint, time: TimeInterval, interval: TimeInterval) -> Int {
        let elapsed = time - lastDown
        let nearby = hypot(location.x - lastLocation.x, location.y - lastLocation.y) <= 5
        count = elapsed >= 0 && elapsed <= interval && nearby ? min(count + 1, 3) : 1
        lastDown = time
        lastLocation = location
        return count
    }
}
