@testable import StepBack
import SwiftData
import UIKit
import XCTest

/// Records what the store asked to have rebuilt, and answers with `result`.
actor RegeneratorSpy {
    private(set) var sources: [ThumbnailSource] = []
    private(set) var peak = 0
    private var active = 0
    private let result: Data?
    private let delay: Duration

    init(result: Data?, delay: Duration = .zero) {
        self.result = result
        self.delay = delay
    }

    func run(_ source: ThumbnailSource) async -> Data? {
        sources.append(source)
        active += 1
        peak = max(peak, active)
        try? await Task.sleep(for: delay)
        active -= 1
        return result
    }
}

/// A temporary thumbnail folder and an in-memory clip store.
@MainActor
class ThumbnailTestCase: XCTestCase {

    var directory: URL!
    var container: ModelContainer!
    var context: ModelContext { container.mainContext }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("stepback-thumbnails-\(UUID().uuidString)", isDirectory: true)
        container = try makeContainer()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        container = nil
    }

    func makeContainer(at url: URL? = nil) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV5.self)
        let configuration = url.map { ModelConfiguration(schema: schema, url: $0, cloudKitDatabase: .none) }
            ?? ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: configuration)
    }

    func makeStore(regenerator: RegeneratorSpy = RegeneratorSpy(result: nil)) -> ThumbnailStore {
        ThumbnailStore(directory: directory) { await regenerator.run($0) }
    }

    func jpeg(_ color: UIColor = .red, width: CGFloat = 40) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: 30), format: format).image {
            color.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: width, height: 30))
        }
        return try XCTUnwrap(image.jpegData(compressionQuality: 0.7))
    }

    @discardableResult
    func insertClip(_ title: String = "Clip", thumbnail: Data?) throws -> DanceClip {
        let clip = DanceClip(title: title, assetIdentifier: title, thumbnailData: thumbnail)
        context.insert(clip)
        try context.save()
        return clip
    }

    func fileExists(_ store: ThumbnailStore, _ clipID: UUID) -> Bool {
        FileManager.default.fileExists(atPath: store.fileURL(for: clipID).path)
    }
}
