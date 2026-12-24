import Foundation

/// A bounded latest-frame mailbox. UI submissions never wait for the GPU;
/// while a drawable is unavailable, obsolete frames are replaced, not queued.
final class DockFrameMailbox<Frame: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: Frame?
    private var draining = false
    private var stopped = false

    func submit(_ frame: Frame) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard !stopped else { return false }
        pending = frame
        guard !draining else { return false }
        draining = true
        return true
    }

    func take() -> Frame? {
        lock.lock(); defer { lock.unlock() }
        let frame = pending
        pending = nil
        if frame == nil { draining = false }
        return frame
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        stopped = true
        pending = nil
    }
}

enum DockLayout {
    static let count = Page.navigationPages.count
    static let slot = 80.0
    static let inset = 8.0
    // Keep Arcspot's height and vertical inset with the current page count.
    static let height = 50.0
    // In the end slots the lens and carrier share a cap center on both axes.
    static let lensInset = 3.0
    static let lensHeight = height - 2 * lensInset
    static let lensWidth = slot + 2 * (inset - lensInset)
    static let lensRadius = lensHeight / 2
    static let width = slot * Double(count) + inset * 2
    static let minimumDragCenter = lensWidth / 2 + 1.5
    static func center(_ index: Int) -> Double {
        inset + slot * (Double(min(count - 1, max(0, index))) + 0.5)
    }
    static func nearestIndex(_ position: Double) -> Int {
        guard position.isFinite else { return 0 }
        return min(count - 1, max(0, Int(((position - inset) / slot - 0.5).rounded())))
    }
}

struct DockLensGeometry {
    var center = CGPoint(x: DockLayout.center(0), y: DockLayout.height / 2)
    var width = DockLayout.lensWidth
    var height = DockLayout.lensHeight
    var angle = 0.0

    func contains(_ point: CGPoint) -> Bool {
        let x = point.x - center.x, y = point.y - center.y
        let localX = x * cos(angle) + y * sin(angle)
        let localY = -x * sin(angle) + y * cos(angle)
        let radius = height / 2
        let capX = max(0, abs(localX) - (width - height) / 2)
        return capX * capX + localY * localY <= radius * radius
    }
}

struct DockDragGestureState {
    private var started = false
    private var accepted = false
    private var grabOffset = 0.0

    mutating func update(start: CGPoint, current: CGPoint, lens: DockLensGeometry) -> Double? {
        if !started {
            started = true
            accepted = lens.contains(start)
            grabOffset = start.x - lens.center.x
        }
        // Eligibility is latched at mouse-down, not reconsidered as the
        // pointer crosses the lens later during the same gesture.
        guard accepted else { return nil }
        return min(DockLayout.width - DockLayout.minimumDragCenter,
                   max(DockLayout.minimumDragCenter, current.x - grabOffset))
    }

    mutating func reset() { self = Self() }
}

/// Position and velocity survive retargeting, so repeated clicks never restart
/// from the previous tab. Only this small surface needs animation frames.
struct DockMotion: Sendable {
    private(set) var position = DockLayout.center(0)
    private(set) var velocity = 0.0
    private(set) var target = DockLayout.center(0)
    private(set) var energy = 0.0
    private(set) var elapsed = 0.0
    private(set) var isDragging = false
    private var dragOrigin = DockLayout.center(0)
    private var dragExtent = 0.0
    private var shape = 0.0
    private var shapeVelocity = 0.0
    private var angle = 0.0
    private var angularVelocity = 0.0
    private var shapeSettled: Bool {
        abs(shape) < 0.0005 && abs(shapeVelocity) < 0.003
            && abs(angle) < 0.0003 && abs(angularVelocity) < 0.003
    }
    var settled: Bool {
        // Optical activity continues while held, even when geometry has settled.
        if isDragging { return energy == 0 && shapeSettled }
        return abs(position - target) < 0.035 && abs(velocity) < 0.15 && energy < 0.002 && shapeSettled
    }

    mutating func select(_ index: Int, reducedMotion: Bool) {
        let wasDragging = isDragging
        if wasDragging { velocity = 0 }
        isDragging = false
        let next = DockLayout.center(index)
        guard next != target || wasDragging else { return }
        target = next
        if reducedMotion { finish() }
        else { energy = 1; if !wasDragging { elapsed = 0 } }
    }

    mutating func finish() {
        isDragging = false
        position = target; velocity = 0; energy = 0
        shape = 0; shapeVelocity = 0; angle = 0; angularVelocity = 0
    }

    mutating func drag(to x: Double, reducedMotion: Bool) {
        guard x.isFinite else { return }
        let next = min(DockLayout.width - DockLayout.minimumDragCenter,
                       max(DockLayout.minimumDragCenter, x))
        if !isDragging { dragOrigin = position; dragExtent = 0; elapsed = 0 }
        // SwiftUI can repeat the same position during unrelated view updates.
        // Do not erase the last movement impulse on those duplicate updates.
        if !isDragging || next != position {
            velocity = reducedMotion ? 0 : min(1000, max(-1000, (next - position) * 60))
        }
        dragExtent = max(dragExtent, abs(next - dragOrigin))
        // Pointer owns position while pressed. Velocity only shapes the lens;
        // it does not fling to a different tab after release.
        position = next; target = next; isDragging = true
        energy = reducedMotion ? 0 : 1
        if reducedMotion { shape = 0; shapeVelocity = 0; angle = 0; angularVelocity = 0 }
    }

    mutating func advance(_ delta: Double, speed: Double = 0.65) {
        guard delta.isFinite, delta > 0 else { return }
        var remaining = min(delta, 1.0 / 15) * (0.7 + min(1, max(0, speed)) * 0.6)
        elapsed += remaining
        while remaining > 0 {
            let dt = min(remaining, 1.0 / 240)
            if isDragging {
                velocity *= exp(-dt * 20)
            } else {
                // ζ=.76 gives a small positional overrun.
                velocity += ((target - position) * 256 - velocity * 24.32) * dt
                position += velocity * dt
                energy *= exp(-dt * 4.1)
            }
            // Shape has its own softer spring. A longer stroke increases
            // response; direction changes reverse tilt, while position still
            // follows the held pointer exactly. No free-running idle jitter.
            let amplitude = isDragging ? 0.25 + 0.75 * min(1, dragExtent / (DockLayout.slot * 1.5)) : 1
            let shapeTarget = min(0.12, abs(velocity) / 6500) * amplitude
            let angleTarget = max(-0.035, min(0.035, -velocity / 19000)) * amplitude
            shapeVelocity += ((shapeTarget - shape) * 324 - shapeVelocity * 13) * dt
            shape += shapeVelocity * dt
            angularVelocity += ((angleTarget - angle) * 256 - angularVelocity * 12) * dt
            angle += angularVelocity * dt
            remaining -= dt
        }
        if settled && !isDragging { finish() }
    }

    var stretch: Double { min(0.12, max(-0.035, shape)) }
    var tilt: Double { max(-0.038, min(0.038, angle)) }
    var visiblePosition: Double {
        let limit = DockLayout.lensWidth * (1 + stretch) / 2 + 1.5
        return min(DockLayout.width - limit, max(limit, position))
    }

    mutating func advanceHeldOpticalTime(_ delta: Double) {
        guard isDragging, delta.isFinite, delta > 0 else { return }
        elapsed += delta * 1.09
    }
}

/// A single held frame, extrapolated only until the next display tick.
/// Optical time remains continuous when the pointer stops moving.
struct DockHeldFrame: Sendable {
    private let motion: DockMotion
    init(_ motion: DockMotion) { self.motion = motion }
    func value(at time: Double) -> DockMotion {
        var value = motion
        value.advance(time)
        value.advanceHeldOpticalTime(time - 1.0 / 15)
        return value
    }
}

/// A finite, immutable trajectory shared by Core Animation and the optical
/// worker. Sampling uses wall time, never the availability of the UI run loop.
struct DockMotionPlayback: Sendable {
    static let interval = 1.0 / 120
    let frames: [DockMotion]
    var duration: Double { Double(frames.count - 1) * Self.interval }

    init(_ initial: DockMotion) {
        var values = [initial]
        var value = initial
        while !value.settled && values.count < 361 {
            value.advance(Self.interval)
            values.append(value)
        }
        frames = values
    }

    func value(at time: Double) -> DockMotion {
        guard time.isFinite, time > 0 else { return frames[0] }
        let index = min(frames.count - 1, Int(min(time / Self.interval, Double(frames.count - 1))))
        var value = frames[index]
        if index == frames.count - 1 {
            value.advanceHeldOpticalTime(time - duration)
        } else {
            value.advance(time - Double(index) * Self.interval)
        }
        return value
    }
}

struct DockOptics: Equatable, Sendable {
    var light: Float
    var refraction: Float
    var depth: Float
    var dispersion: Float
    var frost: Float = 0
    var spread: Float = 0.46
    static let carrier = DockOptics(light: 1, refraction: 1, depth: 2.5, dispersion: 0)
    static let selector = DockOptics(light: 1, refraction: 0.52, depth: 1.32, dispersion: 0.33)
}
