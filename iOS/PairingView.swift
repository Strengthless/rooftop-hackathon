import SwiftUI
import AVFoundation

struct PairingView: View {
    @ObservedObject var model: ControllerModel
    @Environment(\.dismiss) private var dismiss
    @State private var scanning = false
    @State private var link = ""
    @State private var scannerError: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    PivotMark(size: 48).padding(.top, 16)
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Meet your Mac.").font(.system(size: 36, weight: .semibold, design: .rounded)).tracking(-1)
                        Text(model.transport == .usb
                             ? "Plug your iPhone into your Mac.\nChoose Use USB cable in the Mac companion, then scan its code."
                             : "Two devices. One connection.\nKeep your iPhone and Mac on the same Wi-Fi, with Wi-Fi enabled on both.")
                            .font(.system(size: 15)).foregroundStyle(PivotStyle.muted).lineSpacing(4)
                    }
                    if model.state == .connected {
                        Button("Disconnect from \(model.macName)") { model.disconnect(); dismiss() }.buttonStyle(PivotButtonStyle())
                    }
                    VStack(alignment: .leading, spacing: 20) {
                        step("01", "Open the Mac companion", "Run Control Pivot Mac from the project’s Xcode scheme.")
                        step("02", "Allow Mac control", "Enable Accessibility and Local Network access when requested.")
                        step("03", "Scan the pairing code", "The QR code appears in the Mac companion window.")
                    }.padding(22).frame(maxWidth: .infinity, alignment: .leading).background(PivotStyle.panel, in: RoundedRectangle(cornerRadius: 24))
                    Button { scanning = true; scannerError = nil } label: { Label("Scan Mac code", systemImage: "qrcode.viewfinder") }
                        .buttonStyle(PivotButtonStyle(prominent: true))
                    if let code = model.pairing {
                        Button("Reconnect to \(code.name)") { model.connect(code); dismiss() }.buttonStyle(PivotButtonStyle())
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("HAVE A PAIRING LINK?").font(.system(size: 10, weight: .medium, design: .monospaced)).tracking(2).foregroundStyle(PivotStyle.muted)
                        TextField("Paste the link copied on your Mac", text: $link)
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                            .font(.system(size: 13)).padding(16).background(PivotStyle.panel, in: RoundedRectangle(cornerRadius: 14))
                            .privacySensitive()
                        Button("Connect with link") { connect(link) }.buttonStyle(PivotButtonStyle()).disabled(link.isEmpty)
                    }
                    if let error = scannerError ?? model.error { Text(error).font(.system(size: 13)).foregroundStyle(.orange) }
                    Text("Your controls travel directly to your Mac over an encrypted connection. No account or server needed.")
                        .font(.system(size: 12)).foregroundStyle(PivotStyle.muted).lineSpacing(3)
                }.padding(24)
            }
            .background(PivotStyle.background).foregroundStyle(.white)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.tint(PivotStyle.lime) } }
            .fullScreenCover(isPresented: $scanning) {
                QRScannerView { result in
                    scanning = false
                    switch result {
                    case .success(let link): connect(link)
                    case .failure(let error): scannerError = error.localizedDescription
                    }
                }
            }
        }.preferredColorScheme(.dark)
    }

    private func connect(_ link: String) {
        do { let code = try PairingCode(link: link); model.connect(code); dismiss() }
        catch { scannerError = error.localizedDescription }
    }

    private func step(_ number: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Text(number).font(.system(size: 12, design: .monospaced)).foregroundStyle(PivotStyle.lime).padding(.top, 3)
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(.system(size: 15, weight: .semibold))
                Text(detail).font(.system(size: 12)).foregroundStyle(PivotStyle.muted).lineSpacing(3)
            }
        }
    }
}

private struct QRScannerView: View {
    let completion: (Result<String, Error>) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ZStack {
            QRScanner(completion: completion).ignoresSafeArea()
            VStack {
                HStack {
                    Text("SCAN YOUR MAC").font(.system(size: 12, weight: .semibold, design: .monospaced)).tracking(2)
                    Spacer()
                    Button { dismiss() } label: { Image(systemName: "xmark").padding(14).background(.black.opacity(0.5), in: Circle()) }
                }.padding(24)
                Spacer()
                RoundedRectangle(cornerRadius: 28).stroke(PivotStyle.lime, style: StrokeStyle(lineWidth: 2, dash: [36, 28])).frame(width: 260, height: 260)
                Spacer()
                Text("Point at the QR code in the\nControl Pivot Mac window.").multilineTextAlignment(.center).font(.system(size: 15)).padding(24).background(.black.opacity(0.65), in: RoundedRectangle(cornerRadius: 20)).padding(.bottom, 36)
            }.foregroundStyle(.white)
        }.background(.black)
    }
}

private struct QRScanner: UIViewControllerRepresentable {
    let completion: (Result<String, Error>) -> Void
    func makeUIViewController(context: Context) -> ScannerController { ScannerController(completion: completion) }
    func updateUIViewController(_ controller: ScannerController, context: Context) {}
    static func dismantleUIViewController(_ controller: ScannerController, coordinator: ()) { controller.stop() }
}

private final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "controlpivot.qr")
    private let completion: (Result<String, Error>) -> Void
    private var preview: AVCaptureVideoPreviewLayer?
    private var finished = false
    private var alive = true

    init(completion: @escaping (Result<String, Error>) -> Void) { self.completion = completion; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        view.layer.addSublayer(layer)
        preview = layer
        AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
            DispatchQueue.main.async {
                guard let self, self.alive else { return }
                guard allowed else {
                    self.finish(.failure(NSError(domain: "Camera", code: 1, userInfo: [NSLocalizedDescriptionKey: "Allow camera access in iPhone Settings to scan. You can also paste a pairing link."])))
                    return
                }
                self.queue.async { [weak self] in self?.configure() }
            }
        }
    }

    private func configure() {
        do {
            guard let camera = AVCaptureDevice.default(for: .video) else { throw ProtocolError.invalidPairing }
            let input = try AVCaptureDeviceInput(device: camera)
            let output = AVCaptureMetadataOutput()
            session.beginConfiguration()
            guard session.canAddInput(input), session.canAddOutput(output) else { session.commitConfiguration(); throw ProtocolError.invalidPairing }
            session.addInput(input); session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            session.commitConfiguration()
            session.startRunning()
        } catch {
            DispatchQueue.main.async { [weak self] in self?.finish(.failure(error)) }
        }
    }

    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); preview?.frame = view.bounds }
    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput metadataObjects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let value = (metadataObjects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
        // Ignore unrelated QR codes rather than close the scanner on a background poster.
        guard value.hasPrefix("controlpivot://") else { return }
        finish(.success(value))
    }
    private func finish(_ result: Result<String, Error>) { guard !finished, alive else { return }; finished = true; stop(); completion(result) }
    func stop() { alive = false; let session = session; queue.async { session.stopRunning() } }
}
