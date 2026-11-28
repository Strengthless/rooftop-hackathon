import SwiftUI

struct AirMouseView: View {
    @ObservedObject var model: ControllerModel
    @ObservedObject var tracker: MotionMouseTracker
    @Binding var speed: Double
    @State private var held = false
    @State private var continuous = false
    @State private var toolsOpen = false
    @State private var scrollTranslation: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Point. Click. Anywhere.").font(.system(size: 29, weight: .semibold, design: .rounded)).tracking(-1)
                Text("Aim your iPhone like a remote.").font(.system(size: 14)).foregroundStyle(PivotStyle.muted)
            }
            VStack(spacing: 16) {
                ZStack {
                    RoundedRectangle(cornerRadius: 24).fill(aiming ? PivotStyle.lime : PivotStyle.panel)
                    VStack(spacing: 14) {
                        Image(systemName: "scope").font(.system(size: 40, weight: .ultraLight))
                        Text(continuous ? (held ? "Release to resume" : "Hold to reposition") : (held ? "Release to reposition" : "Hold to point")).font(.system(size: 16, weight: .semibold))
                        Text("TOP EDGE TOWARD YOUR MAC").font(.system(size: 8, weight: .medium, design: .monospaced)).tracking(1.5)
                            .opacity(0.65)
                    }.foregroundStyle(aiming ? PivotStyle.background : .white).allowsHitTesting(false)
                    PressCapture(enabled: model.ready, label: continuous ? "Hold to reposition; release to resume pointing" : "Hold to point; release to reposition your hand") { down in
                        held = down
                        if continuous { tracker.setPointing(!down) }
                        else if down { beginPointing() }
                        else { tracker.setPointing(false) }
                    }
                }.frame(height: 132).opacity(model.ready ? 1 : 0.4)
                Toggle("Keep pointing", isOn: $continuous)
                    .font(.system(size: 12, weight: .medium)).tint(PivotStyle.lime)
                    .disabled(!model.ready)
                    .onChange(of: continuous) { _, on in
                        if on { beginPointing() }
                        else { tracker.setPointing(held) }
                    }
            }
            HStack(spacing: 1) {
                MousePressSurface(title: "Left click", subtitle: "Hold to drag", icon: "cursorarrow", enabled: model.ready, height: 118) { down in
                    if down { tracker.suppressClickJolt() }
                    model.send(.button(.left, down: down))
                }
                VStack(spacing: 12) {
                    Image(systemName: "chevron.up")
                    Capsule().fill(PivotStyle.muted.opacity(0.5)).frame(width: 4, height: 24)
                    Image(systemName: "chevron.down")
                }.font(.system(size: 10)).foregroundStyle(PivotStyle.muted).frame(width: 44, height: 118).contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1).onChanged { value in
                        let dy = value.translation.height - scrollTranslation
                        scrollTranslation = value.translation.height
                        model.send(.scroll(dx: 0, dy: max(-180, min(180, Double(dy) * 2))))
                    }.onEnded { _ in scrollTranslation = 0 })
                    .accessibilityLabel("Scroll on your Mac").accessibilityAdjustableAction { direction in
                        model.send(.scroll(dx: 0, dy: direction == .increment ? 60 : -60))
                    }
                MousePressSurface(title: "Right click", subtitle: "More options", icon: "ellipsis", enabled: model.ready, height: 118) { down in
                    if down { tracker.suppressClickJolt() }
                    model.send(.button(.right, down: down))
                }
            }.padding(6).background(PivotStyle.panel, in: RoundedRectangle(cornerRadius: 24))
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "gyroscope").font(.system(size: 15)).foregroundStyle(PivotStyle.lime).padding(.top, 2)
                VStack(alignment: .leading, spacing: 5) {
                    Text(statusTitle).font(.system(size: 12, weight: .medium))
                    Text(guidance).font(.system(size: 11)).foregroundStyle(PivotStyle.muted).lineSpacing(3)
                }
            }.frame(minHeight: 58, alignment: .top)
            HStack(spacing: 10) {
                Button { tracker.recalibrate(); model.send(.releaseAll) } label: { Label("Recalibrate", systemImage: "scope") }
                    .buttonStyle(PivotButtonStyle()).disabled(!tracker.isRunning)
                Button { tracker.stop(); model.send(.releaseAll); toolsOpen = true } label: { Label("More controls", systemImage: "square.grid.2x2") }
                    .buttonStyle(PivotButtonStyle())
            }
            HStack(spacing: 14) {
                Image(systemName: "tortoise")
                Slider(value: $speed, in: 8...52).tint(PivotStyle.lime).accessibilityLabel("Air pointer speed")
                Image(systemName: "hare")
            }.font(.system(size: 14)).foregroundStyle(PivotStyle.muted).padding(.horizontal, 16).padding(.vertical, 8).background(PivotStyle.panel, in: RoundedRectangle(cornerRadius: 18))
        }
        .onChange(of: tracker.isRunning) { _, running in if !running { continuous = false; held = false } }
        .onDisappear { continuous = false; held = false; tracker.stop(); model.send(.releaseAll) }
        .sheet(isPresented: $toolsOpen) {
            NavigationStack {
                ScrollView { RemoteToolsView(model: model).padding(24) }
                    .background(PivotStyle.background).foregroundStyle(.white)
                    .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { toolsOpen = false }.tint(PivotStyle.lime) } }
            }.preferredColorScheme(.dark)
        }
    }

    private var aiming: Bool { tracker.isRunning && tracker.isPointing }
    private func beginPointing() {
        guard model.ready else { return }
        tracker.start(.air)
        tracker.setPointing(true)
    }

    private var statusTitle: String {
        switch tracker.status {
        case .idle: return "No desk needed"
        case .calibrating: return "Hold still for a moment…"
        case .ready: return aiming ? "Aim to move the pointer" : "Ready. Hold to point."
        case .moving: return "Following your aim"
        case .repositioning: return "Lower the top edge a little"
        case .unavailable: return "Motion sensors are unavailable"
        case .denied: return "Motion access is off"
        case .failed: return "Motion sensors couldn’t start"
        }
    }
    private var guidance: String {
        switch tracker.status {
        case .idle, .ready, .moving:
            return "Point the top edge toward your Mac. Turn left/right or aim up/down. Release the pad to reposition."
        case .calibrating: return "Keep your hand still for one second to measure the gyroscope’s resting bias."
        case .repositioning: return "Hold it like a TV remote, with the top pointing forward rather than straight up."
        case .unavailable: return "Air pointing needs a physical iPhone with a gyroscope."
        case .denied: return "Check Motion & Fitness access in iPhone Settings."
        case .failed: return "Check motion access, then hold the pad to try again."
        }
    }
}
