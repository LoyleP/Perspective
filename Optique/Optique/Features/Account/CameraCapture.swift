import SwiftUI
import AVFoundation
import Combine

/// Drives the camera: preview, flash, front/back, one still photo. In the simulator it makes a sample picture.
@MainActor
final class CameraController: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    let session = AVCaptureSession()
    @Published var flashOn = false
    @Published var isDenied = false
    private let output = AVCapturePhotoOutput()
    private var position: AVCaptureDevice.Position = .front
    private var onPhoto: ((UIImage) -> Void)?

    func start() {
        #if targetEnvironment(simulator)
        return
        #else
        Task {
            guard await AVCaptureDevice.requestAccess(for: .video) else { isDenied = true; return }
            configure()
            let session = session
            DispatchQueue.global().async { session.startRunning() }
        }
        #endif
    }

    func stop() {
        let session = session
        DispatchQueue.global().async { session.stopRunning() }
    }

    func flip() {
        position = position == .front ? .back : .front
        configure()
    }

    private func configure() {
        session.beginConfiguration()
        session.sessionPreset = .photo
        session.inputs.forEach { session.removeInput($0) }
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
           let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
        }
        if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
        output.connection(with: .video)?.isVideoMirrored = position == .front
        session.commitConfiguration()
    }

    func capture(_ completion: @escaping (UIImage) -> Void) {
        #if targetEnvironment(simulator)
        let size = CGSize(width: 900, height: 1200)
        completion(UIGraphicsImageRenderer(size: size).image { context in
            let colors = [UIColor(red: 0.85, green: 0.62, blue: 0.4, alpha: 1).cgColor, UIColor(red: 0.2, green: 0.15, blue: 0.12, alpha: 1).cgColor]
            let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil)!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
        })
        #else
        onPhoto = completion
        let settings = AVCapturePhotoSettings()
        if output.supportedFlashModes.contains(.on) { settings.flashMode = flashOn ? .on : .off }
        output.capturePhoto(with: settings, delegate: self)
        #endif
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else { return }
        Task { @MainActor in self.onPhoto?(image); self.onPhoto = nil }
    }
}

private struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class View: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    }

    func makeUIView(context: Context) -> View {
        let view = View()
        let layer = view.layer as! AVCaptureVideoPreviewLayer
        layer.session = session
        layer.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ uiView: View, context: Context) {}
}

/// Full-screen camera. After the shot the controls fade and the picture shrinks into the profile avatar's spot.
struct CameraCaptureView: View {
    /// Saves the photo; the view closes itself once this returns.
    let onPhoto: (UIImage) async -> Void
    /// Called when the shot is taken, so the screens behind can fade away.
    let onMorph: () -> Void
    let onClose: () -> Void

    @StateObject private var camera = CameraController()
    @State private var captured: UIImage?
    @State private var morphs = false
    @State private var finished = false

    /// Where the profile page draws its avatar (diameter 88, centre 152 pt from the top).
    private let avatarSize: CGFloat = 88
    private let avatarCentreY: CGFloat = 152

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = width * 1.366
            let top = proxy.size.height * 0.126
            let target = CGPoint(x: width / 2, y: avatarCentreY - proxy.frame(in: .global).minY)
            ZStack {
                Color.black.opacity(morphs ? 0 : 1).animation(.easeOut(duration: 0.22), value: morphs)

                Group {
                    if let captured {
                        Image(uiImage: captured).resizable().scaledToFill()
                    } else {
                        previewContent
                    }
                }
                .frame(width: morphs ? avatarSize : width, height: morphs ? avatarSize : height)
                .clipShape(RoundedRectangle(cornerRadius: morphs ? avatarSize / 2 : 24, style: .continuous))
                .overlay(alignment: .top) { flashButton.opacity(captured == nil ? 1 : 0) }
                .position(morphs ? target : CGPoint(x: width / 2, y: top + height / 2))

                controls(proxy: proxy)
                    .opacity(captured == nil ? 1 : 0)
            }
        }
        .opacity(finished ? 0 : 1)
        .ignoresSafeArea()
        .onAppear { camera.start() }
        .onDisappear { camera.stop() }
    }

    @ViewBuilder
    private var previewContent: some View {
        #if targetEnvironment(simulator)
        LinearGradient(colors: [Color(red: 0.85, green: 0.62, blue: 0.4), Color(red: 0.2, green: 0.15, blue: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
        #else
        if camera.isDenied {
            Color(white: 0.1).overlay {
                Text("Autorisez l'appareil photo dans les Réglages.")
                    .typeStyle(.body).foregroundStyle(.white.opacity(0.8)).multilineTextAlignment(.center).padding(AppSpacing.l)
            }
        } else {
            CameraPreview(session: camera.session)
        }
        #endif
    }

    private var flashButton: some View {
        Button { camera.flashOn.toggle() } label: {
            Image(systemName: camera.flashOn ? "bolt.fill" : "bolt.slash.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
        }
        .padding(.top, AppSpacing.s)
        .accessibilityLabel("Flash")
    }

    /// The screen's real safe area: this view ignores its own, so the proxy reports zero.
    private static var windowInsets: UIEdgeInsets {
        (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.keyWindow?.safeAreaInsets ?? .zero
    }

    private func controls(proxy: GeometryProxy) -> some View {
        ZStack {
            Button(action: onClose) {
                Image(systemName: "xmark").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Fermer")
            .position(x: 36, y: Self.windowInsets.top + 18)

            Button { shoot() } label: {
                Circle().fill(.white).frame(width: 64, height: 64)
                    .padding(5).overlay(Circle().stroke(.white, lineWidth: 3)).padding(0)
            }
            .accessibilityLabel("Prendre la photo")
            .position(x: proxy.size.width / 2 - 8, y: proxy.size.height - Self.windowInsets.bottom - 100)

            Button { camera.flip() } label: {
                Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 22, weight: .medium)).foregroundStyle(.white).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Changer de caméra")
            .position(x: proxy.size.width / 2 + 100, y: proxy.size.height - Self.windowInsets.bottom - 100)
        }
    }

    private func shoot() {
        camera.capture { image in
            captured = image
            camera.stop()
            Task {
                try? await Task.sleep(for: .milliseconds(80))
                onMorph()
                withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { morphs = true }
                async let saved: Void = onPhoto(image)
                try? await Task.sleep(for: .milliseconds(600))
                await saved
                // The profile's own avatar now sits under the picture, so it can go.
                withTransaction(Transaction(animation: nil)) { finished = true }
                onClose()
            }
        }
    }
}
