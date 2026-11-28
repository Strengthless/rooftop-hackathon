import SwiftUI

struct RemoteToolsView: View {
    @ObservedObject var model: ControllerModel
    @State private var slides = false
    @State private var keyboardOpen = false
    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Sit back. Take over.").font(.system(size: 31, weight: .semibold, design: .rounded)).tracking(-1.2)
                Text("A little distance. All the control.").font(.system(size: 14)).foregroundStyle(PivotStyle.muted)
            }
            HStack(spacing: 8) {
                category("Media", icon: "play.rectangle", selected: !slides) { slides = false }
                category("Slides", icon: "rectangle.on.rectangle", selected: slides) { slides = true }
                Spacer()
                Text(slides ? "PRESENT" : "UNWIND").font(.system(size: 8, design: .monospaced)).tracking(1.5).foregroundStyle(PivotStyle.muted)
            }
            remotePad.frame(maxWidth: .infinity).padding(.vertical, 2)
            HStack(spacing: 10) {
                if slides {
                    shortcut("Keynote", icon: "play.rectangle", key: .startKeynote)
                    shortcut("Blackout", icon: "rectangle.fill", key: .blackout)
                    shortcut("End", icon: "escape", key: .escape)
                } else {
                    shortcut("Mute", icon: "speaker.slash", key: .mute)
                    shortcut("Search", icon: "magnifyingglass", key: .spotlight)
                    shortcut("Switch app", icon: "rectangle.on.rectangle", key: .appSwitcher)
                }
            }
            Button { keyboardOpen = true } label: {
                HStack {
                    Image(systemName: "keyboard").font(.system(size: 19, weight: .light))
                    Text("Type on your Mac").font(.system(size: 13, weight: .medium))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 12)).foregroundStyle(PivotStyle.lime)
                }.padding(18).background(PivotStyle.panel, in: RoundedRectangle(cornerRadius: 18))
            }.buttonStyle(.plain).disabled(!model.ready).opacity(model.ready ? 1 : 0.4)
            Text(slides ? "Arrow keys control the focused presentation. Keynote starts with ⌥⌘P; Blackout sends B." : "Media keys control the active player. Volume changes your Mac’s output.")
                .font(.system(size: 10)).foregroundStyle(PivotStyle.muted).lineSpacing(3)
        }
        .sheet(isPresented: $keyboardOpen) { KeyboardSheet(model: model) }
    }

    private var remotePad: some View {
        ZStack {
            Circle().fill(PivotStyle.panel)
            Circle().stroke(PivotStyle.raised, lineWidth: 1).padding(10)
            Path { path in
                path.move(to: CGPoint(x: 45, y: 45)); path.addLine(to: CGPoint(x: 255, y: 255))
                path.move(to: CGPoint(x: 255, y: 45)); path.addLine(to: CGPoint(x: 45, y: 255))
            }.stroke(PivotStyle.raised, lineWidth: 1)
            padButton(slides ? "chevron.up" : "speaker.plus", label: slides ? "Up" : "Volume up", key: slides ? .up : .volumeUp).offset(y: -100)
            padButton(slides ? "chevron.down" : "speaker.minus", label: slides ? "Down" : "Volume down", key: slides ? .down : .volumeDown).offset(y: 100)
            padButton(slides ? "chevron.left" : "backward.end.fill", label: slides ? "Previous slide" : "Previous track", key: slides ? .left : .previousTrack).offset(x: -100)
            padButton(slides ? "chevron.right" : "forward.end.fill", label: slides ? "Next slide" : "Next track", key: slides ? .right : .nextTrack).offset(x: 100)
            Button { send(slides ? .space : .playPause) } label: {
                VStack(spacing: 7) {
                    Image(systemName: slides ? "arrow.right" : "playpause.fill").font(.system(size: 27, weight: .semibold))
                    if slides { Text("NEXT").font(.system(size: 8, weight: .semibold, design: .monospaced)).tracking(1) }
                }.frame(width: 106, height: 106).foregroundStyle(PivotStyle.background).background(PivotStyle.lime, in: Circle())
            }.buttonStyle(.plain).accessibilityLabel(slides ? "Advance slide" : "Play or pause")
        }.frame(width: 300, height: 300).disabled(!model.ready).opacity(model.ready ? 1 : 0.4)
    }

    private func category(_ label: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon).font(.system(size: 12, weight: .medium)).padding(.horizontal, 14).padding(.vertical, 11)
                .foregroundStyle(selected ? .white : PivotStyle.muted)
                .background(selected ? PivotStyle.raised : .clear, in: Capsule())
                .overlay(Capsule().stroke(selected ? PivotStyle.muted.opacity(0.25) : PivotStyle.raised, lineWidth: 1))
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func padButton(_ icon: String, label: String, key: RemoteKey) -> some View {
        Button { send(key) } label: { Image(systemName: icon).font(.system(size: 21, weight: .medium)).frame(width: 72, height: 72).contentShape(Circle()) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }

    private func shortcut(_ title: String, icon: String, key: RemoteKey) -> some View {
        Button { send(key) } label: {
            VStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 17, weight: .light)).foregroundStyle(PivotStyle.lime)
                Text(title).font(.system(size: 10))
            }.frame(maxWidth: .infinity).padding(.vertical, 17).background(PivotStyle.panel, in: RoundedRectangle(cornerRadius: 20))
        }.buttonStyle(.plain).disabled(!model.ready).opacity(model.ready ? 1 : 0.4)
    }

    private func send(_ key: RemoteKey) { model.send(.key(key)); UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
}

private struct KeyboardSheet: View {
    @ObservedObject var model: ControllerModel
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @FocusState private var focused: Bool
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                Text("Type from here.").font(.system(size: 30, weight: .semibold, design: .rounded)).tracking(-1)
                Text("Text goes into the focused field on your Mac. Select the field on your Mac first.").font(.system(size: 13)).foregroundStyle(PivotStyle.muted).lineSpacing(3)
                TextEditor(text: $text).focused($focused).scrollContentBackground(.hidden).padding(12).frame(height: 140).background(PivotStyle.panel, in: RoundedRectangle(cornerRadius: 18))
                    .accessibilityLabel("Text to send to your Mac")
                if text.utf16.count > 512 { Text("This message is too long. Send a shorter message.").font(.footnote).foregroundStyle(.orange) }
                HStack {
                    key("esc", key: .escape)
                    key("delete", key: .backspace)
                    key("return", key: .enter)
                }
                Button { model.send(.text(text)); text = "" } label: { Label("Send text", systemImage: "arrow.up.right") }
                    .buttonStyle(PivotButtonStyle(prominent: true)).disabled(!ControlMessage.text(text).isValid || !model.ready)
                Spacer()
            }.padding(24).background(PivotStyle.background).foregroundStyle(.white)
                .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.tint(PivotStyle.lime) } }
                .onAppear { focused = true }
        }.preferredColorScheme(.dark)
    }
    private func key(_ label: String, key: RemoteKey) -> some View {
        Button(label) { model.send(.key(key)) }.buttonStyle(PivotButtonStyle()).disabled(!model.ready)
    }
}
