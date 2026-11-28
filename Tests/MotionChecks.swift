import Foundation

private var checks = 0
private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError("FAIL: \(message)") }
    checks += 1
}

private func sample(_ time: Double, ax: Double = 0, ay: Double = 0, az: Double = 0,
                    rx: Double = 0, ry: Double = 0, rz: Double = 0,
                    gx: Double = 0, gy: Double = 0, gz: Double = -1) -> PointerMotionSample {
    PointerMotionSample(time: time, acceleration: SIMD3(ax, ay, az), rotation: SIMD3(rx, ry, rz), gravity: SIMD3(gx, gy, gz))
}

private func calibratedDesk(biasX: Double = 0, biasY: Double = 0) -> InertialDeskPointer {
    var desk = InertialDeskPointer()
    var last = MotionPointerStep(state: .calibrating)
    for i in 0..<100 { last = desk.process(sample(Double(i) * 0.01, ax: biasX, ay: biasY)) }
    check(last.state == .ready, "Desk calibration finishes while stationary")
    return desk
}

private func calibratedAir(biasZ: Double = 0, gy: Double = 0, gz: Double = -1) -> AirPointer {
    var air = AirPointer()
    var last = MotionPointerStep(state: .calibrating)
    for i in 0..<100 { last = air.process(sample(Double(i) * 0.01, rz: biasZ, gy: gy, gz: gz), pointing: false) }
    check(last.state == .ready, "Air calibration finishes while held still")
    return air
}

@main
struct MotionChecks {
    static func main() {
        // A half turn of the physical phone reverses device axes. Applying the
        // cable-away transform must recover the same screen direction, including
        // when the user has independently customized either normal desk axis.
        for reverseX in [false, true] {
            for reverseY in [false, true] {
                let ordinary = PointerMapping.scaled(SIMD2(0.4, -0.7), speed: 24, reverseX: reverseX, reverseY: reverseY)
                let cableAway = PointerMapping.scaled(SIMD2(-0.4, 0.7), speed: 24, reverseX: reverseX, reverseY: reverseY, rotated180: true)
                check(ordinary == cableAway, "Cable-away desk directions preserve physical movement and custom axis settings")
            }
        }
        var uncalibrated = InertialDeskPointer()
        var silent = true
        for i in 0..<60 {
            let step = uncalibrated.process(sample(Double(i) * 0.01, ax: 0.004, ay: -0.003))
            silent = silent && step.dx == 0 && step.dy == 0 && step.state == .calibrating
        }
        check(silent, "Calibration cannot move the pointer")

        var desk = calibratedDesk(biasX: 0.004, biasY: -0.003)
        var restDistance = 0.0
        for i in 100..<1200 {
            let noise = sin(Double(i) * 1.7) * 0.002
            let step = desk.process(sample(Double(i) * 0.01, ax: 0.004 + noise, ay: -0.003 - noise * 0.7))
            restDistance += hypot(step.dx, step.dy)
        }
        check(restDistance == 0, "Stationary bias and realistic sensor noise produce zero desk drift")

        desk = calibratedDesk()
        var forward = 0.0, recoil = 0.0, crossAxis = 0.0
        for i in 100..<200 {
            let acceleration = i < 114 ? 0.20 : i < 128 ? -0.20 : 0
            let step = desk.process(sample(Double(i) * 0.01, ax: acceleration))
            forward += max(0, step.dx); recoil += min(0, step.dx); crossAxis += abs(step.dy)
        }
        check(forward > 0.015 && forward < 0.08, "A short desk stroke produces useful movement: \(forward) m")
        check(abs(recoil) < 0.0001, "The braking pulse does not reverse the cursor")
        check(crossAxis == 0, "Horizontal movement does not leak into vertical movement")
        var afterStop = 0.0
        for i in 200..<1000 { let step = desk.process(sample(Double(i) * 0.01)); afterStop += hypot(step.dx, step.dy) }
        check(afterStop == 0, "A stopped desk stroke stays stopped")

        var flatTurning = calibratedDesk()
        var flatTurningDistance = 0.0
        for i in 100..<200 {
            let acceleration = i < 114 ? 0.20 : i < 128 ? -0.20 : 0
            // The real flat-table trial exceeded the former 0.5 rad/s gate.
            // Yaw and vertical vibration must not cancel lateral desk strokes.
            let step = flatTurning.process(sample(Double(i) * 0.01, ax: acceleration,
                az: i < 128 ? 0.2 : 0, rz: i < 128 ? 1.75 : 0))
            flatTurningDistance += step.dx
        }
        check(flatTurningDistance > 0.015, "Flat slides remain responsive during yaw rotation and vertical bumps")

        for duration in [0.8, 1.0, 1.3] {
            var gentle = calibratedDesk()
            var cursor = RelativePointerAccumulator()
            var emitted = 0.0
            var estimatedDistance = 0.0
            for i in 0..<Int((duration + 0.5) * 100) {
                let t = Double(i) * 0.01, u = min(1, t / duration)
                // A smooth, physically defined 2 cm slide, rather than a sharp pulse.
                let acceleration = t <= duration ? 0.02 / (duration * duration) * (60 * u - 180 * u * u + 120 * u * u * u) / 9.80665 : 0
                let step = gentle.process(sample(1 + t, ax: acceleration))
                estimatedDistance += step.dx
                let delta = PointerMapping.scaled(SIMD2(step.dx * 400, step.dy * 400), speed: 24, reverseX: true, reverseY: true)
                emitted += cursor.consume(delta).x
            }
            check(emitted < -40, "A gentle 2 cm / \(duration)s slide reaches whole cursor points: \(emitted)")
            check(estimatedDistance > 0.016, "Steady sliding retains at least 80% of modeled displacement")
        }

        var subpixel = RelativePointerAccumulator()
        var smallTotal = SIMD2<Double>.zero
        for _ in 0..<100 { smallTotal += subpixel.consume(SIMD2(0.05, -0.08)) }
        check(smallTotal == SIMD2(5, -8), "Small relative moves accumulate instead of being rounded away")
        subpixel.reset()
        _ = subpixel.consume(SIMD2(0.9, 0.9))
        subpixel.reset()
        check(subpixel.consume(SIMD2(0.2, 0.2)) == .zero, "Pause clears residual subpixel movement")
        subpixel.reset()
        var noiseTotal = SIMD2<Double>.zero
        for _ in 0..<500 {
            noiseTotal += subpixel.consume(SIMD2(0.03, -0.02))
            noiseTotal += subpixel.consume(SIMD2(-0.03, 0.02))
        }
        check(noiseTotal == .zero, "Alternating subpixel noise produces no cursor drift")

        var stream = CursorStreamPosition()
        var queries = 0
        var lastTarget = CGPoint.zero
        for i in 0..<100 {
            // Simulate the OS returning the same old position for the whole burst.
            let base = stream.baseline(at: Double(i) * 0.01) { queries += 1; return CGPoint(x: 100, y: 200) }!
            lastTarget = CGPoint(x: base.x + 1, y: base.y - 1)
            stream.posted(lastTarget, at: Double(i) * 0.01)
        }
        check(lastTarget == CGPoint(x: 200, y: 100) && queries == 1, "Coalesced cursor events preserve the entire relative stream")
        check(stream.baseline(at: 2, actual: { CGPoint(x: 500, y: 600) }) == CGPoint(x: 500, y: 600), "Idle cursor stream rebases to the actual mouse position")
        stream.reset()
        check(stream.baseline(at: 1, actual: { CGPoint(x: 50, y: 60) }) == CGPoint(x: 50, y: 60), "Pause or display change clears the software cursor position")

        var coastingDesk = calibratedDesk()
        var coastRecoil = 0.0
        for i in 100..<250 {
            let acceleration = i < 114 ? 0.2 : i < 149 ? 0 : i < 163 ? -0.2 : 0
            let step = coastingDesk.process(sample(Double(i) * 0.01, ax: acceleration))
            coastRecoil += min(0, step.dx)
        }
        check(coastRecoil == 0, "A braking pulse after a constant-speed coast cannot start a reverse stroke")

        var backward = 0.0
        for i in 1000..<1100 {
            let acceleration = i < 1014 ? -0.20 : i < 1028 ? 0.20 : 0
            backward += desk.process(sample(Double(i) * 0.01, ax: acceleration)).dx
        }
        check(backward < -0.015, "A new opposite stroke works after a brief rest")

        desk = calibratedDesk()
        var towardUser = 0.0
        for i in 100..<200 {
            let acceleration = i < 114 ? -0.20 : i < 128 ? 0.20 : 0
            towardUser += desk.process(sample(Double(i) * 0.01, ay: acceleration)).dy
        }
        check(towardUser > 0.015, "Device -Y maps to screen down")

        desk = calibratedDesk()
        for i in 100..<110 { _ = desk.process(sample(Double(i) * 0.01, ax: 0.2)) }
        let lifted = desk.process(sample(1.1, ax: 0.5, az: 0.5, gy: -0.8, gz: -0.6))
        check(lifted.state == .repositioning && lifted.dx == 0 && lifted.dy == 0, "Lift and tilt discard momentum")
        check(desk.isCalibrated, "Lifting preserves the stationary calibration base")
        let returned = desk.process(sample(1.11))
        check(returned.state == .ready && returned.dx == 0, "Putting phone down resumes from the saved base without recalibrating")

        var retained = calibratedDesk(biasX: 0.006, biasY: -0.004)
        retained.resetMovement()
        var restAfterResume = 0.0, repeatedCalibration = false
        for i in 100..<150 {
            let step = retained.process(sample(Double(i) * 0.01, ax: 0.006, ay: -0.004))
            restAfterResume += hypot(step.dx, step.dy)
            repeatedCalibration = repeatedCalibration || step.state == .calibrating
        }
        check(retained.isCalibrated && !repeatedCalibration, "Pause/resume and clutch reset preserve calibration")
        check(restAfterResume == 0, "Retained nonzero sensor offsets still suppress resting drift")
        var recalibratedOnJolt = false
        for i in 150..<400 {
            let step = retained.process(sample(Double(i) * 0.01, ax: 0.006, ay: -0.004,
                az: i % 20 == 0 ? 0.2 : 0))
            recalibratedOnJolt = recalibratedOnJolt || step.state == .calibrating
        }
        check(retained.isCalibrated && !recalibratedOnJolt, "Repeated vertical jolts never discard a saved calibration")
        let invalidAfterCalibration = retained.process(sample(4, ax: .nan))
        check(retained.isCalibrated && invalidAfterCalibration.state == .ready, "One invalid sensor sample does not discard a saved calibration")
        retained.recalibrate()
        check(!retained.isCalibrated && retained.process(sample(4.01)).state == .calibrating, "Only explicit recalibration discards the saved base")

        desk = calibratedDesk()
        for i in 100..<110 { _ = desk.process(sample(Double(i) * 0.01, ax: 0.2)) }
        let gap = desk.process(sample(3, ax: 0.2))
        check(gap.dx == 0 && gap.dy == 0, "Sample gap cannot cause a desk jump")
        var gapDistance = 0.0
        for i in 301..<315 { let step = desk.process(sample(Double(i) * 0.01, ax: 0.2)); gapDistance += hypot(step.dx, step.dy) }
        check(gapDistance == 0, "After a gap, motion waits for a stationary interval")
        let invalid = desk.process(sample(.nan, ax: .infinity))
        check(invalid.dx == 0 && invalid.dy == 0, "Nonfinite sensor values are discarded")

        desk = calibratedDesk()
        var stuckDistance = 0.0
        for i in 100..<1500 { let step = desk.process(sample(Double(i) * 0.01, ax: 0.2)); stuckDistance += step.dx }
        check(stuckDistance > 0 && stuckDistance < 1.5, "Two-second stroke limit bounds sustained erroneous acceleration")
        desk.recalibrate()
        check(desk.process(sample(20)).state == .calibrating, "Explicit recalibration clears desk velocity and bias")

        var quick = calibratedDesk()
        var firstMove: Double?
        for i in 0..<10 {
            let step = quick.process(sample(1 + Double(i) * 0.01, ax: 0.1))
            if step.dx != 0, firstMove == nil { firstMove = Double(i) * 0.01 }
        }
        check(firstMove != nil && firstMove! <= 0.02, "Desk movement starts within two 100 Hz samples")

        var reversing = calibratedDesk()
        var continuousForward = 0.0, continuousBackward = 0.0
        for i in 0..<120 {
            let acceleration = i < 15 ? 0.2 : i < 45 ? -0.2 : i < 60 ? 0.2 : 0
            let step = reversing.process(sample(1 + Double(i) * 0.01, ax: acceleration))
            continuousForward += max(0, step.dx)
            continuousBackward += min(0, step.dx)
        }
        check(continuousForward > 0.01 && continuousBackward < -0.01, "A continuous change of direction does not require a stationary pause")

        var air = calibratedAir(biasZ: 0.007)
        var airRest = 0.0
        for i in 100..<1200 {
            let n = sin(Double(i) * 1.7)
            let step = air.process(sample(Double(i) * 0.01, rz: 0.007 + n * 0.001, gy: n * 0.0004), pointing: true)
            airRest += hypot(step.dx, step.dy)
        }
        check(airRest == 0, "Stationary gyro bias and small gravity noise produce zero air drift")

        var turning = AirPointer()
        var turnCalibrated = false
        for i in 0..<120 {
            let step = turning.process(sample(Double(i) * 0.01, rz: 0.03), pointing: true)
            turnCalibrated = turnCalibrated || step.state != .calibrating
        }
        check(!turnCalibrated, "A slow hand turn must not be learned as resting gyro bias")
        var afterTurn = 0.0
        var recoveredState = MotionPointerStep.State.calibrating
        for i in 120..<800 {
            let step = turning.process(sample(Double(i) * 0.01), pointing: true)
            recoveredState = step.state; afterTurn += hypot(step.dx, step.dy)
        }
        check(recoveredState == .ready && afterTurn == 0, "Calibration recovers after turning stops without introducing drift")

        air = calibratedAir()
        var yawLeft = 0.0, yawY = 0.0
        for i in 100..<200 { let step = air.process(sample(Double(i) * 0.01, rz: 0.3), pointing: true); yawLeft += step.dx; yawY += abs(step.dy) }
        check(yawLeft < -0.25 && yawLeft > -0.35 && yawY == 0, "Yaw maps to horizontal aim with predictable gain")
        air.release()
        let reacquire = air.process(sample(2, rz: -0.4), pointing: true)
        check(reacquire.dx == 0 && reacquire.dy == 0, "Releasing and re-aiming cannot jump the pointer")
        var yawRight = 0.0
        for i in 201..<250 { yawRight += air.process(sample(Double(i) * 0.01, rz: -0.3), pointing: true).dx }
        check(yawRight > 0.12, "Opposite yaw maps to screen right")

        air = calibratedAir(gy: -0.5, gz: -sqrt(0.75))
        var rolledDistance = 0.0
        for i in 100..<200 {
            let step = air.process(sample(Double(i) * 0.01, ry: 0.4, gy: -0.5, gz: -sqrt(0.75)), pointing: true)
            rolledDistance += hypot(step.dx, step.dy)
        }
        check(rolledDistance == 0, "Rolling a tilted phone around its pointing edge does not move the cursor")
        var tiltedYaw = 0.0
        for i in 200..<250 {
            tiltedYaw += air.process(sample(Double(i) * 0.01, ry: 0.15, rz: sqrt(0.75) * 0.3, gy: -0.5, gz: -sqrt(0.75)), pointing: true).dx
        }
        check(tiltedYaw < -0.12 && tiltedYaw > -0.18, "Yaw remains consistent when the phone is tilted")

        air = calibratedAir()
        var aimUp = 0.0, pitchX = 0.0
        for i in 100..<160 {
            let angle = Double(i - 100) * 0.005
            let step = air.process(sample(Double(i) * 0.01, rx: 0.5, gy: -sin(angle), gz: -cos(angle)), pointing: true)
            aimUp += step.dy; pitchX += abs(step.dx)
        }
        check(aimUp < -0.25 && pitchX == 0, "Gravity-based elevation maps to screen up")
        var clutchDistance = 0.0
        for i in 160..<260 { let step = air.process(sample(Double(i) * 0.01, rz: 0.8), pointing: false); clutchDistance += hypot(step.dx, step.dy) }
        check(clutchDistance == 0, "Repositioning while not pointing produces no movement")
        check(air.process(sample(2.6, gy: -0.7, gz: -sqrt(0.51)), pointing: true).dy == 0, "Resuming after reposition uses a new elevation baseline")
        let vertical = air.process(sample(2.61, gy: -1, gz: 0), pointing: true)
        check(vertical.state == .repositioning && vertical.dx == 0 && vertical.dy == 0, "Near-vertical aim avoids undefined heading")
        let airGap = air.process(sample(4, rz: 0.3), pointing: true)
        check(airGap.dx == 0 && airGap.dy == 0, "Sample gap cannot cause an air jump")
        air.recalibrate()
        check(air.process(sample(5), pointing: true).state == .calibrating, "Explicit air recalibration resets bias")
        check(air.process(sample(5.01, rz: .nan), pointing: true).dx == 0, "Invalid gyro values are discarded")

        let reversed = PointerMapping.scaled(SIMD2(2.0, -3.0), speed: 24, reverseX: true, reverseY: true)
        check(reversed == SIMD2(-48, 72), "Both desk axes can be reversed together")
        let standard = PointerMapping.scaled(SIMD2(2.0, -3.0), speed: 24, reverseX: false, reverseY: false)
        check(standard == SIMD2(48, -72), "Independent air direction settings preserve the normal mapping")
        let mixed = PointerMapping.scaled(SIMD2(2.0, -3.0), speed: 24, reverseX: true, reverseY: false)
        check(mixed == SIMD2(-48, -72), "Each pointer axis can be adjusted independently")
        check(PointerMapping.scaled(SIMD2(500.0, -500.0), speed: 24, reverseX: false, reverseY: false) == SIMD2(400, -400), "Direction mapping preserves protocol movement bounds")

        print("PASS: \(checks) desk acceleration, calibration, stopping, air pointing, drift, clutch, and direction checks")
    }
}
