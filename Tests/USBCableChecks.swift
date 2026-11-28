import Foundation
import Network

/// Uses a fake local usbmuxd service, never a physical device or system input.
/// Exercises the production bridge, reversed TLS roles, fragmentation, and more
/// than one 16 KiB forwarding read while checking every ordered movement.
@main
enum USBCableChecks {
    static var listener: NWListener?
    static var phone: MessageConnection?
    static var mac: MessageConnection?
    static let bridge = USBCableBridge()
    static var timer: DispatchSourceTimer?
    static var sent = 0
    static var received = 0
    static var finished = false

    static func main() throws {
        guard CommandLine.arguments.count == 2 else { fatalError("Expected fake USB service socket path") }
        let code = try PairingCode.fresh(name: "USB bridge check")
        let parameters = PivotNetwork.usbListenerParameters(for: code)
        guard !parameters.includePeerToPeer else { fatalError("USB listener must not browse peer-to-peer") }
        let listener = try NWListener(using: parameters)
        self.listener = listener
        bridge.onClose = { fail($0) }
        listener.newConnectionHandler = { connection in
            let phone = MessageConnection(connection); self.phone = phone
            phone.onReady = { phone.send(.hello(version: 1, name: "USB test iPhone")) }
            phone.onClose = { fail($0 ?? "Phone connection closed") }
            phone.onMessage = { message in
                switch message {
                case .welcome(name: "USB test Mac", accessibility: true, paused: false):
                    let timer = DispatchSource.makeTimerSource(queue: .main); self.timer = timer
                    timer.schedule(deadline: .now(), repeating: .milliseconds(2))
                    timer.setEventHandler {
                        if sent < 600 {
                            phone.send(.move(dx: Double(sent % 400), dy: Double(-(sent % 3)))); sent += 1
                        } else { timer.cancel(); phone.send(.releaseAll) }
                    }
                    timer.resume()
                case .pong(600):
                    guard received == 600, bridge.bytesFromPhone > 16_384 else { fail("Forwarding stopped before the second buffer"); return }
                    finished = true
                    print("PASS: USB-only device selection, fragmented USB framing, authenticated reversed TLS roles, and 600 ordered inputs across multiple relay buffers")
                    bridge.onClose = nil; bridge.stop(); listener.cancel()
                    exit(0)
                default: fail("Unexpected message at simulated iPhone")
                }
            }
            phone.start()
        }
        listener.stateUpdateHandler = { state in
            if case .ready = state {
                bridge.start(servicePath: CommandLine.arguments[1]) { result in
                    switch result {
                    case .failure(let error): fail(error.localizedDescription)
                    case .success(let endpoint):
                        let mac = MessageConnection(NWConnection(to: endpoint, using: PivotNetwork.parameters(for: code)))
                        self.mac = mac
                        mac.onClose = { fail($0 ?? "Mac connection closed") }
                        mac.onMessage = { message in
                            switch message {
                            case .hello(version: 1, name: "USB test iPhone"):
                                mac.send(.welcome(name: "USB test Mac", accessibility: true, paused: false))
                            case .move(let x, let y):
                                guard x == Double(received % 400), y == Double(-(received % 3)) else { fail("USB input order or content changed"); return }
                                received += 1
                            case .releaseAll:
                                guard received == 600 else { fail("USB release overtook movement"); return }
                                mac.send(.pong(600))
                            default: fail("Unexpected message at simulated Mac")
                            }
                        }
                        mac.start()
                    }
                }
            } else if case .failed(let error) = state { fail(error.localizedDescription) }
        }
        listener.start(queue: .main)
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { fail("USB bridge test timed out") }
        dispatchMain()
    }

    static func fail(_ reason: String) {
        guard !finished else { return }
        finished = true
        fputs("FAIL: \(reason)\n", stderr)
        exit(1)
    }
}
