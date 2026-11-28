import Foundation
import CoreVideo
import Vision

struct OpticalStep {
    enum Quality: String { case acquiring, tracking, lowDetail, lost }
    let quality: Quality
    var dx: Double = 0
    var dy: Double = 0
}

/// Tracks scene translation rather than double-integrating accelerometer noise.
/// Buffers must be portrait, unmirrored BGRA. Vision's image coordinates are y-up.
final class OpticalFlow {
    private var previous: CVPixelBuffer?
    private var previousTime: TimeInterval = 0
    private var quietX = 0.0
    private var quietY = 0.0

    func reset() { previous = nil; previousTime = 0; quietX = 0; quietY = 0 }

    func process(_ image: CVPixelBuffer, at time: TimeInterval) -> OpticalStep {
        defer { previous = image; previousTime = time }
        guard Self.texture(in: image) > 4 else { return OpticalStep(quality: .lowDetail) }
        guard let reference = previous, time > previousTime, time - previousTime < 0.16 else {
            return OpticalStep(quality: .acquiring)
        }
        do {
            let request = VNTranslationalImageRegistrationRequest(targetedCVPixelBuffer: image)
            try VNImageRequestHandler(cvPixelBuffer: reference, options: [:]).perform([request])
            guard let result = request.results?.first else { return OpticalStep(quality: .lost) }
            let transform = result.alignmentTransform
            let x = Double(transform.tx), y = Double(transform.ty)
            // Large jumps indicate occlusion, rotation, a lift, or failed registration.
            let limit = Double(min(CVPixelBufferGetWidth(image), CVPixelBufferGetHeight(image))) * 0.12
            guard x.isFinite, y.isFinite, abs(x) < limit, abs(y) < limit,
                  Self.alignmentError(reference, image, tx: x, ty: y) < 24 else {
                quietX = 0; quietY = 0
                return OpticalStep(quality: .lost)
            }
            // Accumulate subpixel motion, but discard tiny oscillating camera noise.
            quietX = quietX * 0.6 + x
            quietY = quietY * 0.6 - y
            let dx = abs(quietX) > 0.16 ? quietX : 0
            let dy = abs(quietY) > 0.16 ? quietY : 0
            if dx != 0 { quietX = 0 }
            if dy != 0 { quietY = 0 }
            return OpticalStep(quality: .tracking, dx: dx, dy: dy)
        } catch { return OpticalStep(quality: .lost) }
    }

    private static func luminance(_ bytes: UnsafePointer<UInt8>, row: Int, x: Int, y: Int) -> Double {
        let p = y * row + x * 4
        return Double(Int(bytes[p]) + 2 * Int(bytes[p + 1]) + Int(bytes[p + 2])) / 4
    }

    private static func texture(in image: CVPixelBuffer) -> Double {
        guard CVPixelBufferGetPixelFormatType(image) == kCVPixelFormatType_32BGRA else { return 0 }
        CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt8.self) else { return 0 }
        let width = CVPixelBufferGetWidth(image), height = CVPixelBufferGetHeight(image), row = CVPixelBufferGetBytesPerRow(image)
        var sum = 0.0, count = 0.0
        for y in stride(from: 8, to: height - 8, by: max(1, height / 24)) {
            for x in stride(from: 8, to: width - 8, by: max(1, width / 24)) {
                let value = luminance(base, row: row, x: x, y: y)
                sum += abs(value - luminance(base, row: row, x: x + 4, y: y))
                sum += abs(value - luminance(base, row: row, x: x, y: y + 4))
                count += 2
            }
        }
        return count > 0 ? sum / count : 0
    }

    private static func alignmentError(_ reference: CVPixelBuffer, _ image: CVPixelBuffer, tx: Double, ty: Double) -> Double {
        CVPixelBufferLockBaseAddress(reference, .readOnly); CVPixelBufferLockBaseAddress(image, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(reference, .readOnly); CVPixelBufferUnlockBaseAddress(image, .readOnly) }
        guard let a = CVPixelBufferGetBaseAddress(reference)?.assumingMemoryBound(to: UInt8.self),
              let b = CVPixelBufferGetBaseAddress(image)?.assumingMemoryBound(to: UInt8.self) else { return .infinity }
        let width = CVPixelBufferGetWidth(image), height = CVPixelBufferGetHeight(image)
        let ar = CVPixelBufferGetBytesPerRow(reference), br = CVPixelBufferGetBytesPerRow(image)
        var error = 0.0, count = 0.0
        // Apply the floating-to-reference transform, converting y-up to buffer y-down.
        for y in stride(from: height / 8, to: height * 7 / 8, by: max(1, height / 20)) {
            for x in stride(from: width / 8, to: width * 7 / 8, by: max(1, width / 20)) {
                let rx = x + Int(tx.rounded()), ry = y - Int(ty.rounded())
                guard rx >= 0, rx < width, ry >= 0, ry < height else { continue }
                error += abs(luminance(a, row: ar, x: rx, y: ry) - luminance(b, row: br, x: x, y: y))
                count += 1
            }
        }
        return count > 0 ? error / count : .infinity
    }
}
