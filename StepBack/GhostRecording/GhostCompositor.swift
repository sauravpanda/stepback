import AVFoundation
import CoreImage

/// Everything the compositor needs for one frame of the blend.
final class GhostInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {

    struct Layer: Equatable {
        let trackID: CMPersistentTrackID
        let naturalSize: CGSize
        let placement: CGAffineTransform
    }

    let timeRange: CMTimeRange
    let reference: Layer
    let ghost: Layer
    let opacity: Double

    let enablePostProcessing = false
    let containsTweening = true
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    var requiredSourceTrackIDs: [NSValue]? {
        [NSNumber(value: reference.trackID), NSNumber(value: ghost.trackID)]
    }

    init(timeRange: CMTimeRange, reference: Layer, ghost: Layer, opacity: Double) {
        self.timeRange = timeRange
        self.reference = reference
        self.ghost = ghost
        self.opacity = opacity
    }
}

/// Draws the camera recording over the reference at the instruction's
/// opacity. The same class drives the review preview and the export, so
/// what the user approves is what gets saved.
final class GhostCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {

    private static let bufferAttributes: [String: any Sendable] = [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferMetalCompatibilityKey as String: true
    ]

    let sourcePixelBufferAttributes: [String: any Sendable]? = bufferAttributes
    // swiftlint:disable:next identifier_name
    let requiredPixelBufferAttributesForRenderContext: [String: any Sendable] = bufferAttributes

    private let queue = DispatchQueue(label: "com.sauravpanda.stepback.ghost.compositor")
    /// No working colour space: the blend happens on the encoded values,
    /// which is also how the live camera layer is blended on screen.
    private let context = CIContext(options: [
        .workingColorSpace: NSNull(),
        .outputColorSpace: NSNull(),
        .cacheIntermediates: false
    ])

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async { [context] in
            guard let instruction = request.videoCompositionInstruction as? GhostInstruction,
                  let output = request.renderContext.newPixelBuffer() else {
                request.finish(with: GhostFailure.exportFailed("A frame couldn't be drawn."))
                return
            }
            let canvas = request.renderContext.size
            let bounds = CGRect(origin: .zero, size: canvas)
            var image = CIImage(color: .black).cropped(to: bounds)
            if let frame = request.sourceFrame(byTrackID: instruction.reference.trackID) {
                image = Self.placed(frame, layer: instruction.reference, canvas: canvas)
                    .composited(over: image)
            }
            // The camera can drop frames, so a missing ghost isn't an error.
            if let frame = request.sourceFrame(byTrackID: instruction.ghost.trackID) {
                image = Self.placed(frame, layer: instruction.ghost, canvas: canvas)
                    .applyingFilter("CIColorMatrix", parameters: [
                        "inputAVector": CIVector(x: 0, y: 0, z: 0, w: instruction.opacity)
                    ])
                    .composited(over: image)
            }
            context.render(image.cropped(to: bounds), to: output, bounds: bounds, colorSpace: nil)
            request.finish(withComposedVideoFrame: output)
        }
    }

    private static func placed(
        _ buffer: CVPixelBuffer,
        layer: GhostInstruction.Layer,
        canvas: CGSize
    ) -> CIImage {
        let source = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
        return CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
            .transformed(by: GhostGeometry.coreImageTransform(
                layer.placement,
                source: source,
                naturalSize: layer.naturalSize,
                canvas: canvas
            ))
    }
}
