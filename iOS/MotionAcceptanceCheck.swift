#if DEBUG
import Foundation

/// Aggregate sensor/estimator evidence only: no images, pairing secrets, or raw traces.
struct MotionRunEvidence: Codable {
    var samples = 0
    var ready = 0
    var calibrating = 0
    var moving = 0
    var repositioning = 0
    var firstTime = 0.0
    var lastTime = 0.0
    var sumAcceleration = [0.0, 0.0, 0.0]
    var sumRotation = [0.0, 0.0, 0.0]
    var maxAcceleration = 0.0
    var maxHorizontalAcceleration = 0.0
    var maxRotation = 0.0
    var outputDistance = 0.0
    var outputX = 0.0
    var outputY = 0.0

    mutating func record(_ sample: PointerMotionSample, step: MotionPointerStep) {
        if samples == 0 { firstTime = sample.time }
        samples += 1; lastTime = sample.time
        for axis in 0..<3 {
            sumAcceleration[axis] += sample.acceleration[axis]
            sumRotation[axis] += sample.rotation[axis]
        }
        maxAcceleration = max(maxAcceleration, sqrt(sample.acceleration.x * sample.acceleration.x + sample.acceleration.y * sample.acceleration.y + sample.acceleration.z * sample.acceleration.z))
        maxHorizontalAcceleration = max(maxHorizontalAcceleration, hypot(sample.acceleration.x, sample.acceleration.y))
        maxRotation = max(maxRotation, sqrt(sample.rotation.x * sample.rotation.x + sample.rotation.y * sample.rotation.y + sample.rotation.z * sample.rotation.z))
        outputDistance += hypot(step.dx, step.dy); outputX += step.dx; outputY += step.dy
        switch step.state {
        case .calibrating: calibrating += 1
        case .ready: ready += 1
        case .moving: moving += 1
        case .repositioning: repositioning += 1
        }
    }
}

enum MotionAcceptanceCheck {
    private struct Report: Codable {
        let token: String
        let version: String
        let build: String
        let desk: MotionRunEvidence
        let air: MotionRunEvidence
    }

    static func startIfRequested(tracker: MotionMouseTracker, connected: Bool) {
        let arguments = ProcessInfo.processInfo.arguments
        guard !connected, let flag = arguments.firstIndex(of: "--check-motion-sensors"), arguments.indices.contains(flag + 1) else { return }
        let token = arguments[flag + 1]
        // The phone remains disconnected: this check never sends Mac input.
        tracker.start(.desk)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            tracker.snapshotEvidence { desk in
                tracker.start(.air); tracker.setPointing(true)
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                    tracker.snapshotEvidence { air in
                        tracker.stop()
                        let report = Report(token: token,
                            version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "unknown",
                            build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown",
                            desk: desk, air: air)
                        guard let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
                        do {
                            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                            try encoder.encode(report).write(to: directory.appendingPathComponent("MotionAcceptance.json"), options: .atomic)
                        } catch { print("Motion sensor check couldn’t save its report: \(error.localizedDescription)") }
                    }
                }
            }
        }
    }
}
#endif
