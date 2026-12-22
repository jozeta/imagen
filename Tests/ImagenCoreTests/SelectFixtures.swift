import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

/// Stands in for the Core ML segmenter: records each warm-up and click, returns `result` (or throws, or waits until
/// cancelled, or waits for `gate`).
actor FakeSegmentEngine: SegmentEngine {
    private let result: RegionMask?
    private let failure: Error?
    private let waitForCancel: Bool
    private let gate: Gate?
    private(set) var prepared: [SegmentImage] = []
    private(set) var requests: [SegmentRequest] = []
    private(set) var releases = 0
    private var inFlight = 0
    private var idleWaiters: [CheckedContinuation<Void, Never>] = []

    init(result: RegionMask? = nil, failure: Error? = nil, waitForCancel: Bool = false, gate: Gate? = nil) {
        self.result = result
        self.failure = failure
        self.waitForCancel = waitForCancel
        self.gate = gate
    }

    var calls: Int { prepared.count + requests.count }

    func prepare(_ image: SegmentImage) async throws {
        prepared.append(image)
        begin()
        defer { end() }
        await gate?.wait()
        if let failure { throw failure }
    }

    func segment(_ request: SegmentRequest) async throws -> RegionMask? {
        requests.append(request)
        begin()
        defer { end() }
        await gate?.wait()
        if let failure { throw failure }
        if waitForCancel {
            try await Task.sleep(for: .seconds(30))
            throw FakeEngineError.boom
        }
        return result
    }

    func releaseMemory() async {
        releases += 1
    }

    /// Returns once no warm-up or click is in progress (the real host: after every call ahead of it).
    func waitUntilIdle() async {
        if inFlight > 0 { await withCheckedContinuation { idleWaiters.append($0) } }
    }

    private func begin() { inFlight += 1 }

    private func end() {
        inFlight -= 1
        guard inFlight == 0 else { return }
        idleWaiters.forEach { $0.resume() }
        idleWaiters = []
    }
}

/// The job fixture with the other engines' models beside FLUX.
extension XCTestCase {
    static let fixtureSAMID = "sam2-1-tiny"
    static let fixtureUpscalerID = "realesrgan-x4plus"

    /// The FLUX fixture plus an upscaler (`c-up`) and SAM (`c-sam`, its click peak `selectPeak` at side 0), each with
    /// a component of its own.
    func makeSelectFixture(selectPeak: Int64 = 512 << 20, upscalePeak: Int64 = 1 << 30) throws -> Fixture {
        let flux = try makeFixture()
        let upData = DownloadFixtures.bytes(80, seed: 9), samData = DownloadFixtures.bytes(96, seed: 11)
        var upComponent = DownloadFixtures.component("c-up", installPath: "upscalers/up",
                                                     files: [DownloadFixtures.file("up.bin", content: upData)])
        upComponent.role = .upscaler
        var samComponent = DownloadFixtures.component(
            "c-sam", installPath: "segmenters/sam",
            files: [DownloadFixtures.file("S.mlpackage/Data/weight.bin", content: samData)])
        samComponent.role = .segmenter
        let licence = URL(string: "https://example.com/LICENSE")!
        let upscaler = ModelVariant(id: Self.fixtureUpscalerID, displayName: "Real-ESRGAN x4plus", quantization: .fp16,
                                    licence: "BSD-3-Clause", licenceURL: licence, componentIDs: ["c-up"],
                                    peaks: [PeakMemory(kind: .upscale, side: 0, bytes: upscalePeak)], defaultSteps: 1,
                                    tasks: [.upscale], engine: .coreMLUpscaler)
        let sam = ModelVariant(id: Self.fixtureSAMID, displayName: "SAM 2.1 Tiny", quantization: .fp16, licence: "Apache-2.0",
                               licenceURL: licence, componentIDs: ["c-sam"],
                               peaks: [PeakMemory(kind: .select, side: 0, bytes: selectPeak)], defaultSteps: 1,
                               tasks: [.select], engine: .coreMLSegmenter)
        var contents = flux.contents
        contents["up.bin"] = upData
        contents["S.mlpackage/Data/weight.bin"] = samData
        return Fixture(catalog: try ModelCatalog(components: flux.catalog.components + [upComponent, samComponent],
                                                 variants: flux.catalog.variants + [upscaler, sam]),
                       contents: contents, store: flux.store, output: flux.output, historyFile: flux.historyFile)
    }

    /// Installs a non-FLUX component of the select fixture (`c-up`, `c-sam`).
    func installComponent(_ id: String, in fixture: Fixture, unchecked: Bool = false, content: Data? = nil) throws {
        let component = try XCTUnwrap(fixture.catalog.components.first { $0.id == id })
        try DownloadFixtures.install(component, contents: [content ?? fixture.contents[component.files[0].path]!],
                                     in: fixture.store, marker: unchecked ? component.revision : nil)
    }
}
