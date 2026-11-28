import SwiftUI

/// The entire surface faces the user when the phone's charging port points away.
/// Motion axes are transformed separately in ControlView, before sending input.
struct FullScreenMouseView: View {
    @ObservedObject var model: ControllerModel
    @ObservedObject var tracker: MotionMouseTracker
    let exit: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var scrollTranslation: CGFloat = 0
    @State private var exitTaps = 0
    @State private var firstExitTap = 0.0
    @State private var lastExitTap = 0.0

    private var controlsActive: Bool { scenePhase == .active && model.canSendInput }

    var body: some View {
        GeometryReader { geometry in
            let inset = max(60, max(geometry.safeAreaInsets.top, geometry.safeAreaInsets.bottom) + 12)
            let half = geometry.size.height / 2
            let height = max(96, half - inset - 44 - 12 - 12)
            VStack(spacing: 0) {
                VStack(spacing: 12) {
                    Button(action: tapExit) {
                        Label(exitTaps == 0 ? "Tap 5× to exit full screen" : "Exit full screen · \(exitTaps)/5",
                              systemImage: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(PivotStyle.raised, in: RoundedRectangle(cornerRadius: 16))
                    }.buttonStyle(.plain)
                        .accessibilityLabel("Exit full screen")
                        .accessibilityValue("\(exitTaps) of 5 taps")
                        .accessibilityHint("Tap five times quickly to exit. A pause resets the count.")
                        .task(id: lastExitTap) {
                            guard exitTaps > 0 else { return }
                            do { try await Task.sleep(for: .milliseconds(650)) }
                            catch { return }
                            exitTaps = 0
                        }
                    HStack(spacing: 6) {
                        MousePressSurface(title: "Left click", subtitle: "Hold to drag", icon: "cursorarrow",
                                          enabled: controlsActive, height: height) { model.send(.button(.left, down: $0)) }
                        scrollSurface.frame(width: 68, height: height)
                        MousePressSurface(title: "Right click", subtitle: "More options", icon: "ellipsis",
                                          enabled: controlsActive, height: height) { model.send(.button(.right, down: $0)) }
                    }
                }
                .padding(.horizontal, 12).padding(.top, inset).padding(.bottom, 12)
                .frame(height: half)
                PalmRestSurface().frame(height: geometry.size.height - half)
                    .accessibilityHidden(true)
                    .overlay(alignment: .top) { pauseButton.padding(.top, 8) }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .rotationEffect(.degrees(180))
        }
        .background(PivotStyle.background).foregroundStyle(.white)
        .ignoresSafeArea().statusBarHidden(true)
        .persistentSystemOverlays(.hidden).defersSystemGestures(on: .all)
        .interactiveDismissDisabled()
        .onChange(of: controlsActive, initial: true) { _, active in
            scrollTranslation = 0
            if active { tracker.start(.desk) }
            else { tracker.stop() }
        }
        .onDisappear { tracker.stop(); model.send(.releaseAll) }
    }

    private var pauseButton: some View {
        Button {
            model.setControlsPaused(!model.controlsPaused)
        } label: {
            Label(model.controlsPaused ? "Resume" : "Pause", systemImage: model.controlsPaused ? "play.fill" : "pause.fill")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 112, height: 44)
                .foregroundStyle(model.controlsPaused ? PivotStyle.background : .white)
                .background(model.controlsPaused ? PivotStyle.lime : PivotStyle.raised, in: Capsule())
        }.buttonStyle(.plain)
            .accessibilityLabel(model.controlsPaused ? "Resume controls" : "Pause controls")
            .accessibilityHint(model.controlsPaused ? "Set the phone flat before resuming" : "Pause before lifting the phone")
    }

    private func tapExit() {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastExitTap > 0.6 || now - firstExitTap > 2 {
            exitTaps = 0; firstExitTap = now
        }
        lastExitTap = now
        exitTaps += 1
        if exitTaps == 5 { exitTaps = 0; exit() }
    }

    private var scrollSurface: some View {
        VStack(spacing: 20) {
            Image(systemName: "chevron.up").font(.system(size: 14))
            Capsule().fill(PivotStyle.muted.opacity(0.4)).frame(width: 5, height: 64)
            Image(systemName: "chevron.down").font(.system(size: 14))
            Text(caption).font(.system(size: 9, weight: .medium, design: .monospaced))
                .multilineTextAlignment(.center).lineSpacing(4)
        }
        .foregroundStyle(PivotStyle.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PivotStyle.panel, in: RoundedRectangle(cornerRadius: 20))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 1).onChanged { value in
            guard controlsActive else { return }
            let dy = value.translation.height - scrollTranslation
            scrollTranslation = value.translation.height
            model.send(.scroll(dx: 0, dy: max(-180, min(180, Double(dy) * 2))))
        }.onEnded { _ in scrollTranslation = 0 }, including: controlsActive ? .gesture : .none)
        .disabled(!controlsActive)
        .accessibilityLabel("Scroll on your Mac")
        .accessibilityAdjustableAction { direction in
            model.send(.scroll(dx: 0, dy: direction == .increment ? 60 : -60))
        }
    }

    private var caption: String {
        if model.controlsPaused { return "PAUSED" }
        if !model.ready { return "CHECK\nCONNECTION" }
        if tracker.status == .calibrating { return "KEEP FLAT\nAND STILL" }
        if tracker.status == .repositioning { return "SET\nFLAT" }
        return "SCROLL"
    }
}

/// Absorb palm contacts without forwarding them to controls or gesture handlers.
/// Other fingers can still use the separate click and scroll surfaces.
private struct PalmRestSurface: UIViewRepresentable {
    func makeUIView(context: Context) -> PalmRestView { PalmRestView() }
    func updateUIView(_ view: PalmRestView, context: Context) {}
}

private final class PalmRestView: UIView {
    override init(frame: CGRect) { super.init(frame: frame); isMultipleTouchEnabled = true }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {}
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {}
}
