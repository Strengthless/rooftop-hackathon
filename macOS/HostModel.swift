import AppKit
import Combine
import Network

final class HostModel: ObservableObject {
    @Published private(set) var pairing: PairingCode?
    @Published private(set) var phoneName: String?
    @Published private(set) var accessibility = false
    @Published private(set) var listening = false
    @Published private(set) var wifiAddress: String?
    @Published private(set) var usbEnabled = false
    @Published private(set) var usbStatus = "Select USB cable on your iPhone."
    @Published private(set) var connectionRoute = "Disconnected"
    @Published var paused = false { didSet { if paused { injector.releaseAll() }; sendStatus() } }
    @Published private(set) var error: String?
    let injector = InputInjector()
    private var listener: NWListener?
    private var channel: MessageConnection?
    private var pending: MessageConnection?
    private var lastHeartbeat = Date()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private var receivedPointerMessages = 0
    private let networkMonitor = NWPathMonitor()
    private var wifiInterfaces: Set<String> = []
    private var usbBridge: USBCableBridge?
    private var nextUSBAttempt = 0.0

    init() {
        accessibility = injector.accessibilityGranted
        networkMonitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.wifiInterfaces = Set(path.availableInterfaces.filter { $0.type == .wifi }.map(\.name))
            self.updateWiFiPairing()
        }
        networkMonitor.start(queue: .main)
        renewPairing()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.disconnect() })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.disconnect() })
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--usb-demo") { setUSBEnabled(true) }
        #endif
    }

    func renewPairing() {
        disconnect()
        listener?.cancel()
        listener = nil
        pairing = nil
        listening = false
        error = nil
        do {
            let code = try PairingCode.fresh(name: Host.current().localizedName ?? "Mac")
            let listener = try NWListener(using: PivotNetwork.parameters(for: code))
            pairing = code
            self.listener = listener
            listener.service = NWListener.Service(name: code.id.uuidString, type: PairingCode.serviceType)
            listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, self.listener === listener else { return }
                switch state {
                case .ready: self.listening = true; self.updateWiFiPairing()
                case .failed:
                    self.listening = false
                    self.error = "Couldn’t start sharing. Allow Local Network access in System Settings, then try again."
                    self.disconnect()
                case .cancelled: self.listening = false
                default: break
                }
            }
            listener.start(queue: .main)
        } catch { self.error = "Couldn’t create a pairing session. Try again." }
    }

    private func updateWiFiPairing() {
        wifiAddress = WiFiAddress.ipv4(interfaceNames: wifiInterfaces)
        guard let code = pairing, let port = listener?.port?.rawValue else { return }
        let updated = code.withWiFiAddress(wifiAddress, port: port)
        if updated != code { pairing = updated }
    }

    func setUSBEnabled(_ enabled: Bool) {
        disconnect()
        usbEnabled = enabled
        if enabled { nextUSBAttempt = 0; tryUSB() }
    }

    private func tryUSB() {
        guard usbEnabled, channel == nil, pending == nil, usbBridge == nil,
              ProcessInfo.processInfo.systemUptime >= nextUSBAttempt, let code = pairing else { return }
        let bridge = USBCableBridge(); usbBridge = bridge
        usbStatus = "Connecting to your iPhone by USB…"
        bridge.onClose = { [weak self, weak bridge] reason in
            guard let self, self.usbBridge === bridge else { return }
            self.usbStatus = reason
            self.channel?.close(reason); self.pending?.close(reason)
            self.usbBridge?.stop(); self.usbBridge = nil
            self.nextUSBAttempt = ProcessInfo.processInfo.systemUptime + 1.5
        }
        bridge.start { [weak self, weak bridge] result in
            guard let self, self.usbEnabled, self.usbBridge === bridge else { return }
            switch result {
            case .failure(let error):
                self.usbStatus = error.localizedDescription
                self.usbBridge?.stop(); self.usbBridge = nil
                self.nextUSBAttempt = ProcessInfo.processInfo.systemUptime + 1.5
            case .success(let endpoint):
                self.accept(NWConnection(to: endpoint, using: PivotNetwork.parameters(for: code)), isUSB: true)
            }
        }
    }

    private func accept(_ connection: NWConnection, isUSB: Bool = false) {
        guard channel == nil, pending == nil, isUSB == usbEnabled else { connection.cancel(); return }
        let candidate = MessageConnection(connection)
        pending = candidate
        candidate.onRoute = { [weak self, weak candidate] route in
            guard let self, self.pending === candidate || self.channel === candidate else { return }
            self.connectionRoute = isUSB ? "USB cable" : route
        }
        candidate.onReady = { [weak self, weak candidate] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self, weak candidate] in
                guard let self, let candidate, self.pending === candidate else { return }
                candidate.close("Pairing timed out.")
            }
        }
        candidate.onMessage = { [weak self, weak candidate] message in
            guard let self, let candidate else { return }
            if self.pending === candidate {
                guard case .hello(let version, let name) = message, version == 1 else { candidate.close(); return }
                self.pending = nil
                self.channel = candidate
                self.phoneName = name
                self.lastHeartbeat = Date()
                self.error = nil
                if isUSB { self.usbStatus = "Connected directly by USB · encrypted" }
                candidate.send(.welcome(name: self.pairing?.name ?? "Mac", accessibility: self.accessibility, paused: self.paused))
            } else if self.channel === candidate {
                self.receive(message)
            }
        }
        candidate.onClose = { [weak self, weak candidate] reason in
            guard let self, let candidate else { return }
            if self.pending === candidate { self.pending = nil; self.connectionRoute = "Disconnected" }
            if self.channel === candidate {
                self.injector.releaseAll()
                self.channel = nil
                self.phoneName = nil
                self.connectionRoute = "Disconnected"
                self.error = reason
            }
            if isUSB {
                self.usbBridge?.stop(); self.usbBridge = nil
                self.nextUSBAttempt = ProcessInfo.processInfo.systemUptime + 1.5
                self.usbStatus = "Waiting for the iPhone’s USB connection…"
            }
        }
        candidate.start()
    }

    private func receive(_ message: ControlMessage) {
        if case .move = message { receivedPointerMessages += 1 }
        // Heartbeats are separate from input, so no input event can keep a dead controller alive.
        if case .ping(let nonce) = message { lastHeartbeat = Date(); channel?.send(.pong(nonce)); return }
        if case .releaseAll = message { injector.releaseAll(); return }
        guard !paused, injector.accessibilityGranted else { return }
        switch message {
        case .move(let x, let y): injector.move(dx: x, dy: y)
        case .button(let button, let down): injector.button(button, down: down)
        case .scroll(let x, let y): injector.scroll(dx: x, dy: y)
        case .key(let key): injector.key(key)
        case .text(let text): injector.text(text)
        default: channel?.close("Unexpected message. Pair again.")
        }
    }

    private func tick() {
        let allowed = injector.accessibilityGranted
        if allowed != accessibility {
            accessibility = allowed
            if !allowed { injector.releaseAll() }
            sendStatus()
        }
        if channel != nil && Date().timeIntervalSince(lastHeartbeat) > 4 { channel?.close("The iPhone stopped responding.") }
        tryUSB()
        #if DEBUG
        writeLiveDiagnostics()
        #endif
    }

    #if DEBUG
    private func writeLiveDiagnostics() {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return }
        let folder = caches.appendingPathComponent("ControlPivot", isDirectory: true)
        let location = CGEvent(source: nil)?.location ?? .zero
        let report: [String: Any] = ["updatedAt": Date().timeIntervalSince1970,
            "build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?",
            "connected": phoneName != nil, "accessibility": accessibility, "paused": paused,
            "route": connectionRoute, "wifiAddress": wifiAddress ?? "", "listening": listening,
            "usbEnabled": usbEnabled, "usbStatus": usbStatus,
            "usbBytesToPhone": usbBridge?.bytesToPhone ?? 0, "usbBytesFromPhone": usbBridge?.bytesFromPhone ?? 0,
            "pointerMessagesReceived": receivedPointerMessages, "pointerEventsPosted": injector.postedMouseMoves,
            "cursorX": location.x, "cursorY": location.y]
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
                .write(to: folder.appendingPathComponent("HostDiagnostics.json"), options: .atomic)
        } catch { /* Diagnostics must not interrupt controls. */ }
    }
    #endif

    private func sendStatus() { channel?.send(.status(accessibility: accessibility, paused: paused)) }

    func disconnect() {
        usbEnabled = false
        usbBridge?.onClose = nil; usbBridge?.stop(); usbBridge = nil
        injector.releaseAll()
        channel?.close()
        pending?.close()
        channel = nil
        pending = nil
        phoneName = nil
        connectionRoute = "Disconnected"
    }

    func copyLink() {
        guard let link = pairing?.link else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link, forType: .string)
    }

    deinit { timer?.invalidate(); listener?.cancel(); usbBridge?.stop(); networkMonitor.cancel(); injector.releaseAll() }
}
