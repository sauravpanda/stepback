import AVFoundation
import UIKit

/// The front camera. Video only: with no audio input the capture session
/// never touches the app's audio session, and no microphone prompt appears.
@MainActor
final class GhostCameraSource: GhostCaptureSource {

    var onEvent: ((GhostCaptureEvent) -> Void)?
    var previewView: UIView { cameraView }

    private let cameraView = GhostCameraView()
    private let recorder = GhostCameraRecorder()
    private var rotation: AVCaptureDevice.RotationCoordinator?
    private var rotationObservation: NSKeyValueObservation?
    private nonisolated(unsafe) var observers: [NSObjectProtocol] = []

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        recorder.stop()
    }

    func prepare() async throws {
        try await Self.requestAccess()
        if rotation == nil {
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) else {
                throw GhostFailure.noCamera
            }
            try await recorder.configure(device: device)
            cameraView.previewLayer.session = recorder.session
            observeRotation(of: device)
            observeSession()
        }
        try await recorder.start()
    }

    func startRecording(to url: URL) throws {
        // Fixed for the whole take: a movie track has one orientation, so
        // turning the phone midway can't be followed.
        let degrees = rotation?.videoRotationAngleForHorizonLevelCapture ?? 90
        recorder.begin(try GhostTakeWriter(url: url, clockwiseDegrees: degrees))
    }

    func stopRecording() async throws -> GhostCapture {
        guard let writer = await recorder.end() else {
            throw GhostFailure.captureFailed("Nothing was being recorded.")
        }
        return try await writer.finish()
    }

    func cancelRecording() async {
        await recorder.end()?.cancel()
    }

    func suspend() {
        recorder.stop()
    }

    private static func requestAccess() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return
        case .notDetermined:
            guard await AVCaptureDevice.requestAccess(for: .video) else { throw GhostFailure.cameraDenied }
        case .restricted: throw GhostFailure.cameraRestricted
        default: throw GhostFailure.cameraDenied
        }
    }

    private func observeRotation(of device: AVCaptureDevice) {
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: cameraView.previewLayer)
        rotation = coordinator
        rotationObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelPreview,
            options: [.initial, .new]
        ) { [weak self] coordinator, _ in
            let degrees = coordinator.videoRotationAngleForHorizonLevelPreview
            Task { @MainActor in self?.cameraView.rotate(to: degrees) }
        }
    }

    private func observeSession() {
        let center = NotificationCenter.default
        func observe(_ name: Notification.Name, _ handler: @escaping @MainActor (Notification) -> Void) {
            observers.append(center.addObserver(forName: name, object: recorder.session, queue: .main) { note in
                MainActor.assumeIsolated { handler(note) }
            })
        }
        observe(AVCaptureSession.wasInterruptedNotification) { [weak self] _ in self?.onEvent?(.interrupted) }
        observe(AVCaptureSession.interruptionEndedNotification) { [weak self] _ in self?.onEvent?(.resumed) }
        observe(AVCaptureSession.runtimeErrorNotification) { [weak self] note in
            let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
            self?.onEvent?(.failed(error?.localizedDescription ?? "The camera stopped."))
        }
    }
}

/// The half of the camera that lives on its own queue: session control
/// blocks, and frames arrive 30 times a second.
private final class GhostCameraRecorder: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {

    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.sauravpanda.stepback.ghost.camera", qos: .userInitiated)
    // Only touched on `queue`.
    private var writer: GhostTakeWriter?

    func configure(device: AVCaptureDevice) async throws {
        try await onQueue { [self] in
            session.beginConfiguration()
            defer { session.commitConfiguration() }
            session.automaticallyConfiguresApplicationAudioSession = false
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input) else {
                throw GhostFailure.cameraUnavailable("The front camera is in use.")
            }
            session.addInput(input)
            session.sessionPreset = session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : .high

            let output = AVCaptureVideoDataOutput()
            output.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddOutput(output) else {
                throw GhostFailure.cameraUnavailable("The front camera can't record video.")
            }
            session.addOutput(output)
            // Frames as the sensor sees them. Rotation is written to the
            // track and mirroring is applied when blending, so neither can
            // be applied twice.
            if let connection = output.connection(with: .video) {
                if connection.isVideoRotationAngleSupported(0) { connection.videoRotationAngle = 0 }
                if connection.isVideoMirroringSupported {
                    connection.automaticallyAdjustsVideoMirroring = false
                    connection.isVideoMirrored = false
                }
            }
        }
    }

    func start() async throws {
        try await onQueue { [self] in
            if !session.isRunning { session.startRunning() }
            guard session.isRunning || session.isInterrupted else {
                throw GhostFailure.cameraUnavailable("Close other apps using it and try again.")
            }
        }
    }

    func stop() {
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func begin(_ writer: GhostTakeWriter) {
        queue.async { self.writer = writer }
    }

    /// Detaches the writer on the frame queue, so no append can follow.
    func end() async -> GhostTakeWriter? {
        await withCheckedContinuation { continuation in
            queue.async {
                let finished = self.writer
                self.writer = nil
                continuation.resume(returning: finished)
            }
        }
    }

    func captureOutput(
        _ output: AVCaptureOutput,
        didOutput sampleBuffer: CMSampleBuffer,
        from connection: AVCaptureConnection
    ) {
        guard let writer, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if let clock = session.synchronizationClock {
            time = CMSyncConvertTime(time, from: clock, to: CMClockGetHostTimeClock())
        }
        writer.append(buffer, hostTime: time)
    }

    private func onQueue(_ work: @escaping @Sendable () throws -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }
}

private final class GhostCameraView: UIView {
    override static var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        guard let layer = layer as? AVCaptureVideoPreviewLayer else {
            preconditionFailure("GhostCameraView.layer must be an AVCaptureVideoPreviewLayer")
        }
        return layer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        previewLayer.videoGravity = .resizeAspect
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func rotate(to degrees: CGFloat) {
        guard let connection = previewLayer.connection,
              connection.isVideoRotationAngleSupported(degrees) else { return }
        connection.videoRotationAngle = degrees
    }
}
