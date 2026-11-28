import Foundation
import Security

enum MouseButton: String, Codable { case left, right }

enum RemoteKey: String, Codable, CaseIterable {
    case left, right, up, down, space, enter, escape, backspace
    case playPause, previousTrack, nextTrack, volumeUp, volumeDown, mute
    case appSwitcher, spotlight, blackout, startKeynote
}

enum ControlMessage: Codable, Equatable {
    case hello(version: Int, name: String)
    case welcome(name: String, accessibility: Bool, paused: Bool)
    case status(accessibility: Bool, paused: Bool)
    case move(dx: Double, dy: Double)
    case button(MouseButton, down: Bool)
    case scroll(dx: Double, dy: Double)
    case key(RemoteKey)
    case text(String)
    case releaseAll
    case ping(UInt64)
    case pong(UInt64)

    var isValid: Bool {
        switch self {
        case .hello(let version, let name): return version == 1 && Self.validName(name)
        case .welcome(let name, _, _): return Self.validName(name)
        case .move(let x, let y): return x.isFinite && y.isFinite && abs(x) <= 400 && abs(y) <= 400
        case .scroll(let x, let y): return x.isFinite && y.isFinite && abs(x) <= 180 && abs(y) <= 180
        case .text(let value): return !value.isEmpty && value.utf16.count <= 512 && !value.contains("\0")
        default: return true
        }
    }

    static func validName(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 128 && !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    }
}

enum ProtocolError: Error, LocalizedError {
    case invalidPairing, invalidFrame, invalidMessage
    var errorDescription: String? {
        switch self {
        case .invalidPairing: return "This pairing code isn’t valid. Scan the code in Control Pivot on your Mac."
        case .invalidFrame, .invalidMessage: return "The connection sent an unsupported message. Pair again."
        }
    }
}

struct PairingCode: Equatable {
    static let serviceType = "_controlpivot._tcp"
    let id: UUID
    let name: String
    let key: Data
    let address: String?
    let port: UInt16?

    static func fresh(name: String) throws -> PairingCode {
        var bytes = [UInt8](repeating: 0, count: 32)
        let result = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard result == errSecSuccess else { throw ProtocolError.invalidPairing }
        return PairingCode(id: UUID(), name: String(name.prefix(40)), key: Data(bytes))
    }

    var link: String {
        var parts = URLComponents()
        parts.scheme = "controlpivot"
        parts.host = "pair"
        parts.queryItems = [URLQueryItem(name: "v", value: address == nil ? "1" : "2"), URLQueryItem(name: "id", value: id.uuidString),
                            URLQueryItem(name: "name", value: name), URLQueryItem(name: "key", value: key.base64EncodedString())]
        if let address, let port {
            parts.queryItems! += [URLQueryItem(name: "address", value: address), URLQueryItem(name: "port", value: String(port))]
        }
        return parts.string!
    }

    init(id: UUID, name: String, key: Data, address: String? = nil, port: UInt16? = nil) {
        self.id = id; self.name = name; self.key = key; self.address = address; self.port = port
    }

    func withWiFiAddress(_ address: String?, port: UInt16?) -> PairingCode {
        guard let address, Self.validIPv4(address), let port, port > 0 else {
            return PairingCode(id: id, name: name, key: key)
        }
        return PairingCode(id: id, name: name, key: key, address: address, port: port)
    }

    static func validIPv4(_ value: String) -> Bool {
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4, value.utf8.count <= 15,
              parts.allSatisfy({ part in
                  guard !part.isEmpty, part.allSatisfy(\.isNumber), let number = UInt8(part) else { return false }
                  return String(number) == part
              }),
              let first = UInt8(parts[0]), first > 0, first != 127, first < 224 else { return false }
        return true
    }

    init(link: String) throws {
        guard link.utf8.count < 1024,
              let parts = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "controlpivot", parts.host == "pair", parts.user == nil, parts.password == nil,
              parts.port == nil, parts.path.isEmpty, parts.fragment == nil,
              let items = parts.queryItems, Set(items.map(\.name)).count == items.count,
              let version = items.first(where: { $0.name == "v" })?.value,
              (version == "1" && items.count == 4) || (version == "2" && items.count == 6),
              let idString = items.first(where: { $0.name == "id" })?.value, let id = UUID(uuidString: idString),
              let name = items.first(where: { $0.name == "name" })?.value, ControlMessage.validName(name),
              let encoded = items.first(where: { $0.name == "key" })?.value,
              let key = Data(base64Encoded: encoded), key.count == 32 else { throw ProtocolError.invalidPairing }
        if version == "2" {
            guard let address = items.first(where: { $0.name == "address" })?.value, Self.validIPv4(address),
                  let portString = items.first(where: { $0.name == "port" })?.value,
                  let port = UInt16(portString), port > 0 else { throw ProtocolError.invalidPairing }
            self.init(id: id, name: name, key: key, address: address, port: port)
        } else { self.init(id: id, name: name, key: key) }
    }
}

/// A bounded, length-prefixed JSON stream. TCP can split or combine any write.
struct MessageFramer {
    static let maximumPayload = 8192
    private var buffer = Data()

    static func encode(_ message: ControlMessage) throws -> Data {
        guard message.isValid else { throw ProtocolError.invalidMessage }
        let body = try JSONEncoder().encode(message)
        guard !body.isEmpty && body.count <= maximumPayload else { throw ProtocolError.invalidFrame }
        let count = UInt32(body.count)
        var result = Data([UInt8(count >> 24), UInt8((count >> 16) & 255), UInt8((count >> 8) & 255), UInt8(count & 255)])
        result.append(body)
        return result
    }

    mutating func append(_ data: Data) throws -> [ControlMessage] {
        // The network reader delivers at most one payload's worth per read.
        guard data.count <= Self.maximumPayload + 4 else { throw ProtocolError.invalidFrame }
        buffer.append(data)
        var messages: [ControlMessage] = []
        while buffer.count >= 4 {
            let size = buffer.prefix(4).reduce(0) { ($0 << 8) | Int($1) }
            guard size > 0 && size <= Self.maximumPayload else { throw ProtocolError.invalidFrame }
            guard buffer.count >= 4 + size else { break }
            let payload = Data(buffer.dropFirst(4).prefix(size))
            let message = try JSONDecoder().decode(ControlMessage.self, from: payload)
            guard message.isValid else { throw ProtocolError.invalidMessage }
            messages.append(message)
            buffer.removeFirst(4 + size)
        }
        return messages
    }
}
