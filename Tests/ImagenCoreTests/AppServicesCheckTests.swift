import Foundation
import XCTest
@testable import ImagenCore

/// A models folder whose files have no verified stamp (chosen in Settings, or from an earlier version) is checked
/// before its models count.
extension AppServicesTests {
    func testAnAdoptedModelsFolderIsCheckedBeforeItsModelsCount() async throws {
        let fixture = try makeFixture()
        let services = makeServices(fixture)
        let root = try folder("adopted-models")
        let other = ModelStore(root: root)
        for id in JobRunnerTests.variantIDs { try install(id, in: fixture, store: other, unchecked: true) }

        try services.setModelFolder(root)

        XCTAssertEqual(services.installed, [], "not counted before the check")
        XCTAssertTrue(services.isBusy, "the folder can't change again while it is checked")
        try await waitFor({ !services.studio.isRunning }, timeout: .seconds(10))
        XCTAssertEqual(services.studio.phase, .idle)
        XCTAssertEqual(services.installed.map(\.id), JobRunnerTests.variantIDs)
        XCTAssertFalse(services.isBusy)
    }

    func testLaunchChecksModelsFromAnEarlierVersion() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q4", in: fixture, unchecked: true)
        let services = makeServices(fixture)
        guard case .checking = services.studio.phase else { return XCTFail("got \(services.studio.phase)") }
        try await waitFor({ !services.studio.isRunning }, timeout: .seconds(10))
        XCTAssertEqual(services.installed.map(\.id), ["flux2-klein-4b-q4"])
    }

    func testLaunchWithCheckedModelsStartsNoCheck() throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q4", in: fixture)
        let services = makeServices(fixture)
        XCTAssertEqual(services.studio.phase, .idle)
        XCTAssertFalse(services.studio.isRunning)
    }

    /// A cancelled check leaves its models off, and the studio's banner offers to check them instead of a download.
    func testACancelledCheckLeavesTheModelOffUntilCheckModels() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-q8", in: fixture, unchecked: true)
        let services = makeServices(fixture, memory: 36 * (1 << 30))
        let eightBit = try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-q8"))
        services.studio.cancel()
        try await waitFor({ !services.isJobRunning }, timeout: .seconds(5))

        XCTAssertEqual(services.installed, [])
        XCTAssertEqual(services.studio.availability[.generate], .unavailable(.noModel(recommended: eightBit)))
        XCTAssertTrue(services.needsCheck(eightBit))
        XCTAssertFalse(services.needsCheck(try XCTUnwrap(fixture.catalog.variant(id: "flux2-klein-4b-bf16"))),
                       "a model that isn't there needs a download, not a check")

        services.checkModels()
        XCTAssertTrue(services.studio.isRunning)
        try await waitFor({ !services.isJobRunning }, timeout: .seconds(10))
        XCTAssertEqual(services.installed.map(\.id), [eightBit.id])
        XCTAssertFalse(services.needsCheck(eightBit))
        XCTAssertTrue(services.studio.isAvailable(.generate))
    }
}
