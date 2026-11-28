import Foundation
import CoreVideo

private var count = 0
private func check(_ condition: @autoclosure () -> Bool, _ message: String) {
    guard condition() else { fatalError("FAIL: \(message)") }
    count += 1
}
private func rejects(_ message: String, _ operation: () throws -> Void) {
    do { try operation(); fatalError("FAIL: \(message)") }
    catch { count += 1 }
}

private func frame(shiftX: Int = 0, shiftY: Int = 0, blank: Bool = false) -> CVPixelBuffer {
    let width = 320, height = 480
    var image: CVPixelBuffer?
    CVPixelBufferCreate(kCFAllocatorDefault, width, height, kCVPixelFormatType_32BGRA,
                        [kCVPixelBufferCGImageCompatibilityKey: true, kCVPixelBufferCGBitmapContextCompatibilityKey: true] as CFDictionary, &image)
    let result = image!
    CVPixelBufferLockBaseAddress(result, [])
    let bytes = CVPixelBufferGetBaseAddress(result)!.assumingMemoryBound(to: UInt8.self)
    let row = CVPixelBufferGetBytesPerRow(result)
    for y in 0..<height {
        for x in 0..<width {
            let px = x - shiftX, py = y - shiftY
            let noise = ((px &* 73) ^ (py &* 137) ^ ((px / 13) &* (py / 17))) & 31
            let signal = 115 + 47 * sin(Double(px) * 0.16) + 41 * cos(Double(py) * 0.13) + Double(noise)
            let value = blank ? UInt8(125) : UInt8(max(0, min(255, signal)))
            let i = y * row + x * 4
            bytes[i] = value; bytes[i + 1] = value; bytes[i + 2] = value; bytes[i + 3] = 255
        }
    }
    CVPixelBufferUnlockBaseAddress(result, [])
    return result
}

@main
struct CoreChecks {
    static func main() throws {
        let pair = try PairingCode.fresh(name: "MacBook & Studio")
        check(pair.key.count == 32, "QR secret has 256 bits")
        let decodedPair = try PairingCode(link: pair.link)
        check(decodedPair == pair, "QR URL roundtrip and escaping")
        let second = try PairingCode.fresh(name: "MacBook")
        check(pair.key != second.key && pair.id != second.id, "Regeneration revokes old credentials")
        rejects("Wrong URL scheme") { _ = try PairingCode(link: pair.link.replacingOccurrences(of: "controlpivot:", with: "https:")) }
        rejects("Duplicate query fields") { _ = try PairingCode(link: pair.link + "&v=1") }
        rejects("No weak keys") { _ = try PairingCode(link: "controlpivot://pair?v=1&id=\(pair.id.uuidString)&name=Mac&key=YQ==") }
        rejects("Future protocol version") { _ = try PairingCode(link: pair.link.replacingOccurrences(of: "v=1", with: "v=3")) }
        let wifi = pair.withWiFiAddress("192.168.1.25", port: 54321)
        let decodedWiFi = try PairingCode(link: wifi.link)
        check(decodedWiFi == wifi && decodedWiFi.address == "192.168.1.25" && decodedWiFi.port == 54321, "QR carries a direct Wi-Fi endpoint with the same authentication key")
        check(pair.withWiFiAddress(nil, port: 54321) == pair, "No Wi-Fi address keeps the legacy discovery QR valid")
        rejects("Reject multicast address") { _ = try PairingCode(link: wifi.link.replacingOccurrences(of: "192.168.1.25", with: "224.0.0.1")) }
        rejects("Reject loopback address in a pairing QR") { _ = try PairingCode(link: wifi.link.replacingOccurrences(of: "192.168.1.25", with: "127.0.0.1")) }
        rejects("Reject malformed IPv4") { _ = try PairingCode(link: wifi.link.replacingOccurrences(of: "192.168.1.25", with: "999.1.2.3")) }
        rejects("Reject ambiguous IPv4") { _ = try PairingCode(link: wifi.link.replacingOccurrences(of: "192.168.1.25", with: "192.168.001.25")) }
        rejects("Reject zero port") { _ = try PairingCode(link: wifi.link.replacingOccurrences(of: "54321", with: "0")) }
        rejects("Reject out-of-range port") { _ = try PairingCode(link: wifi.link.replacingOccurrences(of: "54321", with: "65536")) }
        rejects("Oversized link") { _ = try PairingCode(link: String(repeating: "a", count: 1025)) }
        rejects("URL with injected credentials") { _ = try PairingCode(link: pair.link.replacingOccurrences(of: "://pair", with: "://name:password@pair")) }

        let messages: [ControlMessage] = [.hello(version: 1, name: "iPhone"), .welcome(name: "Mac", accessibility: false, paused: true),
            .status(accessibility: true, paused: false), .move(dx: 1.25, dy: -3.5), .button(.left, down: true), .button(.right, down: false),
            .scroll(dx: 12, dy: -13), .text("Hello 👋🏽 café"), .releaseAll, .ping(42), .pong(42)] + RemoteKey.allCases.map { .key($0) }
        var combined = Data()
        for message in messages {
            let encoded = try MessageFramer.encode(message)
            var parser = MessageFramer()
            var decoded: [ControlMessage] = []
            for byte in encoded { decoded += try parser.append(Data([byte])) }
            check(decoded == [message], "Byte-by-byte framing: \(message)")
            combined.append(encoded)
        }
        var parser = MessageFramer()
        let coalesced = try parser.append(combined)
        check(coalesced == messages, "Coalesced TCP writes")
        var splitParser = MessageFramer()
        var splitMessages: [ControlMessage] = []
        for start in stride(from: 0, to: combined.count, by: 37) {
            splitMessages += try splitParser.append(Data(combined[start..<min(start + 37, combined.count)]))
        }
        check(splitMessages == messages, "Arbitrary frame boundaries")
        rejects("Reject overlong frame before allocation") { var f = MessageFramer(); _ = try f.append(Data([255, 255, 255, 255])) }
        rejects("Reject empty frame") { var f = MessageFramer(); _ = try f.append(Data([0, 0, 0, 0])) }
        rejects("Reject unknown command") { var f = MessageFramer(); let body = Data("{\"shell\":{\"command\":\"echo unsafe\"}}".utf8); _ = try f.append(Data([0, 0, 0, UInt8(body.count)]) + body) }
        rejects("Reject excessive pointer movement") { _ = try MessageFramer.encode(.move(dx: 401, dy: 0)) }
        rejects("Reject nonfinite movement") { _ = try MessageFramer.encode(.move(dx: .infinity, dy: 0)) }
        rejects("Reject NaN") { _ = try MessageFramer.encode(.scroll(dx: .nan, dy: 0)) }
        rejects("Reject large scroll") { _ = try MessageFramer.encode(.scroll(dx: 0, dy: 181)) }
        rejects("Reject unbounded typing") { _ = try MessageFramer.encode(.text(String(repeating: "a", count: 513))) }
        rejects("Reject control in device name") { _ = try MessageFramer.encode(.hello(version: 1, name: "Mac\nName")) }
        rejects("Reject incompatible version") { _ = try MessageFramer.encode(.hello(version: 2, name: "Mac")) }

        let screens = [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: -1920, y: -300, width: 1920, height: 1080)]
        check(PointerGeometry.clamp(CGPoint(x: -500, y: -100), to: screens) == CGPoint(x: -500, y: -100), "Negative external display coordinates")
        check(PointerGeometry.clamp(CGPoint(x: 1600, y: 400), to: screens) == CGPoint(x: 1439, y: 400), "Clamp to screen edge")
        check(PointerGeometry.clamp(CGPoint(x: 200, y: -200), to: screens) == CGPoint(x: 200, y: 0), "Stay out of gap between displays")
        var clicks = ClickSequence()
        check(clicks.register(at: .zero, time: 1, interval: 0.5) == 1, "First click")
        check(clicks.register(at: .zero, time: 1.2, interval: 0.5) == 2, "Double click")
        check(clicks.register(at: .zero, time: 2, interval: 0.5) == 1, "Click timeout")
        check(clicks.register(at: CGPoint(x: 20, y: 20), time: 2.1, interval: 0.5) == 1, "Moving resets double click")

        let tracker = OpticalFlow()
        let original = frame()
        let shifted = frame(shiftX: -4, shiftY: -6)
        check(tracker.process(original, at: 1).quality == .acquiring, "Warmup does not move pointer")
        let step = tracker.process(shifted, at: 1.033)
        check(step.quality == .tracking, "Known camera translation is tracked (\(step.quality))")
        check(abs(step.dx - 4) < 0.5 && abs(step.dy - 6) < 0.5, "Camera-to-pointer axes: expected (4, 6), got (\(step.dx), \(step.dy))")
        let stopped = tracker.process(shifted, at: 1.066)
        check(stopped.quality == .tracking && abs(stopped.dx) < 0.1 && abs(stopped.dy) < 0.1, "Stationary camera does not integrate drift")
        check(tracker.process(frame(blank: true), at: 1.099).quality == .lowDetail, "Blank ceiling suppresses cursor movement")
        tracker.reset()
        check(tracker.process(original, at: 2).quality == .acquiring, "Reposition resets reference")
        check(tracker.process(shifted, at: 3).quality == .acquiring, "Dropped frames reacquire instead of jumping")
        tracker.reset()
        _ = tracker.process(original, at: 4)
        let opposite = tracker.process(frame(shiftX: 5, shiftY: 3), at: 4.033)
        check(opposite.quality == .tracking && abs(opposite.dx + 5) < 0.5 && abs(opposite.dy + 3) < 0.5, "Reverse physical movement preserves both axes")
        print("PASS: \(count) protocol, validation, framing, and optical tracking checks")
    }
}
