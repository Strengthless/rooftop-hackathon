import UIKit
import Combine
import Network

final class ControllerModel: ObservableObject {
    enum State { case disconnected, connecting, connected }
    enum Transport: String, CaseIterable { case wifi = "Wi-Fi", usb = "USB cable" }
    @Published private(set) var state: State = .disconnected
    @Published private(set) var macName = "Your Mac"
    @Published private(set) var accessibility = false
    @Published private(set) var hostPaused = false
    @Published private(set) var controlsPaused = false
    @Published private(set) var latency: Int?
    @Published private(set) var route = "Wi-Fi"
    @Published private(set) var transport: Transport = .wifi
    @Published var error: String?
    private(set) var pairing: PairingCode?
    private(set) var pointerMessagesSent = 0
    private var channel: MessageConnection?
    private var usbListener: NWListener?
    private let discovery = PeerDiscovery()
    private let pathMonitor = NWPathMonitor()
    private var timer: Timer?
    private var retry: DispatchWorkItem?
    private var retries = 0
    private var cycleID = UUID()
    private var foreground = true
    private var wantsConnection = false
    private var sentPings: [UInt64: TimeInterval] = [:]
    private var latencySamples: [Double] = []
    private var lastReply = Date()
    private var nonce: UInt64 = 0
    private var endpointDescription = ""

    var ready: Bool { state == .connected && accessibility && !hostPaused }
    var canSendInput: Bool { ready && !controlsPaused }

    init() {
        pathMonitor.pathUpdateHandler = { [weak self] path in
            guard let self, path.status == .satisfied, self.foreground, self.wantsConnection,
                  self.state == .disconnected, self.retry == nil else { return }
            self.retries = 0
            self.beginCycle()
        }
        pathMonitor.start(queue: .main)
    }

    func connect(link: String) {
        do { connect(try PairingCode(link: link)) }
        catch { self.error = error.localizedDescription }
    }

    func connect(_ code: PairingCode) {
        cancelOperations()
        pairing = code; macName = code.name
        wantsConnection = true; foreground = true; retries = 0
        beginCycle()
    }

    func selectTransport(_ value: Transport) {
        guard transport != value else { return }
        channel?.send(.releaseAll)
        cancelOperations()
        transport = value; route = value.rawValue; error = nil; retries = 0
        if wantsConnection { beginCycle() }
    }

    private func beginCycle() {
        guard wantsConnection, foreground, let code = pairing else { return }
        cancelOperations()
        let id = UUID(); cycleID = id
        state = .connecting; error = nil; route = transport.rawValue
        recordConnection("start connection")
        if transport == .usb { listenForUSB(code, cycle: id); return }
        if let address = code.address, let rawPort = code.port, let port = NWEndpoint.Port(rawValue: rawPort) {
            // This address comes from the Mac's Wi-Fi interface, not USB.
            attempt(.hostPort(host: NWEndpoint.Host(address), port: port), code: code, cycle: id) { [weak self] in
                self?.discover(code, cycle: id)
            }
        } else { discover(code, cycle: id) }
    }

    private func listenForUSB(_ code: PairingCode, cycle id: UUID) {
        do {
            let parameters = PivotNetwork.usbListenerParameters(for: code)
            let listener = try NWListener(using: parameters)
            usbListener = listener
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, self.cycleID == id, self.usbListener === listener else { return }
                switch state {
                case .ready: self.route = "Waiting for USB cable"; self.recordConnection("USB listener ready")
                case .failed(let error): self.scheduleRetry("Couldn’t start USB mode. \(error.localizedDescription)")
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self, self.cycleID == id, self.wantsConnection, self.foreground,
                      self.channel == nil else { connection.cancel(); return }
                self.usbListener?.cancel(); self.usbListener = nil
                self.route = "USB cable"; self.endpointDescription = "USB loopback listener"
                self.use(MessageConnection(connection, timeout: 7), code: code, cycle: id) { [weak self] in
                    self?.scheduleRetry("USB connection interrupted. Reconnecting…")
                }
            }
            listener.start(queue: .main)
        } catch { scheduleRetry("Couldn’t start USB mode. \(error.localizedDescription)") }
    }

    private func discover(_ code: PairingCode, cycle id: UUID) {
        guard cycleID == id, wantsConnection, foreground else { return }
        state = .connecting; route = "Finding Mac over Wi-Fi"
        recordConnection("Bonjour discovery")
        discovery.find(code.id) { [weak self] result in
            guard let self, self.cycleID == id, self.wantsConnection, self.foreground else { return }
            switch result {
            case .success(let endpoint):
                self.attempt(endpoint, code: code, cycle: id) { [weak self] in
                    self?.scheduleRetry("Couldn’t reach your Mac over Wi-Fi. Check Local Network access on both devices, or try a hotspot if this Wi-Fi isolates devices.")
                }
            case .failure(let error): self.scheduleRetry(error.localizedDescription)
            }
        }
    }

    private func attempt(_ endpoint: NWEndpoint, code: PairingCode, cycle id: UUID, failed: @escaping () -> Void) {
        guard cycleID == id, wantsConnection, foreground else { return }
        state = .connecting
        endpointDescription = String(describing: endpoint)
        recordConnection("connect endpoint")
        let candidate = MessageConnection(NWConnection(to: endpoint,
            using: PivotNetwork.parameters(for: code, requireWiFi: true)), timeout: 7)
        use(candidate, code: code, cycle: id, failed: failed)
    }

    private func use(_ candidate: MessageConnection, code: PairingCode, cycle id: UUID, failed: @escaping () -> Void) {
        channel = candidate
        candidate.onRoute = { [weak self, weak candidate] route in
            guard let self, self.channel === candidate else { return }
            self.route = self.transport == .usb ? "USB cable" : route
            self.recordConnection("route update")
        }
        candidate.onReady = { [weak self, weak candidate] in
            guard let self, self.channel === candidate else { return }
            self.recordConnection("TLS ready")
            candidate?.send(.hello(version: 1, name: String(UIDevice.current.name.prefix(40))))
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak candidate] in
                guard let self, self.channel === candidate, self.state == .connecting else { return }
                candidate?.close("Your Mac didn’t finish pairing. Scan its current QR code again.")
            }
        }
        candidate.onMessage = { [weak self, weak candidate] message in
            guard let self, self.channel === candidate else { return }; self.receive(message)
        }
        candidate.onClose = { [weak self, weak candidate] reason in
            guard let self, self.channel === candidate else { return }
            let wasConnected = self.state == .connected
            self.channel = nil; self.resetConnectionState()
            self.error = reason
            self.recordConnection("connection closed")
            guard self.cycleID == id, self.wantsConnection, self.foreground else { return }
            if wasConnected { self.scheduleRetry(reason ?? "Connection interrupted. Reconnecting…") }
            else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                    guard let self, self.cycleID == id, self.wantsConnection, self.foreground else { return }
                    failed()
                }
            }
        }
        candidate.start()
    }

    private func scheduleRetry(_ reason: String) {
        guard foreground, wantsConnection, pairing != nil else { return }
        error = reason; state = .disconnected
        retries += 1
        recordConnection("retry scheduled")
        guard retries <= 6 else { return }
        let delay = min(8.0, pow(2, Double(retries - 1)))
        let id = cycleID
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.cycleID == id, self.wantsConnection, self.foreground else { return }
            self.retry = nil; self.beginCycle()
        }
        retry?.cancel(); retry = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func receive(_ message: ControlMessage) {
        switch message {
        case .welcome(let name, let allowed, let paused) where state == .connecting:
            macName = name; accessibility = allowed; hostPaused = paused
            state = .connected; retries = 0; error = nil; lastReply = Date()
            recordConnection("paired")
            UIApplication.shared.isIdleTimerDisabled = true
            let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.heartbeat() }
            self.timer = timer; RunLoop.main.add(timer, forMode: .common)
            heartbeat()
        case .status(let allowed, let paused) where state == .connected:
            accessibility = allowed; hostPaused = paused
        case .pong(let id) where state == .connected:
            guard let sent = sentPings.removeValue(forKey: id) else { return }
            lastReply = Date()
            let milliseconds = (ProcessInfo.processInfo.systemUptime - sent) * 1000
            latency = Int(milliseconds.rounded())
            latencySamples.append(milliseconds)
            if latencySamples.count > 60 { latencySamples.removeFirst() }
            recordConnection("heartbeat")
        default: channel?.close("Unexpected reply from your Mac. Pair again.")
        }
    }

    private func heartbeat() {
        guard Date().timeIntervalSince(lastReply) <= 5 else { channel?.close("The connection stopped responding. Reconnecting…"); return }
        let now = ProcessInfo.processInfo.systemUptime
        nonce &+= 1; sentPings[nonce] = now; channel?.send(.ping(nonce))
        sentPings = sentPings.filter { now - $0.value < 5 }
    }

    func setControlsPaused(_ paused: Bool) {
        guard controlsPaused != paused else { return }
        controlsPaused = paused
        if paused { send(.releaseAll) }
    }

    func send(_ message: ControlMessage) {
        guard canSendInput || message == .releaseAll else { return }
        if case .move = message { pointerMessagesSent += 1 }
        channel?.send(message)
    }

    func testCursor() {
        guard canSendInput else { return }
        send(.move(dx: -80, dy: 0))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.send(.move(dx: 80, dy: 0)) }
    }

    func suspend() {
        foreground = false
        channel?.send(.releaseAll); cancelOperations()
    }

    func resume() {
        foreground = true
        if wantsConnection, state == .disconnected { retries = 0; beginCycle() }
    }

    func disconnect() {
        wantsConnection = false
        channel?.send(.releaseAll); cancelOperations()
    }

    private func cancelOperations() {
        cycleID = UUID(); retry?.cancel(); retry = nil; discovery.stop()
        usbListener?.newConnectionHandler = nil; usbListener?.stateUpdateHandler = nil
        usbListener?.cancel(); usbListener = nil
        let old = channel; channel = nil; old?.onClose = nil; old?.close()
        resetConnectionState()
    }

    private func resetConnectionState() {
        timer?.invalidate(); timer = nil; sentPings = [:]; latencySamples = []
        state = .disconnected; accessibility = false; hostPaused = false; latency = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }

    private func recordConnection(_ event: String) {
        #if DEBUG
        guard let directory = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let sorted = latencySamples.sorted()
        let report: [String: Any] = ["event": event, "state": String(describing: state), "route": route,
            "endpoint": endpointDescription, "error": error ?? "", "retries": retries,
            "foreground": foreground, "wantsConnection": wantsConnection, "controlsPaused": controlsPaused,
            "requiresWiFi": transport == .wifi, "transport": transport.rawValue, "roundTripMS": latency ?? -1,
            "roundTripSamples": latencySamples.count,
            "medianRoundTripMS": sorted.isEmpty ? -1 : sorted[sorted.count / 2],
            "p95RoundTripMS": sorted.isEmpty ? -1 : sorted[min(sorted.count - 1, Int(Double(sorted.count) * 0.95))],
            "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
            "updatedAt": Date().timeIntervalSince1970]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: directory.appendingPathComponent("LiveConnection.json"), options: .atomic)
        }
        #endif
    }

    deinit { pathMonitor.cancel(); discovery.stop(); usbListener?.cancel(); retry?.cancel(); timer?.invalidate() }
}
