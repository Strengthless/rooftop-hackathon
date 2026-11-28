import Foundation
import Network

enum CheckError: Error { case timeout, failed(String) }

/// Exercises the actual encrypted transport on loopback. Never posts system input.
final class TransportCheck {
    private let queue = DispatchQueue(label: "controlpivot.networkchecks")
    private let done = DispatchSemaphore(value: 0)
    private var listener: NWListener?
    private var server: MessageConnection?
    private var client: MessageConnection?
    private var result: Result<Void, Error>?
    private var sawInput = false
    private var discovery: PeerDiscovery?

    func run(correctKey: Bool, discover: Bool = false) throws {
        let code = try PairingCode.fresh(name: "Transport test")
        let clientCode = correctKey ? code : PairingCode(id: code.id, name: code.name, key: try PairingCode.fresh(name: "Other").key)
        let listener = try NWListener(using: PivotNetwork.parameters(for: code), on: .any)
        self.listener = listener
        if discover { listener.service = NWListener.Service(name: code.id.uuidString, type: PairingCode.serviceType) }
        listener.newConnectionHandler = { connection in
            let server = MessageConnection(connection, queue: self.queue)
            self.server = server
            server.onReady = {
                if !correctKey { self.finish(.failure(CheckError.failed("Server accepted the wrong PSK"))) }
            }
            server.onClose = { reason in
                if !correctKey {
                    if reason?.hasPrefix("Connection failed.") == true { self.finish(.success(())) }
                    else { self.finish(.failure(CheckError.failed("Server did not reject the incorrect PSK"))) }
                }
            }
            server.onMessage = { message in
                guard correctKey else { self.finish(.failure(CheckError.failed("Wrong key delivered a message"))); return }
                switch message {
                case .hello(version: 1, name: "Test controller"):
                    server.send(.welcome(name: "Test host", accessibility: true, paused: false))
                case .move(dx: 12.5, dy: -8): self.sawInput = true
                case .releaseAll:
                    guard self.sawInput else { self.finish(.failure(CheckError.failed("Input order changed"))); return }
                    server.send(.pong(99))
                default: self.finish(.failure(CheckError.failed("Unexpected message at server")))
                }
            }
            server.start()
        }
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready:
                guard let port = listener.port else { self.finish(.failure(CheckError.failed("No listener port"))); return }
                let startClient: (NWEndpoint) -> Void = { endpoint in
                let client = MessageConnection(NWConnection(to: endpoint, using: PivotNetwork.parameters(for: clientCode)), queue: self.queue)
                self.client = client
                client.onReady = {
                    if !correctKey { self.finish(.failure(CheckError.failed("Wrong PSK authenticated"))) }
                    else { client.send(.hello(version: 1, name: "Test controller")) }
                }
                client.onMessage = { message in
                    switch message {
                    case .welcome(name: "Test host", accessibility: true, paused: false):
                        client.send(.move(dx: 12.5, dy: -8)); client.send(.releaseAll)
                    case .pong(99): self.finish(.success(()))
                    default: self.finish(.failure(CheckError.failed("Unexpected message at client")))
                    }
                }
                client.onClose = { reason in
                    if !correctKey {
                        if reason?.hasPrefix("Connection failed.") == true { self.finish(.success(())) }
                        else { self.finish(.failure(CheckError.failed("Wrong-key attempt timed out instead of failing TLS"))) }
                    }
                }
                client.start()
                }
                if discover {
                    let discovery = PeerDiscovery(queue: self.queue)
                    self.discovery = discovery
                    discovery.find(code.id, timeout: 7) { result in
                        switch result {
                        case .success(let endpoint): startClient(endpoint)
                        case .failure(let error): self.finish(.failure(error))
                        }
                    }
                } else { startClient(.hostPort(host: "127.0.0.1", port: port)) }
            case .failed(let error): self.finish(.failure(error))
            default: break
            }
        }
        listener.start(queue: queue)
        guard done.wait(timeout: .now() + 16) == .success else { throw CheckError.timeout }
        let outcome = result!
        queue.sync { self.discovery?.stop(); self.client?.onClose = nil; self.client?.close(); self.server?.close(); self.listener?.cancel() }
        try outcome.get()
    }

    private func finish(_ outcome: Result<Void, Error>) {
        guard result == nil else { return }
        result = outcome
        done.signal()
    }
}

@main
struct NetworkChecks {
    static func main() throws {
        let code = try PairingCode.fresh(name: "Wi-Fi policy test")
        guard PivotNetwork.parameters(for: code, requireWiFi: true).requiredInterfaceType == .wifi else {
            throw CheckError.failed("App connections must require Wi-Fi rather than a USB route")
        }
        print("PASS: app connection parameters require a Wi-Fi interface")
        try TransportCheck().run(correctKey: true)
        print("PASS: TLS-PSK pairing and ordered control messages over TCP")
        try TransportCheck().run(correctKey: false)
        print("PASS: wrong QR secret rejected by TLS before input is accepted")
        try TransportCheck().run(correctKey: true, discover: true)
        print("PASS: fresh Bonjour discovery followed by authenticated control messages")
    }
}
