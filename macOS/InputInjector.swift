import AppKit
import ApplicationServices
import IOKit.hidsystem

final class InputInjector {
    private var pressed: Set<MouseButton> = []
    private var clicks: [MouseButton: ClickSequence] = [:]
    private var pointer = RelativePointerAccumulator()
    private(set) var postedMouseMoves = 0
    private let source = CGEventSource(stateID: .hidSystemState)
    private var displays: [CGRect] = []
    private var position = CursorStreamPosition()
    private var screenObserver: NSObjectProtocol?

    init() {
        refreshDisplays()
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main) { [weak self] _ in self?.refreshDisplays() }
    }

    private func refreshDisplays() {
        displays = NSScreen.screens.compactMap { screen -> CGRect? in
            guard let id = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else { return nil }
            return CGDisplayBounds(id)
        }
        position.reset()
    }

    var accessibilityGranted: Bool { AXIsProcessTrusted() }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func move(dx: Double, dy: Double) {
        guard accessibilityGranted else { return }
        let delta = pointer.consume(SIMD2(dx, dy))
        guard delta != .zero else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard let location = position.baseline(at: now, actual: { CGEvent(source: nil)?.location }) else { return }
        if displays.isEmpty { refreshDisplays() }
        let requested = CGPoint(x: location.x + delta.x, y: location.y + delta.y)
        let point = PointerGeometry.clamp(requested, to: displays)
        if point != requested { pointer.reset() }
        let type: CGEventType = pressed.contains(.left) ? .leftMouseDragged : pressed.contains(.right) ? .rightMouseDragged : .mouseMoved
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: pressed.contains(.right) ? .right : .left)
        event?.setIntegerValueField(.mouseEventDeltaX, value: Int64(point.x - location.x))
        event?.setIntegerValueField(.mouseEventDeltaY, value: Int64(point.y - location.y))
        if let event {
            event.post(tap: .cghidEventTap)
            position.posted(point, at: now)
            postedMouseMoves += 1
        }
    }

    func button(_ button: MouseButton, down: Bool) {
        guard down != pressed.contains(button) else { return }
        if down { pressed.insert(button) } else { pressed.remove(button) }
        guard let location = CGEvent(source: nil)?.location else { return }
        if down {
            var sequence = clicks[button] ?? ClickSequence()
            _ = sequence.register(at: location, time: ProcessInfo.processInfo.systemUptime, interval: NSEvent.doubleClickInterval)
            clicks[button] = sequence
        }
        let type: CGEventType = button == .left ? (down ? .leftMouseDown : .leftMouseUp) : (down ? .rightMouseDown : .rightMouseUp)
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: button == .left ? .left : .right)
        event?.setIntegerValueField(.mouseEventClickState, value: Int64(clicks[button]?.count ?? 1))
        event?.post(tap: .cghidEventTap)
    }

    func releaseAll() {
        for button in Array(pressed) { self.button(button, down: false) }
        clicks = [:]
        pointer.reset()
        position.reset()
    }

    func scroll(dx: Double, dy: Double) {
        CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: Int32(dy.rounded()), wheel2: Int32(dx.rounded()), wheel3: 0)?
            .post(tap: .cghidEventTap)
    }

    func key(_ key: RemoteKey) {
        switch key {
        case .playPause: media(Int(NX_KEYTYPE_PLAY))
        case .previousTrack: media(Int(NX_KEYTYPE_PREVIOUS))
        case .nextTrack: media(Int(NX_KEYTYPE_NEXT))
        case .volumeUp: media(Int(NX_KEYTYPE_SOUND_UP))
        case .volumeDown: media(Int(NX_KEYTYPE_SOUND_DOWN))
        case .mute: media(Int(NX_KEYTYPE_MUTE))
        case .left: stroke(123)
        case .right: stroke(124)
        case .up: stroke(126)
        case .down: stroke(125)
        case .space: stroke(49)
        case .enter: stroke(36)
        case .escape: stroke(53)
        case .backspace: stroke(51)
        case .appSwitcher: stroke(48, flags: .maskCommand)
        case .spotlight: stroke(49, flags: .maskCommand)
        case .blackout: stroke(11)
        case .startKeynote: stroke(35, flags: [.maskCommand, .maskAlternate])
        }
    }

    func text(_ value: String) {
        // Separate characters preserve extended graphemes, including emoji.
        for character in value {
            let units = Array(String(character).utf16)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                units.withUnsafeBufferPointer { buffer in
                    event?.keyboardSetUnicodeString(stringLength: buffer.count, unicodeString: buffer.baseAddress)
                }
                event?.post(tap: .cghidEventTap)
            }
        }
    }

    private func stroke(_ code: CGKeyCode, flags: CGEventFlags = []) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down)
            event?.flags = flags
            event?.post(tap: .cghidEventTap)
        }
    }

    private func media(_ code: Int) {
        for down in [true, false] {
            let state = down ? 0xA : 0xB
            NSEvent.otherEvent(with: .systemDefined, location: .zero,
                              modifierFlags: NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00),
                              timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                              data1: (code << 16) | (state << 8), data2: -1)?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    deinit { if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) } }
}
