import Foundation
import XCTest
@testable import ImagenCore

/// Settings → Adult content in the services: the switch is saved, Z-Image's row shows only while it is on, and turning
/// it off stops a Z-Image download and frees a kept Z-Image model.
extension AppServicesTests {
    /// The job fixture plus one Z-Image variant (`zimage`) with a file of its own.
    private func adultFixture() throws -> (Fixture, ModelVariant) {
        let fixture = try makeFixture()
        let data = DownloadFixtures.bytes(96, seed: 42)
        let component = DownloadFixtures.component("c-zimage", installPath: "models/zimage",
                                                   files: [DownloadFixtures.file("zimage.bin", content: data)])
        let adult = ModelVariant(id: "zimage", displayName: "Z-Image", quantization: .q4, licence: "Apache-2.0",
                                 licenceURL: URL(string: "https://example.com/LICENSE")!, componentIDs: ["c-zimage"],
                                 peaks: [], defaultSteps: 8, tasks: [.create], engine: .zImage, adult: true)
        let catalog = try ModelCatalog(components: fixture.catalog.components + [component],
                                       variants: fixture.catalog.variants + [adult])
        var contents = fixture.contents
        contents["zimage.bin"] = data
        return (Fixture(catalog: catalog, contents: contents, store: fixture.store, output: fixture.output,
                        historyFile: fixture.historyFile), adult)
    }

    /// Avoid is offered where the installed models make Z-Image Base (guidance) the pick, and kept current.
    func testAvoidFollowsTheInstalledGuidanceModel() throws {
        var (fixture, adult) = try adultFixture()
        var steered = adult
        steered.guidance = 4
        fixture.catalog = try ModelCatalog(components: fixture.catalog.components,
                                           variants: fixture.catalog.variants.map { $0.id == adult.id ? steered : $0 })
        try DownloadFixtures.install(try XCTUnwrap(fixture.catalog.components.first { $0.id == "c-zimage" }),
                                     contents: [try XCTUnwrap(fixture.contents["zimage.bin"])], in: fixture.store)
        let services = makeServices(fixture, memory: 64 << 30) { $0.adultContent = true }
        services.studio.style = .adultPhoto
        XCTAssertTrue(services.studio.avoidApplies)
    }

    func testTheSwitchIsSavedAndShowsZImagesRow() throws {
        let (fixture, adult) = try adultFixture()
        let services = makeServices(fixture)
        XCTAssertFalse(services.studio.adultContent)
        XCTAssertFalse(services.modelRows.contains { $0.id == adult.id })
        services.setAdultContent(true)
        XCTAssertTrue(services.settings.adultContent)
        XCTAssertTrue(services.studio.adultContent)
        XCTAssertTrue(services.modelRows.contains { $0.id == adult.id })
    }

    func testTurningOffCancelsZImageDownloadAndFreesIt() async throws {
        let (fixture, adult) = try adultFixture()
        StubProtocol.reset { _ in .stall(status: 200, data: Data()) }
        let engine = FakeEngine(held: adult.id, heldRoot: fixture.store.root)
        let services = makeServices(fixture, engine: engine) { $0.adultContent = true }
        XCTAssertTrue(services.studio.adultContent, "read at launch")
        try services.download(adult)
        for _ in 0..<500 where StubProtocol.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }

        services.setAdultContent(false)

        try await waitFor({ services.downloads.isEmpty }, timeout: .seconds(5))
        var releases = await engine.releases
        for _ in 0..<200 where releases == 0 {
            try await Task.sleep(for: .milliseconds(10))
            releases = await engine.releases
        }
        XCTAssertEqual(releases, 1, "Z-Image's kept model is freed")
        XCTAssertFalse(services.settings.adultContent)
        XCTAssertTrue(services.downloadFailures.isEmpty)
    }

    func testZImageDoesNotDownloadWhileTheSwitchIsOff() throws {
        let (fixture, adult) = try adultFixture()
        StubProtocol.reset { _ in .stall(status: 200, data: Data()) }
        let services = makeServices(fixture)
        try services.download(adult)
        XCTAssertNil(services.downloads[adult.id])
    }

    func testTurningOffKeepsAFluxModel() async throws {
        let (fixture, _) = try adultFixture()
        let engine = FakeEngine(held: "flux2-klein-4b-bf16", heldRoot: fixture.store.root)
        let services = makeServices(fixture, engine: engine) { $0.adultContent = true }
        services.setAdultContent(false)
        try await Task.sleep(for: .milliseconds(200))
        let releases = await engine.releases
        XCTAssertEqual(releases, 0)
    }
}
