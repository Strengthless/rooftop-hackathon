import Foundation
import Network
import Security

enum PivotNetwork {
    // The iPhone listens on loopback for the Mac's USB port forwarder.
    static let usbPort: NWEndpoint.Port = 49175

    static func usbListenerParameters(for code: PairingCode) -> NWParameters {
        let parameters = parameters(for: code)
        parameters.includePeerToPeer = false
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: usbPort)
        return parameters
    }

    /// A random 256-bit QR secret authenticates both endpoints. No certificate bypass.
    /// Network's TLS-PSK support requires TLS 1.2 and the NWConnection API.
    static func parameters(for code: PairingCode, requireWiFi: Bool = false) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_max_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_append_tls_ciphersuite(options, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        let secret = code.key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data(code.id.uuidString.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(options, secret as __DispatchData, identity as __DispatchData)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 10
        let parameters = NWParameters(tls: tls, tcp: tcp)
        parameters.includePeerToPeer = true
        if requireWiFi { parameters.requiredInterfaceType = .wifi }
        return parameters
    }
}

/// All callbacks and mutations run on the supplied serial queue (main in apps).
final class MessageConnection {
    let connection: NWConnection
    private let queue: DispatchQueue
    private var framer = MessageFramer()
    private var closed = false
    private var pendingWrites = 0
    private var timeout: DispatchWorkItem?
    private let connectionTimeout: TimeInterval
    var onReady: (() -> Void)?
    var onMessage: ((ControlMessage) -> Void)?
    var onClose: ((String?) -> Void)?
    var onRoute: ((String) -> Void)?

    init(_ connection: NWConnection, queue: DispatchQueue = .main, timeout: TimeInterval = 12) {
        self.connection = connection
        self.queue = queue
        self.connectionTimeout = timeout
    }

    func start() {
        let timeout = DispatchWorkItem { [weak self] in self?.close("Couldn’t reach your Mac. Check Wi-Fi, Local Network access, and the pairing code.") }
        self.timeout = timeout
        queue.asyncAfter(deadline: .now() + connectionTimeout, execute: timeout)
        connection.pathUpdateHandler = { [weak self] path in
            let route = path.usesInterfaceType(.wifi) ? "Wi-Fi" : path.usesInterfaceType(.wiredEthernet) ? "Ethernet / USB" : "Peer-to-peer / other"
            self?.onRoute?(route)
        }
        connection.stateUpdateHandler = { [weak self] state in
            guard let self, !self.closed else { return }
            switch state {
            case .ready:
                self.timeout?.cancel()
                self.receive()
                self.onReady?()
            case .failed(let error):
                self.close("Connection failed. \(error.localizedDescription) Check Wi-Fi and Local Network access on both devices.")
            case .cancelled: self.close(nil)
            default: break
            }
        }
        connection.start(queue: queue)
    }

    func send(_ message: ControlMessage) {
        guard !closed else { return }
        do {
            let data = try MessageFramer.encode(message)
            // Disconnect on an unusably slow link rather than queue stale mouse or button events.
            guard pendingWrites < 90 else { close("The connection fell behind. Reconnect to continue."); return }
            pendingWrites += 1
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                guard let self else { return }
                self.pendingWrites -= 1
                if error != nil { self.close("Connection lost. Reconnect to continue.") }
            })
        } catch { close(error.localizedDescription) }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: MessageFramer.maximumPayload + 4) { [weak self] data, _, complete, error in
            guard let self, !self.closed else { return }
            do {
                if let data {
                    for message in try self.framer.append(data) {
                        guard !self.closed else { return }
                        self.onMessage?(message)
                    }
                }
            } catch { self.close(error.localizedDescription); return }
            if complete || error != nil { self.close("Connection closed. Reconnect to continue.") }
            else { self.receive() }
        }
    }

    func close(_ reason: String? = nil) {
        guard !closed else { return }
        closed = true
        timeout?.cancel()
        connection.stateUpdateHandler = nil
        connection.pathUpdateHandler = nil
        connection.cancel()
        let callback = onClose
        onClose = nil
        onMessage = nil
        onReady = nil
        onRoute = nil
        callback?(reason)
    }

    deinit { timeout?.cancel(); connection.cancel() }
}
