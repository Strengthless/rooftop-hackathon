import AppKit

let root = URL(fileURLWithPath: CommandLine.arguments[1])

func icon(size: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 3, hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let scale = CGFloat(size) / 1024
    let transform = NSAffineTransform(); transform.scale(by: scale); transform.concat()
    NSColor(red: 0.055, green: 0.063, blue: 0.063, alpha: 1).setFill()
    NSBezierPath(rect: NSRect(x: 0, y: 0, width: 1024, height: 1024)).fill()
    let green = NSColor(red: 0.82, green: 0.96, blue: 0.47, alpha: 1)
    green.setStroke()
    let mouse = NSBezierPath(roundedRect: NSRect(x: 302, y: 222, width: 420, height: 600), xRadius: 210, yRadius: 210)
    mouse.lineWidth = 42; mouse.stroke()
    let line = NSBezierPath(); line.move(to: NSPoint(x: 512, y: 790)); line.line(to: NSPoint(x: 512, y: 620)); line.lineWidth = 36; line.lineCapStyle = .round; line.stroke()
    green.setFill()
    NSBezierPath(ovalIn: NSRect(x: 665, y: 170, width: 150, height: 150)).fill()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for platform in ["iOS", "macOS"] {
    let catalog = root.appendingPathComponent("\(platform)/Assets.xcassets")
    let appIcon = catalog.appendingPathComponent("AppIcon.appiconset")
    try FileManager.default.createDirectory(at: appIcon, withIntermediateDirectories: true)
    let entries: [[String: String]]
    if platform == "iOS" {
        try icon(size: 1024).write(to: appIcon.appendingPathComponent("AppIcon.png"))
        entries = [["filename": "AppIcon.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"]]
    } else {
        var values: [[String: String]] = []
        for size in [16, 32, 128, 256, 512] {
            for scale in [1, 2] {
                let name = "icon_\(size)@\(scale)x.png"
                try icon(size: size * scale).write(to: appIcon.appendingPathComponent(name))
                values.append(["filename": name, "idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x"])
            }
        }
        entries = values
    }
    let data = try JSONSerialization.data(withJSONObject: ["images": entries, "info": ["author": "xcode", "version": 1]], options: [.prettyPrinted, .sortedKeys])
    try data.write(to: appIcon.appendingPathComponent("Contents.json"))
    try Data("{\"info\":{\"author\":\"xcode\",\"version\":1}}".utf8).write(to: catalog.appendingPathComponent("Contents.json"))
}
let background = root.appendingPathComponent("iOS/Assets.xcassets/LaunchBackground.colorset")
try FileManager.default.createDirectory(at: background, withIntermediateDirectories: true)
try Data("""
{"colors":[{"idiom":"universal","color":{"color-space":"srgb","components":{"red":"0.055","green":"0.063","blue":"0.063","alpha":"1.000"}}}],"info":{"author":"xcode","version":1}}
""".utf8).write(to: background.appendingPathComponent("Contents.json"))
print("Generated iOS and Mac app icons")
