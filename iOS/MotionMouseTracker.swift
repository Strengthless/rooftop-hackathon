import Combine
import CoreMotion
import Foundation

final class MotionMouseTracker: ObservableObject {
    enum Mode { case desk, air }
    enum Status { case idle, calibrating, ready, moving, repositioning, unavailable, denied, failed }
    @Published private(set) var status: Status = .idle
    @Published private(set) var isRunning = false
    @Published private(set) var isPointing = false
    @Published private(set) var mode: Mode = .desk
    @Published private(set) var hasDeskCalibration = false
    var onDelta: ((Double, Double) -> Void)?

    private let motion = CMMotionManager()
    private let queue = DispatchQueue(label: "controlpivot.motion", qos: .userInteractive)
    private let operationQueue: OperationQueue
    private var runID: UUID?
    private var outputEpoch = UUID()
    private var isClutched = false
    // These values belong exclusively to queue.
    private var desk = InertialDeskPointer()
    private var air = AirPointer()
    private var workerID: UUID?
    private var workerEpoch = UUID()
    private var receivedSample = false
    private var workerPointing = false
    private var clutched = false
    private var suppressedUntil = 0.0
    private var pending = SIMD2<Double>.zero
    private var lastStatusPublish = 0.0
    #if DEBUG
    private var evidence = MotionRunEvidence()
    var diagnosticContext: (() -> [String: Any])?
    private var lastDiagnosticWrite = 0.0
    private var deliveredBatches = 0
    #endif

    init() {
        let operations = OperationQueue()
        operations.name = "controlpivot.motion.samples"
        operations.maxConcurrentOperationCount = 1
        operations.qualityOfService = .userInteractive
        operations.underlyingQueue = queue
        operationQueue = operations
    }

    func start(_ mode: Mode) {
        if isRunning, self.mode == mode { return }
        stop()
        guard motion.isDeviceMotionAvailable else { status = .unavailable; return }
        let id = UUID()
        runID = id; outputEpoch = id; isClutched = false; self.mode = mode; isRunning = true
        status = mode == .desk && hasDeskCalibration ? .ready : .calibrating
        isPointing = mode == .desk
        #if DEBUG
        deliveredBatches = 0
        #endif
        queue.async { [weak self] in
            guard let self else { return }
            self.workerID = id; self.workerEpoch = id; self.receivedSample = false
            self.workerPointing = mode == .desk; self.clutched = false
            self.desk.resetMovement()
            if mode == .air { self.air.recalibrate() }
            self.pending = .zero
            self.suppressedUntil = 0
            #if DEBUG
            self.evidence = MotionRunEvidence()
            self.lastDiagnosticWrite = 0
            #endif
        }
        motion.deviceMotionUpdateInterval = 0.01
        motion.startDeviceMotionUpdates(using: .xArbitraryZVertical, to: operationQueue) { [weak self] data, error in
            guard let self, self.workerID == id else { return }
            if let error {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.runID == id else { return }
                    let denied = (error as NSError).code == Int(CMErrorMotionActivityNotAuthorized.rawValue)
                    self.stop(with: denied ? .denied : .failed)
                }
                return
            }
            guard let data else { return }
            self.receivedSample = true
            let sample = PointerMotionSample(time: data.timestamp,
                acceleration: SIMD3(data.userAcceleration.x, data.userAcceleration.y, data.userAcceleration.z),
                rotation: SIMD3(data.rotationRate.x, data.rotationRate.y, data.rotationRate.z),
                gravity: SIMD3(data.gravity.x, data.gravity.y, data.gravity.z))
            if self.clutched || data.timestamp < self.suppressedUntil {
                self.air.release(); self.pending = .zero
                return
            }
            let step = mode == .desk ? self.desk.process(sample) : self.air.process(sample, pointing: self.workerPointing)
            #if DEBUG
            self.evidence.record(sample, step: step)
            if data.timestamp - self.lastDiagnosticWrite >= 1 {
                self.lastDiagnosticWrite = data.timestamp
                let snapshot = self.evidence
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.runID == id, self.isRunning else { return }
                    self.writeLiveEvidence(snapshot)
                }
            }
            #endif
            let status: Status
            switch step.state {
            case .calibrating: status = .calibrating
            case .ready: status = .ready
            case .moving: status = .moving
            case .repositioning: status = .repositioning
            }
            // Normalize to the existing speed slider. Desk uses meters; air uses radians.
            self.pending += SIMD2(step.dx, step.dy) * (mode == .desk ? 400 : 80)
            if step.state == .calibrating || step.state == .repositioning { self.pending = .zero }
            let delta = self.pending
            let epoch = self.workerEpoch
            let calibrated = self.desk.isCalibrated
            self.pending = .zero
            DispatchQueue.main.async { [weak self] in
                guard let self, self.runID == id, self.outputEpoch == epoch, self.isRunning, !self.isClutched else { return }
                let now = ProcessInfo.processInfo.systemUptime
                if self.status != status && (now - self.lastStatusPublish >= 0.1 || status == .calibrating || status == .repositioning) {
                    self.lastStatusPublish = now
                    self.status = status
                }
                if self.hasDeskCalibration != calibrated { self.hasDeskCalibration = calibrated }
                if self.isPointing, delta != .zero {
                    #if DEBUG
                    self.deliveredBatches += 1
                    #endif
                    self.onDelta?(delta.x, delta.y)
                }
            }
        }
        queue.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.workerID == id, !self.receivedSample else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.runID == id else { return }
                self.stop(with: .failed)
            }
        }
    }

    func setPointing(_ pointing: Bool) {
        guard mode == .air else { return }
        isPointing = pointing
        let epoch = UUID(); outputEpoch = epoch
        queue.async { [weak self] in
            self?.workerEpoch = epoch
            self?.workerPointing = pointing
            self?.air.release()
            self?.pending = .zero
        }
    }

    func setClutch(_ held: Bool) {
        isClutched = held
        let epoch = UUID(); outputEpoch = epoch
        if mode == .desk { isPointing = !held && isRunning }
        queue.async { [weak self] in
            guard let self else { return }
            self.workerEpoch = epoch
            self.clutched = held; self.pending = .zero; self.air.release()
            self.desk.resetMovement()
        }
        if isRunning { status = held ? .repositioning : mode == .desk && !hasDeskCalibration ? .calibrating : .ready }
    }

    func recalibrate() {
        guard isRunning else { return }
        status = .calibrating
        let currentMode = mode
        if currentMode == .desk { hasDeskCalibration = false }
        let epoch = UUID(); outputEpoch = epoch
        queue.async { [weak self] in
            guard let self else { return }
            self.workerEpoch = epoch
            if currentMode == .desk { self.desk.recalibrate() } else { self.air.recalibrate() }
            self.pending = .zero
        }
    }

    func suppressClickJolt() {
        guard mode == .air, isRunning else { return }
        let epoch = UUID(); outputEpoch = epoch
        queue.async { [weak self] in
            self?.workerEpoch = epoch
            self?.suppressedUntil = ProcessInfo.processInfo.systemUptime + 0.10
            self?.air.release(); self?.pending = .zero
        }
    }

    func stop(with status: Status = .idle) {
        runID = nil; outputEpoch = UUID(); isClutched = false; isRunning = false; isPointing = false; self.status = status
        motion.stopDeviceMotionUpdates()
        queue.async { [weak self] in self?.workerID = nil; self?.pending = .zero; self?.workerPointing = false }
    }

    #if DEBUG
    private func writeLiveEvidence(_ evidence: MotionRunEvidence) {
        guard let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
              let data = try? JSONEncoder().encode(evidence),
              var report = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        report["updatedAt"] = Date().timeIntervalSince1970
        report["build"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion")
        report["mode"] = mode == .desk ? "desk" : "air"
        report["running"] = isRunning
        report["pointing"] = isPointing
        report["clutched"] = isClutched
        report["calibrated"] = hasDeskCalibration
        report["deliveredBatches"] = deliveredBatches
        if let context = diagnosticContext?() { report.merge(context) { _, new in new } }
        guard let output = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? output.write(to: directory.appendingPathComponent("LiveMotion.json"), options: .atomic)
    }

    func snapshotEvidence(_ completion: @escaping (MotionRunEvidence) -> Void) {
        queue.async { [weak self] in
            guard let self else { return }
            let snapshot = self.evidence
            DispatchQueue.main.async { completion(snapshot) }
        }
    }
    #endif

    deinit { motion.stopDeviceMotionUpdates() }
}
