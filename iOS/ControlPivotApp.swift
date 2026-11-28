import SwiftUI

@main
struct ControlPivotApp: App {
    var body: some Scene {
        WindowGroup {
            ControlView().preferredColorScheme(.dark)
        }
    }
}

struct ControlView: View {
    enum Mode: String, CaseIterable { case mouse = "Desk mouse", remote = "Air remote" }
    @StateObject private var model = ControllerModel()
    @StateObject private var tracker = DeskMouseTracker()
    @StateObject private var motionTracker = MotionMouseTracker()
    @Environment(\.scenePhase) private var scenePhase
    @State private var mode: Mode = .mouse
    @State private var pairingOpen = false
    @State private var settingsOpen = false
    @State private var fullScreen = false
    @AppStorage("pointerSpeed") private var speed = 24.0
    @AppStorage("airPointerSpeed") private var airSpeed = 24.0
    @AppStorage("deskTrackingSource") private var deskSource = "motion"
    @AppStorage("invertX") private var invertX = false
    @AppStorage("invertY") private var invertY = false
    @AppStorage("deskReverseX") private var deskReverseX = false
    @AppStorage("deskReverseY") private var deskReverseY = false
    @AppStorage("deskAxesConfigured") private var deskAxesConfigured = false

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 22) {
                header
                connectionBar
                transportPicker
                modePicker
                if mode == .mouse {
                    MouseModeView(model: model, tracker: tracker, motionTracker: motionTracker, speed: $speed, source: $deskSource) {
                        releaseMouse(); fullScreen = true
                    }
                } else {
                    AirMouseView(model: model, tracker: motionTracker, speed: $airSpeed)
                }
                HStack {
                    Text(mode == .mouse ? "01 / DESK MOUSE" : "02 / AIR REMOTE")
                    Spacer()
                    Image(systemName: model.state == .connected ? "lock.fill" : "link")
                    Text(model.state == .connected ? "LOCAL & ENCRYPTED" : "MADE FOR YOUR MAC")
                }.font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(1.2).foregroundStyle(PivotStyle.muted.opacity(0.7)).padding(.top, 3)
            }.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 24)
        }
        .background(PivotStyle.background).foregroundStyle(.white)
        .sheet(isPresented: $pairingOpen) { PairingView(model: model) }
        .sheet(isPresented: $settingsOpen) {
            MouseSettingsView(speed: $speed, airSpeed: $airSpeed, invertX: $invertX, invertY: $invertY,
                              deskReverseX: $deskReverseX, deskReverseY: $deskReverseY)
        }
        .fullScreenCover(isPresented: $fullScreen, onDismiss: finishFullScreen) {
            FullScreenMouseView(model: model, tracker: motionTracker) { releaseMouse(); fullScreen = false }
                .preferredColorScheme(.dark)
        }
        .onAppear {
            if !deskAxesConfigured {
                // Flip both axes relative to the previous desk configuration.
                deskReverseX = !invertX; deskReverseY = !invertY
                deskAxesConfigured = true
            }
            let controller = model
            let speedValue = $speed, xDirection = $invertX, yDirection = $invertY
            let deskXDirection = $deskReverseX, deskYDirection = $deskReverseY
            let currentMode = $mode, pairingShown = $pairingOpen, settingsShown = $settingsOpen
            let cableAway = $fullScreen
            tracker.onDelta = { [weak controller] x, y in
                guard let controller, controller.canSendInput, !pairingShown.wrappedValue, !settingsShown.wrappedValue,
                      !cableAway.wrappedValue, currentMode.wrappedValue == .mouse else { return }
                let delta = PointerMapping.scaled(SIMD2(x, y), speed: speedValue.wrappedValue,
                    reverseX: deskXDirection.wrappedValue, reverseY: deskYDirection.wrappedValue)
                if delta != .zero { controller.send(.move(dx: delta.x, dy: delta.y)) }
            }
            let airSpeedValue = $airSpeed, trackingSource = $deskSource
            motionTracker.onDelta = { [weak controller] x, y in
                guard let controller, controller.canSendInput, !pairingShown.wrappedValue, !settingsShown.wrappedValue else { return }
                guard currentMode.wrappedValue == .remote || cableAway.wrappedValue || trackingSource.wrappedValue == "motion" else { return }
                let inAir = currentMode.wrappedValue == .remote
                let delta = PointerMapping.scaled(SIMD2(x, y), speed: inAir ? airSpeedValue.wrappedValue : speedValue.wrappedValue,
                    reverseX: inAir ? xDirection.wrappedValue : deskXDirection.wrappedValue,
                    reverseY: inAir ? yDirection.wrappedValue : deskYDirection.wrappedValue,
                    rotated180: !inAir && cableAway.wrappedValue)
                if delta != .zero { controller.send(.move(dx: delta.x, dy: delta.y)) }
            }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("--usb-demo") { model.selectTransport(.usb) }
            motionTracker.diagnosticContext = { [weak controller] in
                ["connected": controller?.state == .connected,
                 "ready": controller?.ready ?? false,
                 "roundTripMS": controller?.latency ?? -1,
                 "networkRoute": controller?.route ?? "Disconnected",
                 "fullScreenCableAway": cableAway.wrappedValue,
                 "fullScreenLayout": "top-half-controls-palm-rest",
                 "pointerMessagesSent": controller?.pointerMessagesSent ?? 0]
            }
            MotionAcceptanceCheck.startIfRequested(tracker: motionTracker, connected: model.state == .connected)
            #endif
            model.resume()
        }
        .onChange(of: mode) { _, _ in releaseMouse() }
        .onChange(of: deskSource) { _, _ in releaseMouse() }
        .onChange(of: model.transport) { _, _ in releaseMouse() }
        .onChange(of: pairingOpen) { _, open in if open { releaseMouse() } }
        .onChange(of: settingsOpen) { _, open in if open { releaseMouse() } }
        .onChange(of: model.ready) { _, ready in if !ready { releaseMouse() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { releaseMouse(); model.suspend() }
            else if phase == .active { model.resume() }
            else if phase == .inactive {
                model.send(.releaseAll)
                if tracker.isRunning { tracker.stop() }
                motionTracker.stop()
            }
        }
        .onOpenURL { url in releaseMouse(); model.connect(link: url.absoluteString) }
    }

    private var header: some View {
        HStack(spacing: 10) {
            PivotMark(size: 32)
            Text("control pivot").font(.system(size: 21, weight: .semibold, design: .rounded)).tracking(-0.7)
            Spacer()
            Button { settingsOpen = true } label: {
                Image(systemName: "slider.horizontal.3").font(.system(size: 17)).frame(width: 44, height: 44).background(PivotStyle.panel, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel("Mouse settings and help")
        }
    }

    private var connectionBar: some View {
        Button { pairingOpen = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "laptopcomputer").font(.system(size: 20, weight: .light)).foregroundStyle(model.state == .connected ? PivotStyle.lime : PivotStyle.muted)
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.state == .disconnected ? "Connect your Mac" : model.macName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(connectionDetail).font(.system(size: 10)).foregroundStyle(PivotStyle.muted).lineLimit(2)
                }
                Spacer(minLength: 0)
                if model.state == .connecting { ProgressView().scaleEffect(0.7) }
                else if model.state == .connected { StatusDot(active: model.ready) }
                else { Image(systemName: "arrow.up.right").font(.system(size: 12)).foregroundStyle(PivotStyle.lime) }
            }.padding(.horizontal, 16).padding(.vertical, 14).background(PivotStyle.panel, in: RoundedRectangle(cornerRadius: 18))
        }.buttonStyle(.plain)
        .contextMenu { if model.state == .connected { Button("Disconnect", role: .destructive) { releaseMouse(); model.disconnect() } } }
    }

    private var connectionDetail: String {
        switch model.state {
        case .disconnected: return model.error ?? "Scan once. Take control."
        case .connecting:
            if model.transport == .usb { return "Waiting for USB · choose Use USB cable on the Mac" }
            return model.route == "Finding Mac over Wi-Fi" ? "Finding your Mac over Wi-Fi…" : "Connecting over Wi-Fi…"
        case .connected:
            if !model.accessibility { return "Allow Accessibility access in the Mac companion" }
            if model.hostPaused { return "Controls are paused on your Mac" }
            return model.latency.map { "\(model.route) · \($0) ms round trip" } ?? "\(model.route) · encrypted"
        }
    }

    private var transportPicker: some View {
        Picker("Connection", selection: Binding(get: { model.transport }, set: { model.selectTransport($0) })) {
            ForEach(ControllerModel.Transport.allCases, id: \.self) { transport in
                Text(transport.rawValue).tag(transport)
            }
        }.pickerStyle(.segmented)
    }

    private var modePicker: some View {
        HStack(spacing: 4) {
            ForEach(Mode.allCases, id: \.self) { option in
                Button { withAnimation(.easeInOut(duration: 0.2)) { mode = option } } label: {
                    Label(option.rawValue, systemImage: option == .mouse ? "computermouse" : "appletvremote.gen1")
                        .font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity).padding(.vertical, 14)
                        .foregroundStyle(mode == option ? PivotStyle.background : PivotStyle.muted)
                        .background(mode == option ? PivotStyle.lime : .clear, in: RoundedRectangle(cornerRadius: 15))
                }.buttonStyle(.plain).accessibilityAddTraits(mode == option ? .isSelected : [])
            }
        }.padding(5).background(PivotStyle.panel, in: RoundedRectangle(cornerRadius: 20))
    }

    private func releaseMouse() { tracker.stop(); motionTracker.stop(); model.send(.releaseAll) }

    private func finishFullScreen() {
        releaseMouse()
        model.setControlsPaused(false)
    }
}

private struct MouseModeView: View {
    @ObservedObject var model: ControllerModel
    @ObservedObject var tracker: DeskMouseTracker
    @ObservedObject var motionTracker: MotionMouseTracker
    @Binding var speed: Double
    @Binding var source: String
    let onFullScreen: () -> Void
    @State private var scrollTranslation: CGFloat = 0
    @State private var lifting = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Make your move.").font(.system(size: 33, weight: .semibold, design: .rounded)).tracking(-1.2)
                Text("Slide your iPhone. Move your Mac.").font(.system(size: 14)).foregroundStyle(PivotStyle.muted)
            }
            Picker("Desk tracking", selection: $source) {
                Text("Motion sensors").tag("motion")
                Text("Camera").tag("camera")
            }.pickerStyle(.segmented)
            Button(action: onFullScreen) {
                Label("Full screen · cable away", systemImage: "arrow.up.left.and.arrow.down.right")
            }.buttonStyle(PivotButtonStyle()).disabled(!model.ready)
            VStack(spacing: 0) {
                HStack {
                    Text("DESK MOUSE").font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(2)
                    Spacer()
                    Text("EXPERIMENTAL").font(.system(size: 8, weight: .medium, design: .monospaced)).tracking(1).padding(.horizontal, 8).padding(.vertical, 5).background(PivotStyle.raised, in: Capsule())
                }.foregroundStyle(PivotStyle.muted).padding(18)
                HStack(spacing: 1) {
                    MousePressSurface(title: "Left click", subtitle: "Hold to drag", icon: "cursorarrow", enabled: model.ready) { model.send(.button(.left, down: $0)) }
                    VStack(spacing: 14) {
                        Image(systemName: "chevron.up").font(.system(size: 10))
                        RoundedRectangle(cornerRadius: 5).fill(PivotStyle.muted.opacity(0.4)).frame(width: 5, height: 32)
                        Image(systemName: "chevron.down").font(.system(size: 10))
                        Text("SCROLL").font(.system(size: 7, design: .monospaced)).tracking(1)
                    }
                    .foregroundStyle(PivotStyle.muted).frame(width: 54, height: 160).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                        let dy = value.translation.height - scrollTranslation
                        scrollTranslation = value.translation.height
                        if model.ready { model.send(.scroll(dx: 0, dy: max(-180, min(180, Double(dy) * 2)))) }
                    }.onEnded { _ in scrollTranslation = 0 })
                    .accessibilityLabel("Scroll on your Mac").accessibilityAdjustableAction { direction in
                        model.send(.scroll(dx: 0, dy: direction == .increment ? 60 : -60))
                    }
                    MousePressSurface(title: "Right click", subtitle: "More options", icon: "ellipsis", enabled: model.ready) { model.send(.button(.right, down: $0)) }
                }.padding(.horizontal, 6).padding(.bottom, 6)
            }.background(PivotStyle.panel, in: RoundedRectangle(cornerRadius: 26))

            HStack(spacing: 10) {
                Button {
                    if running { tracker.stop(); motionTracker.stop(); model.send(.releaseAll) }
                    else if source == "motion" { motionTracker.start(.desk) }
                    else { tracker.start() }
                } label: { Label(running ? "Pause mouse" : "Start mouse", systemImage: running ? "pause.fill" : "cursorarrow.motionlines") }
                    .buttonStyle(PivotButtonStyle(prominent: true)).disabled(!model.ready).opacity(model.ready ? 1 : 0.4)
                Text("Lift & move").font(.system(size: 12, weight: .semibold)).foregroundStyle(lifting ? PivotStyle.background : .white)
                    .frame(width: 108, height: 52).background(lifting ? PivotStyle.lime : PivotStyle.raised, in: RoundedRectangle(cornerRadius: 18))
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { _ in
                        guard !lifting else { return }; lifting = true; setClutch(true); model.send(.releaseAll)
                    }.onEnded { _ in lifting = false; setClutch(false) })
                    .accessibilityLabel("Reposition phone without moving the pointer")
                    .accessibilityHint("Hold while lifting and moving the phone, then release")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { tracker.reset(); motionTracker.recalibrate(); model.send(.releaseAll) }
            }
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: following ? "waveform.path" : "info.circle").font(.system(size: 14)).foregroundStyle(following ? PivotStyle.lime : PivotStyle.muted).padding(.top, 1)
                VStack(alignment: .leading, spacing: 5) {
                    Text(statusTitle).font(.system(size: 12, weight: .medium)).foregroundStyle(following ? PivotStyle.lime : .white)
                    Text(guidance).font(.system(size: 11)).foregroundStyle(PivotStyle.muted).lineSpacing(3)
                    Button { model.testCursor() } label: {
                        Label("Test cursor", systemImage: "cursorarrow.motionlines")
                    }.font(.system(size: 11, weight: .medium)).tint(PivotStyle.lime).disabled(!model.ready)
                    if source == "motion", motionTracker.isRunning, motionTracker.status != .calibrating {
                        Button { motionTracker.recalibrate(); model.send(.releaseAll) } label: {
                            Label("Recalibrate", systemImage: "arrow.counterclockwise")
                        }.font(.system(size: 11, weight: .medium)).tint(PivotStyle.lime)
                    }
                    if (source == "camera" && tracker.status == .denied) || (source == "motion" && motionTracker.status == .denied) {
                        Button("Open iPhone Settings") { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }.font(.system(size: 12)).tint(PivotStyle.lime)
                    }
                }
            }.frame(minHeight: 58, alignment: .topLeading)

            HStack(spacing: 14) {
                Image(systemName: "tortoise").font(.system(size: 14))
                Slider(value: $speed, in: 8...104).tint(PivotStyle.lime).accessibilityLabel("Pointer speed")
                Image(systemName: "hare").font(.system(size: 14))
            }.foregroundStyle(PivotStyle.muted).padding(.horizontal, 16).padding(.vertical, 8).background(PivotStyle.panel, in: RoundedRectangle(cornerRadius: 18))
        }
        .onDisappear { lifting = false; tracker.setClutch(false); motionTracker.setClutch(false); model.send(.releaseAll) }
    }

    private var running: Bool { source == "motion" ? motionTracker.isRunning : tracker.isRunning }
    private var following: Bool { source == "motion" ? motionTracker.status == .ready || motionTracker.status == .moving : tracker.status == .tracking }
    private var statusTitle: String {
        guard source == "motion" else { return tracker.status.title }
        switch motionTracker.status {
        case .idle: return "Ready when you are"
        case .calibrating: return "Keep still for calibration…"
        case .ready: return "Calibrated. Make a short slide."
        case .moving: return "Following your movement"
        case .repositioning: return "Set the phone flat"
        case .unavailable: return "Motion sensors are unavailable"
        case .denied: return "Motion access is off"
        case .failed: return "Motion sensors couldn’t start"
        }
    }

    private func setClutch(_ held: Bool) {
        if source == "motion" { motionTracker.setClutch(held) } else { tracker.setClutch(held) }
    }

    private var guidance: String {
        if source == "motion" {
            switch motionTracker.status {
            case .idle: return "Set the phone screen-up on your desk. Start, then keep it still for one second."
            case .calibrating: return "Leave the phone flat and still for one second to measure sensor noise."
            case .ready, .moving: return "Use short slides with a brief pause between strokes. Hold Lift & move to reposition."
            case .repositioning: return "Set the phone flat and let it settle. Your calibration is kept."
            case .unavailable: return "Use a physical iPhone with working motion sensors."
            case .denied: return "Check Motion & Fitness access in iPhone Settings."
            case .failed: return "Check motion access, then tap Start mouse to try again."
            }
        }
        switch tracker.status {
        case .idle: return "Place screen-up on your desk. The front camera needs a bright, detailed view above it."
        case .tracking: return "Keep the phone flat. Hold Lift & move to reposition without moving the pointer."
        case .lowDetail: return "Try a brighter spot with detail above the phone. Keep fingers away from the front camera."
        case .repositioning: return "Set the phone flat, keep it steady, and release Lift & move to continue."
        case .denied: return "Camera access is needed to follow the phone’s movement."
        case .unavailable: return "Desk movement uses the iPhone’s camera and motion sensors."
        case .interrupted, .failed: return "Close other camera apps, then tap Start mouse to try again."
        case .starting: return "Keep the phone flat and still for a moment. Images stay on this iPhone."
        }
    }
}

struct MousePressSurface: View {
    let title: String
    let subtitle: String
    let icon: String
    let enabled: Bool
    var height: CGFloat = 160
    let onPress: (Bool) -> Void
    @State private var pressed = false
    var body: some View {
        VStack(spacing: 20) {
            Image(systemName: icon).font(.system(size: 26, weight: .light)).foregroundStyle(pressed ? PivotStyle.background : PivotStyle.lime)
            VStack(spacing: 7) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(subtitle).font(.system(size: 9)).foregroundStyle(pressed ? PivotStyle.background.opacity(0.7) : PivotStyle.muted)
            }
        }.foregroundStyle(pressed ? PivotStyle.background : .white)
            .frame(maxWidth: .infinity).frame(height: height)
            .background(pressed ? PivotStyle.lime : PivotStyle.panel, in: RoundedRectangle(cornerRadius: 20))
            .overlay(PressCapture(enabled: enabled, label: title) { down in pressed = down; onPress(down) })
            .opacity(enabled ? 1 : 0.4)
    }
}

struct PressCapture: UIViewRepresentable {
    let enabled: Bool
    let label: String
    let action: (Bool) -> Void
    func makeUIView(context: Context) -> PressControl { let view = PressControl(); view.action = action; return view }
    func updateUIView(_ view: PressControl, context: Context) {
        view.action = action; view.accessibilityLabel = label
        if !enabled { view.release() }
        view.isUserInteractionEnabled = enabled
        view.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
    }
    static func dismantleUIView(_ view: PressControl, coordinator: ()) { view.release() }
}

final class PressControl: UIView {
    var action: ((Bool) -> Void)?
    private var held = false
    override init(frame: CGRect) { super.init(frame: frame); isAccessibilityElement = true; isMultipleTouchEnabled = false }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { guard !held else { return }; held = true; action?(true) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { release() }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { release() }
    override func didMoveToWindow() { super.didMoveToWindow(); if window == nil { release() } }
    override func accessibilityActivate() -> Bool { action?(true); action?(false); return true }
    func release() { guard held else { return }; held = false; action?(false) }
}

private struct MouseSettingsView: View {
    @Binding var speed: Double
    @Binding var airSpeed: Double
    @Binding var invertX: Bool
    @Binding var invertY: Bool
    @Binding var deskReverseX: Bool
    @Binding var deskReverseY: Bool
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            Form {
                Section("Desk mouse") {
                    Text("Motion sensors are the default. Calibrate once with the phone flat and still for one second, then use short slides with a brief pause between strokes. Lifting, pausing, and switching modes keep that base for this app session.")
                    Text("Desk motion is experimental. Acceleration cannot establish constant-speed movement on its own; long, slow slides and gentle direction changes may track poorly. Air remote uses rotation and is the better option for pointing without a desk.")
                    Text("The optional Camera setting compares the scene above the phone. It needs a bright, detailed, stationary scene and can drift or fail on a blank ceiling.")
                    Text("Keep the phone flat and avoid rotating it. Hold Lift & move whenever you reposition it. Tap Recalibrate in Desk mouse if you want to measure a new base.")
                }
                Section("Air remote") {
                    Text("Hold the iPhone like a TV remote with its top edge toward the Mac. Hold the pointing pad and turn left/right or aim the top edge up/down. Release to reposition your hand.")
                    Text("Keep pointing enables continuous aim. Pause or release before repositioning. Recalibrate while holding still if the pointer drifts.")
                    Slider(value: $airSpeed, in: 8...52) { Text("Air pointer speed") }.tint(PivotStyle.lime)
                    Toggle("Reverse horizontal movement", isOn: $invertX)
                    Toggle("Reverse vertical movement", isOn: $invertY)
                }
                Section("Desk pointer") {
                    Slider(value: $speed, in: 8...104) { Text("Pointer speed") }.tint(PivotStyle.lime)
                    Toggle("Reverse horizontal movement", isOn: $deskReverseX)
                    Toggle("Reverse vertical movement", isOn: $deskReverseY)
                }
                Section("Your connection") {
                    Text("Controls use an encrypted local connection. Camera frames are processed on the iPhone and are never recorded or sent to the Mac.")
                    Text("Wi-Fi mode uses your local network. USB cable mode uses a direct cable connection: select USB cable here and Use USB cable on the Mac. No Personal Hotspot is needed.")
                    Text("Full screen rotates the controls and reverses both desk axes for a charging cable pointing away from you. Exit restores your normal desk directions.")
                    Text("Locking or backgrounding the app releases held buttons. It reconnects when you return; start tracking again. Pair again after restarting either app.")
                }
                Section {
                    Text("Control Pivot · \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))\nRooftop hackathon").font(.footnote).foregroundStyle(PivotStyle.muted)
                }
            }.scrollContentBackground(.hidden).background(PivotStyle.background).navigationTitle("Make it yours")
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.tint(PivotStyle.lime) } }
        }.preferredColorScheme(.dark)
    }
}
