import SwiftUI
import CoreImage.CIFilterBuiltins

@main
struct ControlPivotMacApp: App {
    @StateObject private var host = HostModel()
    var body: some Scene {
        Window("Control Pivot", id: "companion") {
            CompanionView(host: host)
                .frame(width: 480, height: 850)
                .preferredColorScheme(.dark)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)
        .windowStyle(.hiddenTitleBar)

        MenuBarExtra {
            CompanionMenu(host: host)
        } label: {
            Image(systemName: host.phoneName == nil ? "computermouse" : "computermouse.fill")
        }
    }
}

private struct CompanionMenu: View {
    @ObservedObject var host: HostModel
    @Environment(\.openWindow) private var openWindow
    var body: some View {
        Text(host.phoneName.map { "Connected to \($0)" } ?? "Waiting for your iPhone")
        Button("Open Control Pivot") { openWindow(id: "companion"); NSApp.activate(ignoringOtherApps: true) }
        Toggle("Pause controls", isOn: $host.paused)
        Button(host.usbEnabled ? "Use Wi-Fi" : "Use USB cable") { host.setUSBEnabled(!host.usbEnabled) }
        if host.phoneName != nil { Button("Disconnect iPhone") { host.disconnect() } }
        Divider()
        Button("Quit Control Pivot") { host.disconnect(); NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

struct CompanionView: View {
    @ObservedObject var host: HostModel
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                PivotMark(size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text("control pivot").font(.system(size: 20, weight: .semibold, design: .rounded))
                    Text("MAC COMPANION").font(.system(size: 9, weight: .medium, design: .monospaced)).tracking(2).foregroundStyle(PivotStyle.muted)
                }
                Spacer()
                StatusDot(active: host.listening)
                Text(host.listening ? "Available" : "Starting").font(.system(size: 11)).foregroundStyle(PivotStyle.muted)
            }.padding(.bottom, 22)

            VStack(spacing: 7) {
                Text(host.phoneName == nil ? "Small screen.\nBig control." : "You’re in control.")
                    .font(.system(size: 32, weight: .semibold, design: .rounded)).multilineTextAlignment(.center).tracking(-1)
                Text(host.phoneName.map { "\($0) is connected to this Mac." } ?? "Open Control Pivot on your iPhone\nand scan to connect.")
                    .font(.system(size: 13)).foregroundStyle(PivotStyle.muted).multilineTextAlignment(.center).lineSpacing(3)
            }
            Spacer(minLength: 12)
            if host.phoneName != nil {
                ZStack {
                    Circle().stroke(PivotStyle.lime.opacity(0.1), lineWidth: 1).frame(width: 205, height: 205)
                    Circle().stroke(PivotStyle.lime.opacity(0.2), lineWidth: 1).frame(width: 160, height: 160)
                    Image(systemName: host.paused ? "pause.fill" : "iphone.radiowaves.left.and.right")
                        .font(.system(size: 56, weight: .ultraLight)).foregroundStyle(PivotStyle.lime)
                }.frame(height: 225)
            } else if let code = host.pairing, let image = qrImage(code.link) {
                Image(nsImage: image).interpolation(.none).resizable().scaledToFit()
                    .frame(width: 176, height: 176).padding(12).background(.white, in: RoundedRectangle(cornerRadius: 22))
                    .accessibilityLabel("Scan this pairing QR code with Control Pivot on iPhone")
            } else {
                ProgressView().frame(height: 220)
            }
            Spacer(minLength: 12)
            VStack(spacing: 12) {
                statusRow("Connection", value: host.phoneName != nil ? host.connectionRoute : host.listening ? "Ready to pair" : "Unavailable", ready: host.phoneName != nil, icon: host.usbEnabled ? "cable.connector" : "wifi")
                if !host.usbEnabled {
                    statusRow("Wi-Fi network", value: host.wifiAddress == nil ? "Not connected" : "Available", ready: host.wifiAddress != nil, icon: "network")
                }
                statusRow("Mac control permission", value: host.accessibility ? "Allowed" : "Needs access", ready: host.accessibility, icon: "hand.raised")
                if !host.accessibility {
                    Button("Allow Accessibility access") { host.injector.requestAccessibility() }.buttonStyle(PivotButtonStyle(prominent: true))
                    Text("Enable Control Pivot in System Settings → Privacy & Security → Accessibility.")
                        .font(.system(size: 10)).foregroundStyle(PivotStyle.muted).multilineTextAlignment(.center)
                } else if host.phoneName != nil {
                    Button(host.paused ? "Resume controls" : "Pause controls") { host.paused.toggle() }.buttonStyle(PivotButtonStyle(prominent: true))
                }
                Button(host.usbEnabled ? "Use Wi-Fi" : "Use USB cable") { host.setUSBEnabled(!host.usbEnabled) }
                    .font(.system(size: 12, weight: .semibold)).tint(PivotStyle.lime)
                if host.usbEnabled {
                    Text(host.usbStatus).font(.system(size: 10)).foregroundStyle(PivotStyle.muted).multilineTextAlignment(.center)
                }
            }.padding(18).background(PivotStyle.panel, in: RoundedRectangle(cornerRadius: 22))
            if let error = host.error {
                Text(error).font(.system(size: 11)).foregroundStyle(.orange).multilineTextAlignment(.center).padding(.top, 10)
            }
            HStack(spacing: 16) {
                if host.phoneName != nil {
                    Button("Disconnect") { host.disconnect() }
                } else {
                    Button("Copy pairing link") { host.copyLink() }.disabled(!host.listening)
                }
                Circle().fill(PivotStyle.muted.opacity(0.4)).frame(width: 3, height: 3)
                Button("New pairing code") { host.renewPairing() }
            }.buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(PivotStyle.muted).padding(.top, 18)
            Text("NEARBY DEVICES · ENCRYPTED · NO CLOUD").font(.system(size: 8, design: .monospaced)).tracking(1.5).foregroundStyle(PivotStyle.muted.opacity(0.6)).padding(.top, 14)
        }
        .foregroundStyle(.white).padding(28).padding(.top, 8).background(PivotStyle.background)
    }

    private func statusRow(_ title: String, value: String, ready: Bool, icon: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon).frame(width: 18).foregroundStyle(PivotStyle.muted)
            Text(title).font(.system(size: 12))
            Spacer()
            StatusDot(active: ready)
            Text(value).font(.system(size: 11)).foregroundStyle(ready ? PivotStyle.lime : .orange)
        }
    }

    private func qrImage(_ value: String) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}
