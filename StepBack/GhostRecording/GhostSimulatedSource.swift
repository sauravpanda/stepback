#if targetEnvironment(simulator)
import AVFoundation
import UIKit

/// Stands in for the camera in the simulator: draws a moving figure and
/// feeds it through the same writer as the real camera, sideways like a
/// phone sensor delivers it. Launch with `-ghostSimulatedCamera <scenario>`
/// to act out a failure.
@MainActor
final class GhostSimulatedSource: GhostCaptureSource {

    enum Scenario: String {
        case normal, denied, noCamera, interrupted, failed
    }

    static let frameSize = CGSize(width: 540, height: 960)

    var onEvent: ((GhostCaptureEvent) -> Void)?
    let previewView = UIView()

    private let scenario: Scenario
    private var timer: Timer?
    private var writer: GhostTakeWriter?
    private var eventTask: Task<Void, Never>?

    init(scenario: Scenario? = nil) {
        self.scenario = scenario
            ?? UserDefaults.standard.string(forKey: "ghostSimulatedCamera").flatMap(Scenario.init(rawValue:))
            ?? .normal
        previewView.layer.contentsGravity = .resizeAspect
        // Mirrored like the front camera's preview layer.
        previewView.layer.transform = CATransform3DMakeScale(-1, 1, 1)
    }

    deinit { timer?.invalidate() }

    func prepare() async throws {
        switch scenario {
        case .denied: throw GhostFailure.cameraDenied
        case .noCamera: throw GhostFailure.noCamera
        default: break
        }
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func startRecording(to url: URL) throws {
        writer = try GhostTakeWriter(url: url, clockwiseDegrees: 90)
        let event: GhostCaptureEvent
        switch scenario {
        case .interrupted: event = .interrupted
        case .failed: event = .failed("Simulated camera failure.")
        default: return
        }
        eventTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.onEvent?(event)
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, event == .interrupted else { return }
            self?.onEvent?(.resumed)
        }
    }

    func stopRecording() async throws -> GhostCapture {
        guard let writer else { throw GhostFailure.captureFailed("Nothing was being recorded.") }
        self.writer = nil
        return try await writer.finish()
    }

    func cancelRecording() async {
        eventTask?.cancel()
        writer?.cancel()
        writer = nil
    }

    func suspend() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Frames

    private func tick() {
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        let upright = Self.image(at: now.seconds)
        previewView.layer.contents = upright.cgImage
        if let writer, let buffer = Self.sensorBuffer(from: upright) {
            writer.append(buffer, hostTime: now)
        }
    }

    /// A stick figure stepping side to side once a second. "L" marks the
    /// left of the unmirrored picture, so mirroring is visible.
    private static func image(at seconds: Double) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: frameSize, format: format).image { context in
            UIColor(red: 0.05, green: 0.25, blue: 0.35, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: frameSize))
            let centre = frameSize.width / 2 + CGFloat(sin(seconds * 2 * .pi)) * 120
            UIColor.systemYellow.setFill()
            UIBezierPath(ovalIn: CGRect(x: centre - 50, y: 220, width: 100, height: 100)).fill()
            context.fill(CGRect(x: centre - 45, y: 330, width: 90, height: 260))
            context.fill(CGRect(x: centre - 45, y: 590, width: 35, height: 250))
            context.fill(CGRect(x: centre + 10, y: 590, width: 35, height: 250))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 90), .foregroundColor: UIColor.white
            ]
            ("L" as NSString).draw(at: CGPoint(x: 24, y: 24), withAttributes: attributes)
        }
    }

    /// Lays the upright picture on its side, undoing the 90° turn the
    /// writer records in the track.
    private static func sensorBuffer(from image: UIImage) -> CVPixelBuffer? {
        let size = CGSize(width: frameSize.height, height: frameSize.width)
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(
            nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA,
            [kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary] as CFDictionary, &buffer
        )
        guard let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer),
            width: Int(size.width), height: Int(size.height),
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        ) else { return nil }
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        context.concatenate(GhostGeometry.uprightTransform(size: size, clockwiseDegrees: 90).inverted())
        UIGraphicsPushContext(context)
        image.draw(at: .zero)
        UIGraphicsPopContext()
        return buffer
    }
}
#endif
