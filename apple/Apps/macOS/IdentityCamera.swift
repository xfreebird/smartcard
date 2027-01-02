import SwiftUI
import AVFoundation
import CoreImage
import Combine

/// Camera discovery and session creation can wait indefinitely on the system
/// camera service. Closing the sheet or timing out must not wait for that IPC.
enum IdentityCameraSetup {
    private static let queue = DispatchQueue(label: "md.esemnbun.camera-setup", qos: .userInitiated)

    static func perform<T: Sendable>(timeout: Duration = .seconds(10),
                                     _ work: @escaping @Sendable () -> T) async -> T? {
        guard !Task.isCancelled else { return nil }
        let (results, reply) = AsyncStream<T>.makeStream()
        let request = DispatchWorkItem {
            reply.yield(work())
            reply.finish()
        }
        queue.async(execute: request)
        let timer = Task {
            do { try await Task.sleep(for: timeout) } catch { return }
            reply.finish()
        }
        defer {
            request.cancel()
            timer.cancel()
        }
        var iterator = results.makeAsyncIterator()
        return await iterator.next()
    }
}

/// Camera defaults can mirror a front-facing preview independently of its video output.
/// Keep the printed text readable in both the preview and the image used for OCR.
private func keepTextReadable(_ connection: AVCaptureConnection?) {
    guard let connection, connection.isVideoMirroringSupported else { return }
    connection.automaticallyAdjustsVideoMirroring = false
    connection.isVideoMirrored = false
}

/// The preview and output share a video-only session. Only the current recognition
/// attempt or an explicit capture keeps an image, in memory only.
private final class CameraStream: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "md.esemnbun.card-camera", qos: .userInitiated)
    private let input: AVCaptureDeviceInput?
    private let output = AVCaptureVideoDataOutput()
    // All mutable state belongs to queue, including delegate delivery.
    private lazy var context = CIContext(options: [.cacheIntermediates: false])
    private var waiting: (@MainActor (CGImage?) -> Void)?
    private var onReady: (@MainActor (Bool) -> Void)?
    private var target: (holderID: String, receive: @MainActor (IdentityDocumentScan.Fields) -> Void)?
    private var liveScan: Task<Void, Never>?
    private var nextScan = DispatchTime.now()
    private var stopped = false

    init(deviceID: String) {
        // Finish potentially slow input setup before the view decides whether
        // it is still visible and should start capturing.
        input = AVCaptureDevice(uniqueID: deviceID).flatMap { try? AVCaptureDeviceInput(device: $0) }
        super.init()
    }

    func start(expectedHolderID: String?,
               ready: @escaping @MainActor (Bool) -> Void,
               recognized: @escaping @MainActor (IdentityDocumentScan.Fields) -> Void) {
        queue.async { [self] in
            guard !stopped, let input,
                  session.canAddInput(input) else { return DispatchQueue.main.async { ready(false) } }
            session.addInput(input)
            if session.canSetSessionPreset(.hd1920x1080) { session.sessionPreset = .hd1920x1080 }
            else if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            output.alwaysDiscardsLateVideoFrames = true
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            guard session.canAddOutput(output) else { return DispatchQueue.main.async { ready(false) } }
            session.addOutput(output)
            keepTextReadable(output.connection(with: .video))
            output.setSampleBufferDelegate(self, queue: queue)
            onReady = ready
            if let expectedHolderID, !expectedHolderID.isEmpty { target = (expectedHolderID, recognized) }
            session.startRunning()
            if !session.isRunning { fail() }
        }
    }

    func capture(_ receive: @escaping @MainActor (CGImage?) -> Void) {
        queue.async { [self] in
            guard !stopped, session.isRunning, waiting == nil else { return DispatchQueue.main.async { receive(nil) } }
            cancelLiveScan()
            waiting = receive
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard !stopped else { return }
        if let ready = onReady {
            onReady = nil
            DispatchQueue.main.async { ready(true) }
        }
        if let receive = waiting {
            waiting = nil
            let frame = image(from: sample, fullFrame: true)
            DispatchQueue.main.async { receive(frame) }
            return
        }
        // Never queue video buffers behind Vision. Once a request finishes, inspect
        // the next fresh frame at most three times a second.
        guard target != nil, liveScan == nil, DispatchTime.now() >= nextScan else { return }
        nextScan = .now() + .milliseconds(350)
        guard let frame = image(from: sample, fullFrame: false) else { return }
        liveScan = Task.detached(priority: .userInitiated) { [weak self] in
            let fields = try? await IdentityDocumentScan.scanLiveFrame(frame)
            guard !Task.isCancelled, let self else { return }
            self.queue.async {
                self.liveScan = nil
                guard let fields, let target = self.target, fields.holderID == target.holderID else { return }
                self.target = nil
                DispatchQueue.main.async { target.receive(fields) }
            }
        }
    }

    private func image(from sample: CMSampleBuffer, fullFrame: Bool) -> CGImage? {
        guard let buffer = CMSampleBufferGetImageBuffer(sample),
              (1...4096).contains(CVPixelBufferGetWidth(buffer)),
              (1...4096).contains(CVPixelBufferGetHeight(buffer)) else { return nil }
        let image = CIImage(cvPixelBuffer: buffer)
        // Core Image uses a bottom-left origin. Keep a generous margin around the
        // yellow area in the preview while excluding unrelated text above the card.
        var region = image.extent
        if !fullFrame { region.size.height = ceil(region.height * 0.55) }
        return context.createCGImage(image, from: region)
    }

    private func cancelLiveScan() {
        target = nil
        liveScan?.cancel()
        liveScan = nil
    }

    private func fail() {
        if let ready = onReady { DispatchQueue.main.async { ready(false) } }
        onReady = nil
    }

    func stop() {
        queue.async { [self] in
            stopped = true
            waiting = nil
            onReady = nil
            cancelLiveScan()
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning { session.stopRunning() }
        }
    }
}

private struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspect
        keepTextReadable(layer.connection)
        view.layer = layer
        view.wantsLayer = true
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {
        keepTextReadable((view.layer as? AVCaptureVideoPreviewLayer)?.connection)
    }
}

struct IdentityCamera: View {
    /// Read device properties during discovery, never during SwiftUI layout.
    private struct Camera: Identifiable, Sendable {
        let id: String
        let name: String

        init(_ device: AVCaptureDevice) {
            id = device.uniqueID
            name = device.localizedName
        }
    }

    let expectedHolderID: String?
    var scanningCAN = false
    let recognized: (IdentityDocumentScan.Fields) -> Void
    let capture: (CGImage) -> Void
    let failed: (L10n.Key) -> Void
    @State private var devices: [Camera] = []
    @State private var selection = ""
    @State private var stream: CameraStream?
    @State private var ready = false
    @State private var taking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(L10n.text(scanningCAN ? .ro_can_hint : .identity_camera_intro)).fixedSize(horizontal: false, vertical: true)
            ZStack {
                Color.black
                // Wait for a connected input before configuring the preview's mirror setting.
                if ready, let stream {
                    CameraPreview(session: stream.session).id(ObjectIdentifier(stream))
                }
                if ready {
                    RoundedRectangle(cornerRadius: 13).stroke(.white, lineWidth: 2)
                        .frame(width: 380, height: 240)
                        .overlay(alignment: .bottom) {
                            if !scanningCAN {
                                RoundedRectangle(cornerRadius: 6).stroke(.yellow, lineWidth: 2)
                                    .background(.yellow.opacity(0.08)).frame(width: 362, height: 77)
                                    .padding(.bottom, 9)
                            }
                        }.shadow(radius: 2).accessibilityHidden(true)
                } else {
                    ProgressView().colorScheme(.dark)
                }
            }
            .frame(height: 280).clipShape(RoundedRectangle(cornerRadius: 12)).privacySensitive()
            Text(L10n.text(scanningCAN ? .ro_can_compare : .identity_position)).font(.callout).fixedSize(horizontal: false, vertical: true)
            HStack {
                if devices.count > 1 {
                    Picker(L10n.text(.identity_camera_select), selection: $selection) {
                        ForEach(devices) { camera in
                            Text(verbatim: camera.name).tag(camera.id)
                        }
                    }.frame(maxWidth: 320).disabled(taking)
                }
                Spacer()
                Button {
                    guard let stream, ready, !taking else { return }
                    taking = true
                    stream.capture { [weak stream] frame in
                        guard let stream, stream === self.stream else { return }
                        stop()
                        if let frame { capture(frame) } else { failed(.identity_camera_failed) }
                    }
                } label: {
                    Label(L10n.text(.identity_capture), systemImage: "camera")
                }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(!ready || taking).accessibilityIdentifier("identity.capture")
            }
        }
        .task {
            let cameras = await IdentityCameraSetup.perform {
                AVCaptureDevice.DiscoverySession(
                    deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera],
                    mediaType: .video, position: .unspecified).devices.map(Camera.init)
            }
            guard !Task.isCancelled else { return }
            guard let cameras, let device = cameras.first, NSApp.isActive else {
                return failed(.identity_camera_failed)
            }
            let allowed = await AVCaptureDevice.requestAccess(for: .video)
            guard !Task.isCancelled else { return }
            guard allowed else { return failed(.identity_camera_denied) }
            // The permission prompt can briefly take focus. Never start a camera in the background.
            for _ in 0..<20 where !NSApp.isActive {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            guard NSApp.isActive else { return failed(.identity_camera_failed) }
            devices = cameras
            selection = device.id
        }
        .task(id: selection) { [id = selection] in
            guard !id.isEmpty else { return }
            stop()
            let session = await IdentityCameraSetup.perform { CameraStream(deviceID: id) }
            guard !Task.isCancelled, selection == id else { return }
            guard NSApp.isActive, let next = session, devices.contains(where: { $0.id == id }) else {
                return failed(.identity_camera_failed)
            }
            stream = next
            next.start(expectedHolderID: expectedHolderID) { [weak next] success in
                guard let next, next === stream else { return }
                if success { ready = true } else { stop(); failed(.identity_camera_failed) }
            } recognized: { [weak next] fields in
                guard let next, next === stream, selection == id, !taking, NSApp.isActive else { return }
                stop()
                recognized(fields)
            }
        }
        .task(id: ready && !taking ? nil : stream.map(ObjectIdentifier.init)) {
            guard let expected = stream, !ready || taking else { return }
            do { try await Task.sleep(for: .seconds(10)) } catch { return }
            if !Task.isCancelled, stream === expected, !ready || taking { stop(); failed(.identity_camera_failed) }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureDevice.wasDisconnectedNotification).receive(on: DispatchQueue.main)) { event in
            if stream != nil, let device = event.object as? AVCaptureDevice, device.uniqueID == selection {
                stop()
                failed(.identity_camera_failed)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVCaptureSession.runtimeErrorNotification).receive(on: DispatchQueue.main)) { event in
            if let stream, let session = event.object as? AVCaptureSession, session === stream.session {
                stop()
                failed(.identity_camera_failed)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            if stream != nil { stop(); failed(.identity_camera_failed) }
        }
        .onDisappear { stop() }
    }

    private func stop() {
        stream?.stop()
        stream = nil
        ready = false
        taking = false
    }
}
