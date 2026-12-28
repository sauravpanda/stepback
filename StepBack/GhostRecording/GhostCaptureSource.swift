import AVFoundation
import UIKit

enum GhostFailure: Error, Equatable, LocalizedError {
    case cameraDenied
    case cameraRestricted
    case noCamera
    case cameraUnavailable(String)
    case captureFailed(String)
    case referenceUnplayable
    case tooShort
    case notEnoughSpace
    case photosDenied
    case exportFailed(String)

    var errorDescription: String? {
        switch self {
        case .cameraDenied:
            "StepBack can't use the camera. Allow it in Settings to record yourself over this clip."
        case .cameraRestricted:
            "Camera use is restricted on this device, for example by Screen Time."
        case .noCamera:
            "This device has no front camera that StepBack can use."
        case .cameraUnavailable(let detail):
            "The camera couldn't start. \(detail)"
        case .captureFailed(let detail):
            "The recording couldn't be kept. \(detail)"
        case .referenceUnplayable:
            "This clip can't be played for recording."
        case .tooShort:
            "That recording was too short to keep."
        case .notEnoughSpace:
            "There isn't enough free space to record this clip. Free some up, or set a shorter A–B loop first."
        case .photosDenied:
            "StepBack can't add to Photos. Allow it in Settings, then tap Save again."
        case .exportFailed(let detail):
            "The video couldn't be exported. \(detail)"
        }
    }

    /// Whether the fix lives in the Settings app.
    var isFixedInSettings: Bool { self == .cameraDenied || self == .photosDenied }
}

/// A finished camera file. `firstFrame` is on the host clock.
struct GhostCapture: Equatable {
    let url: URL
    let firstFrame: CMTime
    let duration: CMTime
}

enum GhostCaptureEvent: Equatable {
    /// Another app, a call or the system took the camera.
    case interrupted
    case resumed
    case failed(String)
}

/// Where the picture of the user comes from: the front camera on a phone,
/// generated frames in the simulator, a stub in tests.
@MainActor
protocol GhostCaptureSource: AnyObject {
    /// Live, mirrored picture; aspect-fits whatever frame it is given.
    var previewView: UIView { get }
    var onEvent: ((GhostCaptureEvent) -> Void)? { get set }

    /// Asks for permission if needed and starts the live picture.
    /// Safe to call again after `suspend()`.
    func prepare() async throws
    /// Starts writing with the next frame that arrives.
    func startRecording(to url: URL) throws
    func stopRecording() async throws -> GhostCapture
    /// Drops the file being written, if any.
    func cancelRecording() async
    /// Turns the camera off until the next `prepare()`.
    func suspend()
}

@MainActor
enum GhostCaptureSourceFactory {
    static func make() -> GhostCaptureSource {
        #if targetEnvironment(simulator)
        GhostSimulatedSource()
        #else
        GhostCameraSource()
        #endif
    }
}

/// Writes frames stamped with host time to a movie whose first frame sits
/// at zero, remembering what host time that zero was.
///
/// Used instead of `AVCaptureMovieFileOutput`, which only reports when its
/// first frame was taken from iOS 18.2 on. Not thread safe: every call must
/// come from the queue that delivers the frames, `finish` excepted, which
/// must come after the last `append`.
final class GhostTakeWriter: @unchecked Sendable {

    private let writer: AVAssetWriter
    private let clockwiseDegrees: CGFloat
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var firstFrame: CMTime?
    private var lastFrame: CMTime?
    private var frameGap = CMTime(value: 1, timescale: 30)

    /// `clockwiseDegrees` is the turn that makes the raw frames upright. It
    /// is stored as the track's transform; pixels are written as delivered.
    init(url: URL, clockwiseDegrees: CGFloat) throws {
        writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        self.clockwiseDegrees = clockwiseDegrees
    }

    func append(_ buffer: CVPixelBuffer, hostTime: CMTime) {
        if input == nil { start(with: buffer, at: hostTime) }
        guard writer.status == .writing, let input, let adaptor, input.isReadyForMoreMediaData else { return }
        if let lastFrame, hostTime <= lastFrame { return }
        guard adaptor.append(buffer, withPresentationTime: hostTime) else { return }
        if let lastFrame { frameGap = CMTimeMinimum(hostTime - lastFrame, CMTime(value: 1, timescale: 15)) }
        if firstFrame == nil { firstFrame = hostTime }
        lastFrame = hostTime
    }

    func finish() async throws -> GhostCapture {
        guard let firstFrame, let lastFrame, writer.status == .writing else {
            let detail = writer.error?.localizedDescription ?? "No picture arrived from the camera."
            cancel()
            throw GhostFailure.captureFailed(detail)
        }
        input?.markAsFinished()
        writer.endSession(atSourceTime: lastFrame + frameGap)
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw GhostFailure.captureFailed(writer.error?.localizedDescription ?? "")
        }
        return GhostCapture(
            url: writer.outputURL,
            firstFrame: firstFrame,
            duration: lastFrame + frameGap - firstFrame
        )
    }

    func cancel() {
        if writer.status == .writing { writer.cancelWriting() }
        try? FileManager.default.removeItem(at: writer.outputURL)
    }

    private func start(with buffer: CVPixelBuffer, at hostTime: CMTime) {
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: width * height * 4]
        ])
        input.expectsMediaDataInRealTime = true
        input.transform = GhostGeometry.uprightTransform(
            size: CGSize(width: width, height: height),
            clockwiseDegrees: clockwiseDegrees
        )
        guard writer.canAdd(input) else { return }
        writer.add(input)
        adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        self.input = input
        guard writer.startWriting() else { return }
        writer.startSession(atSourceTime: hostTime)
    }
}
