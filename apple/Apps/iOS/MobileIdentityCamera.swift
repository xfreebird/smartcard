#if os(iOS)
@preconcurrency import AVFoundation
import CoreImage
import SwiftUI

/// One explicit, video-only session. The camera never writes a file or initiates a chip read.
struct MobileIdentityCamera: View {
    let expectedHolderID: String?
    let close: (IdentityDocumentScan.Fields?) -> Void
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    #if DEBUG && targetEnvironment(simulator)
    @Environment(AppModel.self) private var model
    #endif
    @State private var captureID: UUID?
    @State private var message: L10n.Key?
    @State private var closed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    if let captureID, phase == .active, !closed {
                        CardPreview(expectedHolderID: expectedHolderID, update: { event in
                            // A result queued before the pause belongs to the old stream.
                            guard self.captureID == captureID else { return }
                            receive(event)
                        })
                            .id(captureID)
                            .aspectRatio(CardStream.ratio, contentMode: .fit)
                            .overlay {
                                GeometryReader { rect in
                                    RoundedRectangle(cornerRadius: 7)
                                        .strokeBorder(.yellow, lineWidth: 3)
                                        .frame(width: rect.size.width * 0.94, height: rect.size.height * 0.38)
                                        .offset(x: rect.size.width * 0.03, y: rect.size.height * 0.57)
                                }
                                .allowsHitTesting(false)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 16))
                            .accessibilityHidden(true)
                        Text(L10n.text(.identity_position))
                            .font(.headline).fixedSize(horizontal: false, vertical: true)
                    } else if message == nil {
                        ProgressView()
                    }
                    if let message {
                        Label(L10n.text(message), systemImage: "exclamationmark.circle")
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(.secondary)
                        if message == .mobile_entry_camera_denied {
                            Button(L10n.text(.identity_camera_settings)) {
                                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                            }.nativeButtonStyle()
                        }
                    }
                }
                .frame(maxWidth: 560)
                .padding(20)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
            }
            .navigationTitle(L10n.text(.mobile_entry_scan))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L10n.text(.ui_cancel)) { finish(nil) }
                }
            }
        }
        .appPreferences()
        .task(id: phase) {
            guard phase == .active, !closed else { return }
            #if DEBUG && targetEnvironment(simulator)
            if model.identityOffline {
                // Exercise the real cover and its dismissal with checked, fictional rows.
                if model.identitySample == "camera",
                   let fields = try? IdentityDocumentScan.fields(from: [
                       ["IDMDAT0000000030000000000000<<"], ["9912315F3501014MDA<<<<<<<<<<<4"]
                   ]) {
                    receive(.matched(fields))
                } else {
                    message = .identity_camera_failed
                }
                return
            }
            #endif
            // Permission may have changed in Settings while this cover was paused.
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            let granted = status == .notDetermined
                ? await AVCaptureDevice.requestAccess(for: .video)
                : status == .authorized
            guard !Task.isCancelled, !closed, phase == .active else { return }
            message = granted ? nil : .mobile_entry_camera_denied
            captureID = granted ? UUID() : nil
        }
        .onChange(of: phase) { _, next in
            // Removing the preview stops capture and recognition, leaving the cover open.
            if next != .active { captureID = nil }
        }
        .onDisappear { closed = true }
    }

    private func receive(_ event: CardStream.Event) {
        guard !closed, phase == .active else { return }
        switch event {
        case .matched(let fields): finish(fields)
        case .mismatch: message = .mobile_entry_mismatch
        case .unavailable:
            captureID = nil
            message = .identity_camera_failed
        }
    }

    private func finish(_ value: IdentityDocumentScan.Fields?) {
        guard !closed else { return }
        closed = true
        close(value)
    }
}

private struct CardPreview: UIViewRepresentable {
    let expectedHolderID: String?
    let update: @MainActor @Sendable (CardStream.Event) -> Void

    final class Preview: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var rotation: AVCaptureDevice.RotationCoordinator?
        var observation: NSKeyValueObservation?
    }

    func makeCoordinator() -> CardStream {
        CardStream(expectedHolderID: expectedHolderID) { @MainActor @Sendable event in update(event) }
    }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        let stream = context.coordinator
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let layer = view.layer as? AVCaptureVideoPreviewLayer else {
            Task { @MainActor in update(.unavailable) }
            return view
        }
        layer.videoGravity = .resizeAspectFill
        layer.session = stream.session
        view.rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        stream.start(device) { [weak view, weak stream] in
            guard let view, let rotation = view.rotation else { return }
            view.observation = rotation.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.initial, .new]) {
                [weak view, weak stream] source, _ in
                let angle = source.videoRotationAngleForHorizonLevelPreview
                DispatchQueue.main.async { [weak view, weak stream] in
                    guard let view, view.rotation != nil, let stream else { return }
                    guard let preview = view.layer as? AVCaptureVideoPreviewLayer,
                          let connection = preview.connection, connection.isVideoRotationAngleSupported(angle) else {
                        stream.unavailable()
                        return
                    }
                    connection.videoRotationAngle = angle
                    stream.rotate(to: angle)
                }
            }
        }
        return view
    }

    func updateUIView(_ view: Preview, context: Context) {}

    static func dismantleUIView(_ view: Preview, coordinator: CardStream) {
        view.observation?.invalidate()
        view.observation = nil
        view.rotation = nil
        coordinator.stop()
    }
}

/// All session changes and mutable recognition state live on the delegate queue.
/// Vision receives at most one bounded crop, with late frames discarded at the source.
private final class CardStream: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    enum Event: Sendable { case matched(IdentityDocumentScan.Fields), mismatch, unavailable }
    static let ratio: CGFloat = 1.586
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "md.esemnbun.identity.camera", qos: .userInitiated)
    private let output = AVCaptureVideoDataOutput()
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let expectedHolderID: String?
    private let update: @MainActor @Sendable (Event) -> Void
    private var stopped = false
    private var angle: CGFloat?
    private var generation = 0
    private var earliest = ContinuousClock.now
    private var scan: Task<Void, Never>?

    init(expectedHolderID: String?, update: @escaping @MainActor @Sendable (Event) -> Void) {
        self.expectedHolderID = expectedHolderID
        self.update = update
    }

    func start(_ device: AVCaptureDevice, ready: @escaping @MainActor @Sendable () -> Void) {
        queue.async { [self] in
            guard !stopped else { return }
            guard let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else { finish(.unavailable); return }
            session.beginConfiguration()
            if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            session.addInput(input)
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(output) else {
                session.commitConfiguration()
                finish(.unavailable)
                return
            }
            session.addOutput(output)
            session.commitConfiguration()
            session.startRunning()
            guard session.isRunning else { finish(.unavailable); return }
            DispatchQueue.main.async { ready() }
        }
    }

    func rotate(to angle: CGFloat) {
        queue.async { [self] in
            guard !stopped, self.angle != angle else { return }
            guard let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(angle)
            else { finish(.unavailable); return }
            generation += 1
            scan?.cancel()
            connection.videoRotationAngle = angle
            self.angle = angle
        }
    }

    func unavailable() {
        queue.async { [self] in finish(.unavailable) }
    }

    func stop() {
        queue.async { [self] in finish(nil) }
    }

    private func finish(_ event: Event?) {
        guard !stopped else { return }
        stopped = true
        generation += 1
        scan?.cancel()
        output.setSampleBufferDelegate(nil, queue: nil)
        if session.isRunning { session.stopRunning() }
        if let event { DispatchQueue.main.async { [update] in update(event) } }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard !stopped, angle != nil, scan == nil, ContinuousClock.now >= earliest,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        earliest = .now.advanced(by: .milliseconds(200))
        let image = CIImage(cvPixelBuffer: buffer)
        // Preview and data connections have the same rotation. Reproduce aspect-fill
        // before selecting the lower half of the visible card around the three rows.
        let bounds = image.extent
        let width = min(bounds.width, bounds.height * Self.ratio)
        let height = width / Self.ratio
        let rows = CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2,
                          width: width, height: height / 2).integral.intersection(bounds)
        guard let crop = context.createCGImage(image, from: rows) else { return }
        let version = generation
        scan = Task.detached(priority: .userInitiated) { [weak self] in
            let result = try? await IdentityDocumentScan.scanLiveFrame(crop)
            self?.queue.async { [weak self] in
                guard let self else { return }
                self.scan = nil
                guard !self.stopped, self.generation == version, let result, let id = result.holderID else { return }
                if let expected = self.expectedHolderID, expected != id {
                    DispatchQueue.main.async { [update = self.update] in update(.mismatch) }
                } else {
                    self.finish(.matched(result))
                }
            }
        }
    }
}
#endif
