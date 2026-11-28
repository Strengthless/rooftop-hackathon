import AVFoundation
import Combine
import CoreMotion
import UIKit

final class DeskMouseTracker: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    enum Status: Equatable {
        case idle, starting, tracking, lowDetail, repositioning, denied, unavailable, interrupted, failed
        var title: String {
            switch self {
            case .idle: return "Ready when you are"
            case .starting: return "Finding visual detail…"
            case .tracking: return "Following your movement"
            case .lowDetail: return "Camera needs more detail"
            case .repositioning: return "Reposition your phone"
            case .denied: return "Camera access is off"
            case .unavailable: return "A real iPhone is needed"
            case .interrupted: return "Camera interrupted"
            case .failed: return "Camera couldn’t start"
            }
        }
    }
    @Published private(set) var status: Status = .idle
    @Published private(set) var isRunning = false
    let session = AVCaptureSession()
    var onDelta: ((Double, Double) -> Void)?
    private let queue = DispatchQueue(label: "controlpivot.optical", qos: .userInitiated)
    private let motion = CMMotionManager()
    private let flow = OpticalFlow()
    private var configured = false
    private var wantsFrames = false
    private var clutch = false
    private var warmupUntil: TimeInterval = 0
    private var startTicket: UUID?
    private var observers: [NSObjectProtocol] = []

    override init() {
        super.init()
        observers.append(NotificationCenter.default.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in
            self?.stop(with: .interrupted)
        })
        observers.append(NotificationCenter.default.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] _ in
            self?.stop(with: .failed)
        })
    }

    func start() {
        guard !isRunning, startTicket == nil else { return }
        #if targetEnvironment(simulator)
        status = .unavailable
        return
        #else
        let ticket = UUID()
        startTicket = ticket
        status = .starting
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: begin(ticket: ticket)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                DispatchQueue.main.async {
                    guard let self, self.startTicket == ticket else { return }
                    if granted { self.begin(ticket: ticket) }
                    else { self.startTicket = nil; self.status = .denied }
                }
            }
        default: startTicket = nil; status = .denied
        }
        #endif
    }

    private func begin(ticket: UUID) {
        guard startTicket == ticket else { return }
        isRunning = true
        motion.deviceMotionUpdateInterval = 1.0 / 60
        if motion.isDeviceMotionAvailable { motion.startDeviceMotionUpdates() }
        queue.async { [weak self] in
            guard let self else { return }
            do {
                if !self.configured { try self.configure(); self.configured = true }
                self.flow.reset()
                self.clutch = false
                self.wantsFrames = true
                self.warmupUntil = ProcessInfo.processInfo.systemUptime + 0.8
                self.session.startRunning()
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.startTicket == ticket else { return }
                    self.startTicket = nil
                }
            } catch {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.startTicket == ticket else { return }
                    self.stop(with: .failed)
                }
            }
        }
    }

    private func configure() throws {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else { throw ProtocolError.invalidMessage }
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .vga640x480
        guard session.canAddInput(input), session.canAddOutput(output) else { throw ProtocolError.invalidMessage }
        session.addInput(input)
        session.addOutput(output)
        if let connection = output.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            connection.automaticallyAdjustsVideoMirroring = false
            if connection.isVideoMirroringSupported { connection.isVideoMirrored = false }
        }
        try device.lockForConfiguration()
        if device.activeFormat.videoSupportedFrameRateRanges.contains(where: { $0.minFrameRate <= 30 && $0.maxFrameRate >= 30 }) {
            device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
            device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
        }
        device.unlockForConfiguration()
    }

    func stop(with status: Status = .idle) {
        startTicket = nil
        isRunning = false
        self.status = status
        motion.stopDeviceMotionUpdates()
        queue.async { [weak self] in
            guard let self else { return }
            self.wantsFrames = false
            self.flow.reset()
            self.session.stopRunning()
        }
    }

    func setClutch(_ held: Bool) {
        queue.async { [weak self] in
            self?.clutch = held
            self?.flow.reset()
        }
        if isRunning { status = held ? .repositioning : .starting }
    }

    func reset() { queue.async { [weak self] in self?.flow.reset() } }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard wantsFrames, !clutch, ProcessInfo.processInfo.systemUptime >= warmupUntil,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        if let sample = motion.deviceMotion {
            let rotation = sample.rotationRate
            let turning = sqrt(rotation.x * rotation.x + rotation.y * rotation.y + rotation.z * rotation.z)
            if sample.gravity.z > -0.86 || turning > 0.35 || abs(sample.userAcceleration.z) > 0.10 {
                flow.reset()
                publish(.repositioning)
                return
            }
        }
        let step = flow.process(buffer, at: CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sampleBuffer)))
        let status: Status
        switch step.quality {
        case .tracking: status = .tracking
        case .acquiring: status = .starting
        case .lowDetail, .lost: status = .lowDetail
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunning else { return }
            if self.status != status { self.status = status }
            if step.quality == .tracking { self.onDelta?(step.dx, step.dy) }
        }
    }

    private func publish(_ status: Status) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isRunning, self.status != status else { return }
            self.status = status
        }
    }

    deinit { for observer in observers { NotificationCenter.default.removeObserver(observer) }; motion.stopDeviceMotionUpdates() }
}
