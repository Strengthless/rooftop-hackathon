import Foundation

struct PointerMotionSample {
    let time: TimeInterval
    let acceleration: SIMD3<Double> // Gravity-removed acceleration, in g, in device axes.
    let rotation: SIMD3<Double>     // Rotation rate, in radians per second, in device axes.
    let gravity: SIMD3<Double>

    var isFinite: Bool {
        [time, acceleration.x, acceleration.y, acceleration.z, rotation.x, rotation.y, rotation.z,
         gravity.x, gravity.y, gravity.z].allSatisfy(\.isFinite)
    }
}

struct MotionPointerStep {
    enum State { case calibrating, ready, moving, repositioning }
    let state: State
    var dx = 0.0
    var dy = 0.0
}

private func magnitude(_ value: SIMD2<Double>) -> Double { hypot(value.x, value.y) }
private func magnitude(_ value: SIMD3<Double>) -> Double { sqrt(value.x * value.x + value.y * value.y + value.z * value.z) }

/// A deliberately bounded stroke estimator. It cannot recover constant-speed
/// translation indefinitely from an accelerometer; quiet periods end each stroke.
struct InertialDeskPointer {
    private var lastTime: TimeInterval?
    private var bias: SIMD2<Double>?
    private var calibrationTime = 0.0
    private var calibrationCount = 0
    private var sum = SIMD2<Double>.zero
    private var sumSquared = SIMD2<Double>.zero
    private var filtered = SIMD2<Double>.zero
    private var velocity = SIMD2<Double>.zero
    private var onsetImpulse = SIMD2<Double>.zero
    private var blockedDirection = SIMD2<Double>.zero
    private var reversalImpulse = SIMD2<Double>.zero
    private var peakVelocity = SIMD2<Double>.zero
    private var onsetTime = 0.0
    private var quietTime = 0.0
    private var strokeTime = 0.0
    private var moving = false
    private var awaitingRest = false
    private var noise = 0.001
    private var strokeDirection = SIMD2<Double>.zero
    private var hasBraked = false
    private var pendingBrake: SIMD2<Double>?
    private var brakeDeadline = 0.0
    private var brakeSeen = false

    var isCalibrated: Bool { bias != nil }

    mutating func recalibrate() { self = InertialDeskPointer() }

    /// Drop motion accumulated before a lift/pause, keeping the measured base.
    mutating func resetMovement() {
        lastTime = nil
        clearStroke()
        pendingBrake = nil; brakeSeen = false; brakeDeadline = 0
        awaitingRest = true
        if bias == nil {
            calibrationCount = 0; calibrationTime = 0; sum = .zero; sumSquared = .zero
        }
    }

    private mutating func clearStroke() {
        filtered = .zero; velocity = .zero; onsetImpulse = .zero; blockedDirection = .zero
        reversalImpulse = .zero; peakVelocity = .zero
        onsetTime = 0; quietTime = 0; strokeTime = 0; moving = false
        strokeDirection = .zero; hasBraked = false
    }

    mutating func process(_ sample: PointerMotionSample) -> MotionPointerStep {
        guard sample.isFinite else {
            resetMovement()
            return MotionPointerStep(state: isCalibrated ? .ready : .calibrating)
        }
        let elapsed = lastTime.map { sample.time - $0 } ?? 0.01
        lastTime = sample.time
        guard elapsed > 0, elapsed <= 0.06 else {
            clearStroke(); pendingBrake = nil; awaitingRest = true
            return MotionPointerStep(state: bias == nil ? .calibrating : .ready)
        }
        let acceleration = SIMD2(sample.acceleration.x, -sample.acceleration.y)
        // A phone can turn around its vertical axis or vibrate on a desk while
        // remaining flat. Those signals must not erase lateral movement.
        // Repositioning uses flatness plus the explicit clutch, not yaw rate.
        guard sample.gravity.z < -0.92, magnitude(acceleration) < 1.5 else {
            resetMovement()
            return MotionPointerStep(state: .repositioning)
        }

        guard let bias else {
            // Only a continuous quiet interval can establish the stationary bias.
            guard magnitude(acceleration) < 0.065, magnitude(sample.rotation) < 0.10, abs(sample.acceleration.z) < 0.035 else {
                calibrationCount = 0; calibrationTime = 0; sum = .zero; sumSquared = .zero
                return MotionPointerStep(state: .calibrating)
            }
            calibrationCount += 1; calibrationTime += elapsed
            sum += acceleration; sumSquared += acceleration * acceleration
            if calibrationTime >= 0.75, calibrationCount >= 35 {
                let mean = sum / Double(calibrationCount)
                let variance = sumSquared / Double(calibrationCount) - mean * mean
                let deviation = sqrt(max(0, variance.x + variance.y))
                if deviation > 0.005 {
                    calibrationCount = 0; calibrationTime = 0; sum = .zero; sumSquared = .zero
                } else {
                    self.bias = mean
                    noise = max(0.0005, deviation)
                    clearStroke()
                    awaitingRest = false
                    return MotionPointerStep(state: .ready)
                }
            }
            return MotionPointerStep(state: .calibrating)
        }

        let corrected = acceleration - bias
        filtered += (corrected - filtered) * (1 - exp(-elapsed / 0.008))
        let restThreshold = max(0.0025, noise * 3)
        let startThreshold = max(0.004, noise * 5)
        let quiet = magnitude(corrected) < restThreshold && magnitude(filtered) < restThreshold * 1.4
        quietTime = quiet ? quietTime + elapsed : 0

        if let direction = pendingBrake {
            // A quiet interval can be either rest or constant-speed coasting.
            // If no braking pulse occurred, consume that pulse when it arrives
            // instead of interpreting it as a new movement in the opposite direction.
            if sample.time > brakeDeadline {
                pendingBrake = nil; clearStroke(); awaitingRest = true
            } else if corrected.x * direction.x + corrected.y * direction.y < -restThreshold {
                brakeSeen = true
            } else if brakeSeen && quietTime >= 0.14 {
                pendingBrake = nil; clearStroke()
            }
            return MotionPointerStep(state: .ready)
        }

        if awaitingRest {
            if quietTime >= 0.14 { awaitingRest = false; clearStroke() }
            return MotionPointerStep(state: .ready)
        }

        if !moving {
            if quiet {
                // Follow slowly changing stationary sensor bias without emitting movement.
                self.bias = bias + corrected * (1 - exp(-elapsed / 3))
            }
            if magnitude(filtered) >= startThreshold {
                onsetTime += elapsed
                onsetImpulse += filtered * (9.80665 * elapsed)
                if onsetTime >= 0.010 {
                    moving = true; velocity = onsetImpulse; strokeTime = 0; quietTime = 0
                    peakVelocity = SIMD2(abs(velocity.x), abs(velocity.y))
                    strokeDirection = onsetImpulse / max(magnitude(onsetImpulse), 0.000001)
                    hasBraked = false
                }
            } else { onsetTime = 0; onsetImpulse = .zero }
            return MotionPointerStep(state: .ready)
        }

        strokeTime += elapsed
        if filtered.x * strokeDirection.x + filtered.y * strokeDirection.y < -restThreshold {
            hasBraked = true
        }
        // Quiet acceleration also occurs during steady sliding. Preserve coast
        // velocity longer, and settle promptly once a braking pulse was seen.
        if quietTime >= (hasBraked ? 0.08 : 0.30) || strokeTime >= 2.0 {
            let timedOut = strokeTime >= 2.0
            if !hasBraked { pendingBrake = strokeDirection; brakeDeadline = sample.time + 0.65; brakeSeen = false }
            clearStroke(); awaitingRest = timedOut
            return MotionPointerStep(state: .ready)
        }

        let oldVelocity = velocity
        let effectiveAcceleration = quiet ? SIMD2<Double>.zero : filtered
        velocity += effectiveAcceleration * (9.80665 * elapsed)
        for axis in 0..<2 {
            // The braking pulse must not turn into an unwanted reverse stroke.
            if oldVelocity[axis] * velocity[axis] < 0 {
                blockedDirection[axis] = velocity[axis] > 0 ? 1 : -1
                reversalImpulse[axis] = 0
                velocity[axis] = 0
            }
            if blockedDirection[axis] != 0 {
                if effectiveAcceleration[axis] * blockedDirection[axis] > 0 {
                    reversalImpulse[axis] += effectiveAcceleration[axis] * (9.80665 * elapsed)
                } else if effectiveAcceleration[axis] * blockedDirection[axis] < 0 {
                    reversalImpulse[axis] = 0
                }
                let threshold = max(0.008, min(0.03, peakVelocity[axis] * 0.15))
                if abs(reversalImpulse[axis]) >= threshold {
                    velocity[axis] = reversalImpulse[axis]
                    blockedDirection[axis] = 0; reversalImpulse[axis] = 0
                } else if blockedDirection[axis] * velocity[axis] > 0 {
                    velocity[axis] = 0
                }
            }
            peakVelocity[axis] = max(peakVelocity[axis], abs(velocity[axis]))
        }
        if hasBraked && quietTime > 0.01 { velocity *= exp(-elapsed / 0.020) }
        let speed = magnitude(velocity)
        if speed > 0.75 { velocity *= 0.75 / speed }
        let delta = (oldVelocity + velocity) * (0.5 * elapsed)
        return MotionPointerStep(state: .moving, dx: delta.x, dy: delta.y)
    }
}

/// Relative air pointing: yaw comes from the gyro projected around gravity,
/// elevation comes from gravity itself. No accelerometer position integration.
struct AirPointer {
    private var lastTime: TimeInterval?
    private var gyroBias: SIMD3<Double>?
    private var calibrationTime = 0.0
    private var calibrationCount = 0
    private var sum = SIMD3<Double>.zero
    private var sumSquared = SIMD3<Double>.zero
    private var yaw = 0.0
    private var filteredYaw = 0.0
    private var filteredElevation: Double?
    private var reportedYaw = 0.0
    private var reportedElevation: Double?
    private var wasPointing = false
    private var quietTime = 0.0

    mutating func recalibrate() { self = AirPointer() }

    mutating func release() {
        wasPointing = false; yaw = 0; filteredYaw = 0; reportedYaw = 0
        filteredElevation = nil; reportedElevation = nil
    }

    mutating func process(_ sample: PointerMotionSample, pointing: Bool) -> MotionPointerStep {
        guard sample.isFinite else { recalibrate(); return MotionPointerStep(state: .calibrating) }
        let dt = lastTime.map { sample.time - $0 } ?? 0.01
        lastTime = sample.time
        guard dt > 0, dt <= 0.06 else { release(); return MotionPointerStep(state: gyroBias == nil ? .calibrating : .ready) }
        let elevation = asin(max(-1, min(1, -sample.gravity.y)))
        guard let bias = gyroBias else {
            guard magnitude(sample.rotation) < 0.08, magnitude(sample.acceleration) < 0.05 else {
                calibrationCount = 0; calibrationTime = 0; sum = .zero; sumSquared = .zero
                return MotionPointerStep(state: .calibrating)
            }
            calibrationCount += 1; calibrationTime += dt
            sum += sample.rotation; sumSquared += sample.rotation * sample.rotation
            if calibrationTime >= 0.65, calibrationCount >= 30 {
                let mean = sum / Double(calibrationCount)
                let variance = sumSquared / Double(calibrationCount) - mean * mean
                // Core Motion already reports an unbiased gyro rate. A larger
                // mean is likely an actual slow turn, not resting sensor bias.
                if magnitude(mean) > 0.008 || max(0, variance.x + variance.y + variance.z) > 0.0004 {
                    calibrationCount = 0; calibrationTime = 0; sum = .zero; sumSquared = .zero
                } else { gyroBias = mean; release(); return MotionPointerStep(state: .ready) }
            }
            return MotionPointerStep(state: .calibrating)
        }

        let rate = sample.rotation - bias
        let quiet = magnitude(rate) < 0.008 && magnitude(sample.acceleration) < 0.025
        quietTime = quiet ? quietTime + dt : 0
        if quietTime > 0.2 { gyroBias = bias + rate * (1 - exp(-dt / 4)) }

        guard pointing else { release(); return MotionPointerStep(state: .ready) }
        // Near-vertical aiming makes heading undefined. Reacquire at a usable angle.
        guard abs(sample.gravity.y) < 0.97, magnitude(rate) < 5, magnitude(sample.acceleration) < 0.8 else {
            release(); return MotionPointerStep(state: .repositioning)
        }
        if !wasPointing {
            wasPointing = true
            filteredElevation = elevation; reportedElevation = elevation
            return MotionPointerStep(state: .ready)
        }
        // Heading of the top edge (device +Y). Excluding rotation about that
        // edge prevents rolling a tilted phone from moving the cursor sideways.
        let yawRate = -(rate.x * sample.gravity.x + rate.z * sample.gravity.z) / (1 - sample.gravity.y * sample.gravity.y)
        if abs(yawRate) > 0.0035 { yaw += yawRate * dt }
        // Fast movement gets less smoothing; small movements get a steadier aim.
        let speed = magnitude(rate)
        let alpha = 1 - exp(-dt / (speed > 0.15 ? 0.012 : 0.04))
        filteredYaw += (yaw - filteredYaw) * alpha
        filteredElevation = filteredElevation! + (elevation - filteredElevation!) * alpha
        let x = filteredYaw - reportedYaw
        let y = filteredElevation! - reportedElevation!
        let dx = abs(x) >= 0.0007 ? -x : 0
        let dy = abs(y) >= 0.001 ? -y : 0
        if dx != 0 { reportedYaw = filteredYaw }
        if dy != 0 { reportedElevation = filteredElevation }
        return MotionPointerStep(state: dx == 0 && dy == 0 ? .ready : .moving, dx: dx, dy: dy)
    }
}
