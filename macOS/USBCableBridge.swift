import Foundation
import Network
import Darwin

enum USBLinkError: Error, LocalizedError {
    case unavailable, noDevice, multipleDevices, phoneNotReady, invalidReply

    var errorDescription: String? {
        switch self {
        case .unavailable: return "The Mac’s USB device service is unavailable. Reconnect and unlock the iPhone."
        case .noDevice: return "Plug the iPhone into this Mac, unlock it, and accept Trust or Allow if asked."
        case .multipleDevices: return "For this demo, connect just one iPhone or iPad by USB."
        case .phoneNotReady: return "Choose USB cable in Control Pivot on the iPhone, then scan this Mac’s pairing code."
        case .invalidReply: return "The USB device service sent an unexpected reply. Reconnect the cable."
        }
    }
}

/// A small client for the local usbmuxd plist protocol. Only physical USB devices
/// are eligible; network-paired devices are deliberately excluded.
/// No lockdown services, pairing records, or device contents are requested.
enum USBDeviceSocket {
    static func open(port: UInt16, servicePath: String = "/var/run/usbmuxd") throws -> Int32 {
        let listing = try socket(at: servicePath)
        let devices: [[String: Any]]
        do {
            let response = try request("ListDevices", on: listing)
            devices = try physicalDevices(in: response)
            Darwin.close(listing)
        } catch { Darwin.close(listing); throw error }
        guard !devices.isEmpty else { throw USBLinkError.noDevice }
        guard devices.count == 1 else { throw USBLinkError.multipleDevices }
        guard let deviceID = devices[0]["DeviceID"] as? NSNumber else { throw USBLinkError.invalidReply }

        let stream = try socket(at: servicePath)
        do {
            let response = try request("Connect", on: stream,
                values: ["DeviceID": deviceID, "PortNumber": Int(port.bigEndian)])
            guard (response["Number"] as? NSNumber)?.intValue == 0 else { throw USBLinkError.phoneNotReady }
            // Ownership of this connected byte stream transfers to DispatchIO.
            var unlimited = timeval(tv_sec: 0, tv_usec: 0)
            setsockopt(stream, SOL_SOCKET, SO_RCVTIMEO, &unlimited, socklen_t(MemoryLayout<timeval>.size))
            setsockopt(stream, SOL_SOCKET, SO_SNDTIMEO, &unlimited, socklen_t(MemoryLayout<timeval>.size))
            return stream
        } catch { Darwin.close(stream); throw error }
    }

    static func physicalDevices(in response: [String: Any]) throws -> [[String: Any]] {
        guard let devices = response["DeviceList"] as? [[String: Any]] else { throw USBLinkError.invalidReply }
        return devices.filter { ($0["Properties"] as? [String: Any])?["ConnectionType"] as? String == "USB" }
    }

    private static func socket(at path: String) throws -> Int32 {
        var address = sockaddr_un()
        let bytes = Array(path.utf8CString)
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw USBLinkError.unavailable }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in buffer.copyBytes(from: bytes.map { UInt8(bitPattern: $0) }) }
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw USBLinkError.unavailable }
        var noSignal: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSignal, socklen_t(MemoryLayout<Int32>.size))
        var timeout = timeval(tv_sec: 3, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard result == 0 else { Darwin.close(fd); throw USBLinkError.unavailable }
        return fd
    }

    private static func request(_ message: String, on fd: Int32, values: [String: Any] = [:]) throws -> [String: Any] {
        var fields = values
        fields["MessageType"] = message
        fields["ClientVersionString"] = "ControlPivot"
        fields["ProgName"] = "ControlPivot"
        fields["kLibUSBMuxVersion"] = 3
        let body = try PropertyListSerialization.data(fromPropertyList: fields, format: .xml, options: 0)
        var packet = Data()
        for word in [UInt32(body.count + 16), 1, 8, 1] {
            var little = word.littleEndian
            withUnsafeBytes(of: &little) { packet.append(contentsOf: $0) }
        }
        packet.append(body)
        try packet.withUnsafeBytes { bytes in
            var offset = 0
            while offset < bytes.count {
                let written = Darwin.send(fd, bytes.baseAddress!.advanced(by: offset), bytes.count - offset, 0)
                if written < 0 && errno == EINTR { continue }
                guard written > 0 else { throw USBLinkError.unavailable }
                offset += written
            }
        }
        let header = try read(16, from: fd)
        let words: [UInt32] = stride(from: 0, to: 16, by: 4).map { offset in
            header.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: offset, as: UInt32.self)) }
        }
        guard words[0] >= 16, words[0] <= 262_144, words[1] == 1, words[2] == 8, words[3] == 1 else { throw USBLinkError.invalidReply }
        let reply = try read(Int(words[0]) - 16, from: fd)
        guard let result = try PropertyListSerialization.propertyList(from: reply, options: [], format: nil) as? [String: Any] else { throw USBLinkError.invalidReply }
        return result
    }

    private static func read(_ count: Int, from fd: Int32) throws -> Data {
        var result = Data(count: count)
        try result.withUnsafeMutableBytes { buffer in
            var offset = 0
            while offset < count {
                let received = Darwin.recv(fd, buffer.baseAddress!.advanced(by: offset), count - offset, 0)
                if received < 0 && errno == EINTR { continue }
                guard received > 0 else { throw USBLinkError.unavailable }
                offset += received
            }
        }
        return result
    }
}

/// A loopback-only forwarder lets Network.framework apply the same end-to-end
/// TLS-PSK authentication over the USB stream. It forwards encrypted bytes only.
/// DispatchIO owns the descriptor and bounds each direction to a 16 KiB read.
final class USBCableBridge {
    private var generation = UUID()
    private var listener: NWListener?
    private var peer: NWConnection?
    private var stream: DispatchIO?
    private var outstandingSends = 0
    private var readFinished = false
    private(set) var bytesToPhone = 0
    private(set) var bytesFromPhone = 0
    var onClose: ((String) -> Void)?

    func start(servicePath: String = "/var/run/usbmuxd", completion: @escaping (Result<NWEndpoint, Error>) -> Void) {
        stop()
        let token = generation
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try USBDeviceSocket.open(port: PivotNetwork.usbPort.rawValue, servicePath: servicePath) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else {
                    if case .success(let fd) = result { Darwin.close(fd) }; return
                }
                switch result {
                case .failure(let error): completion(.failure(error))
                case .success(let fd): self.listen(fd: fd, token: token, completion: completion)
                }
            }
        }
    }

    private func listen(fd: Int32, token: UUID, completion: @escaping (Result<NWEndpoint, Error>) -> Void) {
        stream = DispatchIO(type: .stream, fileDescriptor: fd, queue: .global(qos: .userInteractive)) { _ in Darwin.close(fd) }
        stream?.setLimit(lowWater: 1)
        let tcp = NWProtocolTCP.Options(); tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        do {
            let listener = try NWListener(using: parameters)
            self.listener = listener
            var completed = false
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                guard let self, self.generation == token, !completed else { return }
                switch state {
                case .ready:
                    guard let port = listener?.port else { return }
                    completed = true
                    completion(.success(.hostPort(host: "127.0.0.1", port: port)))
                case .failed(let error): completed = true; self.stop(); completion(.failure(error))
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in
                guard let self, self.generation == token, self.peer == nil else { connection.cancel(); return }
                self.peer = connection
                self.listener?.cancel(); self.listener = nil
                connection.stateUpdateHandler = { [weak self] state in
                    guard let self, self.generation == token else { return }
                    switch state {
                    case .ready: self.readUSB(token: token); self.readMac(token: token)
                    case .failed: self.end("USB forwarding stopped. Reconnect the cable.")
                    default: break
                    }
                }
                connection.start(queue: .main)
            }
            listener.start(queue: .main)
        } catch { stop(); completion(.failure(error)) }
    }

    private func readUSB(token: UUID) {
        guard generation == token else { return }
        readFinished = false
        var received = 0
        stream?.read(offset: 0, length: 16_384, queue: .main) { [weak self] done, data, error in
            guard let self, self.generation == token else { return }
            guard error == 0 else { self.end("USB cable disconnected."); return }
            if let data, !data.isEmpty {
                received += data.count
                self.bytesFromPhone += data.count
                self.outstandingSends += 1
                self.peer?.send(content: Data(data), completion: .contentProcessed { [weak self] error in
                    guard let self, self.generation == token else { return }
                    self.outstandingSends -= 1
                    if error != nil { self.end("USB forwarding stopped."); return }
                    if self.readFinished && self.outstandingSends == 0 { self.readUSB(token: token) }
                })
            } else if done && received == 0 { self.end("USB cable disconnected."); return }
            self.readFinished = done
            if done && self.outstandingSends == 0 { self.readUSB(token: token) }
        }
    }

    private func readMac(token: UUID) {
        guard generation == token else { return }
        peer?.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, complete, error in
            guard let self, self.generation == token else { return }
            guard error == nil, let data, !data.isEmpty else { self.end("USB connection closed."); return }
            self.bytesToPhone += data.count
            let bytes = data.withUnsafeBytes { DispatchData(bytes: $0) }
            self.stream?.write(offset: 0, data: bytes, queue: .main) { [weak self] done, _, error in
                guard let self, self.generation == token else { return }
                if error != 0 { self.end("USB cable disconnected.") }
                else if done {
                    if complete { self.end("USB connection closed.") }
                    else { self.readMac(token: token) }
                }
            }
        }
    }

    private func end(_ reason: String) { stop(); onClose?(reason) }

    func stop() {
        generation = UUID()
        listener?.cancel(); listener = nil
        peer?.stateUpdateHandler = nil; peer?.cancel(); peer = nil
        stream?.close(flags: .stop); stream = nil
        outstandingSends = 0; readFinished = false
    }

    deinit { listener?.cancel(); peer?.cancel(); stream?.close(flags: .stop) }
}
