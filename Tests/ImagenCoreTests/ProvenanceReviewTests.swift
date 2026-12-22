import CoreGraphics
import CryptoKit
import Foundation
import XCTest
@testable import ImagenCore

/// Fixes from the reviews of the provenance work.
final class ProvenanceReviewTests: XCTestCase {
    private let key = SymmetricKey(data: Data(repeating: 3, count: 32))

    /// A stamp is exactly 64 lowercase hex digits; anything else is checked no further (but still a claim).
    func testOnlyAWellFormedStampIsDecoded() throws {
        let image = JobRunnerTests.solid(16, 16, red: 1, green: 0, blue: 0)
        let stamp = try XCTUnwrap(ProvenanceStamp.sign(image, key: key))
        XCTAssertTrue(ProvenanceStamp.isWellFormed(stamp))
        let plus = "+" + stamp.dropFirst(2).prefix(1) + stamp.dropFirst(3)
        for bad in [stamp.uppercased(), String(plus), stamp + "00", String(repeating: "a", count: 1_000_000), ""] {
            XCTAssertFalse(ProvenanceStamp.isWellFormed(bad))
            XCTAssertFalse(ProvenanceStamp.verify(image, stamp: bad, key: key))
        }
    }

    /// Two first uses at once: the one whose add finds the other's item reads it back.
    func testASecondFirstUseReadsTheKeyTheFirstMade() throws {
        let keychain = RacingKeychain()
        let store = KeychainProvenanceKeyStore(api: keychain.api)
        XCTAssertEqual(try store.key(), SymmetricKey(data: keychain.planted))
    }
}

/// Reports no item on the first read, then finds the other process's key when adding.
private final class RacingKeychain: @unchecked Sendable {
    let planted = Data(repeating: 5, count: 32)
    private let lock = NSLock()
    private var reads = 0

    var api: KeychainAPI {
        KeychainAPI(copy: { _ in
            self.lock.withLock {
                self.reads += 1
                return self.reads <= 2 ? (errSecItemNotFound, nil) : (errSecSuccess, self.planted)
            }
        }, add: { _ in errSecDuplicateItem }, update: { _, _ in errSecUnimplemented }, delete: { _ in errSecSuccess })
    }
}

extension JobRunnerUpscaleTests {
    /// Upscale never stamps an image it can't prove, whatever style comes with it.
    func testUpscaleWithAnUncensoredStyleStampsNothing() async throws {
        let fixture = try makeUpscaleFixture()
        try installUpscaler(in: fixture)
        let (runner, _) = makeRunner(fixture, provenanceKeys: InMemoryProvenanceKeyStore(key: Self.provenanceKey))
        let request = JobRequest(task: .upscale, style: .adultPhoto, prompt: "",
                                 source: JobRunnerTests.solid(300, 200, red: 0, green: 0, blue: 1), upscaleFactor: .x2)
        let url = try await runner.run(request) { _ in }.file
        XCTAssertNil(ImageExporter.metadata(at: url)[ProvenanceStamp.metadataKey])
    }
}

/// A key store that answers once, then fails (the Mac locked during the job).
private final class OnceKeyStore: ProvenanceKeyStore, @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    let stored: SymmetricKey
    init(_ key: SymmetricKey) { stored = key }
    func key() throws -> SymmetricKey {
        try lock.withLock {
            defer { used = true }
            if used { throw ProvenanceKeyError(status: errSecInteractionNotAllowed) }
            return stored
        }
    }
}

extension JobRunnerTests {
    /// The key is read once, when the job starts: a Mac that locks before the save still gets a stamped image.
    func testTheKeyIsReadWhenTheJobStarts() async throws {
        let fixture = try uncensoredFixture()
        let (runner, history) = makeRunner(fixture, provenanceKeys: OnceKeyStore(Self.provenanceKey))
        let url = try await runner.run(JobRequest(task: .create, style: .adultPhoto, prompt: "a woman on a beach")) { _ in }
        let stamp = try XCTUnwrap(ImageExporter.metadata(at: url)[ProvenanceStamp.metadataKey])
        XCTAssertTrue(ProvenanceStamp.verify(try ImageLoader.load(url), stamp: stamp, key: Self.provenanceKey))
        let items = await history.all()
        XCTAssertEqual(items.map(\.provenanceClaimed), [true], "the history knows it is Uncensored work")
    }

    /// An edit with a plain style of a claimed image is recorded as claimed (its thumbnail is blurred like one).
    func testAnEditOfAClaimedImageIsRecordedAsClaimed() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, history) = makeRunner(fixture)
        var request = JobRequest(task: .replace, style: .standard, prompt: "a boat",
                                 source: Self.solid(256, 256, red: 1, green: 1, blue: 1),
                                 strokes: [BrushStroke(points: [CGPoint(x: 128, y: 128)], radius: 40, erases: false)])
        request.sourceStamp = ""
        _ = try await runner.run(request) { _ in }
        request.sourceStamp = nil
        _ = try await runner.run(request) { _ in }
        let claimed = await history.all().map(\.provenanceClaimed)
        XCTAssertEqual(claimed.sorted { !$0 && $1 }, [false, true])
    }
}

@MainActor
final class ProvenanceStudioReviewTests: XCTestCase {
    private var images: ImageFixtures!

    override func setUpWithError() throws { images = try ImageFixtures() }
    override func tearDown() { images.remove() }

    func testAClaimedHistoryItemIsBlurred() {
        let state = StudioState(run: FakeJob().runner)
        var item = HistoryItem(file: images.folder.appendingPathComponent("a.png"), date: Date(), task: .replace,
                               style: .standard, prompt: "a boat", variantID: "", seed: 0, width: 64, height: 64)
        XCTAssertFalse(state.isBlurred(item))
        item.provenanceClaimed = true
        XCTAssertTrue(state.isBlurred(item))
    }

    /// Opening an Uncensored or claimed history item claims it, even when its file lost the stamp.
    func testOpeningAnUncensoredHistoryItemClaimsIt() async throws {
        let state = StudioState(run: FakeJob().runner)
        let file = try images.write(images.solid(width: 64, height: 64), as: .png, name: "plain.png")
        state.edit(HistoryItem(file: file, date: Date(), task: .create, style: .adultPhoto, prompt: "x", variantID: "",
                               seed: 0, width: 64, height: 64))
        try await waitFor { state.source != nil && !state.isOpening }
        XCTAssertEqual(state.sourceStamp, "")
        state.edit(HistoryItem(file: file, date: Date(), task: .create, style: .standard, prompt: "x", variantID: "",
                               seed: 0, width: 64, height: 64))
        try await waitFor { !state.isOpening && state.sourceStamp == nil }
    }

    /// With an Uncensored style chosen and no Z-Image installed, Replace's Style menu still works, to choose another.
    func testTheEditStyleMenuStaysUsableWithoutZImage() async throws {
        let state = StudioState(run: FakeJob().runner)
        state.setAdultContent(true)
        let url = try ImageExporter.savePNG(images.solid(width: 64, height: 64), to: images.folder, date: Date(),
                                            metadata: [ProvenanceStamp.metadataKey: String(repeating: "a", count: 64)])
        state.open(url)
        try await waitFor { state.source != nil }
        state.editTask = .replace
        state.style = .adultPhoto
        let flux = RoutingImageEngineTests.variant("f", engine: .flux2)
        state.setAvailability([.replace: .available(flux),
                               .adult: .unavailable(.noModel(recommended: RoutingImageEngineTests.variant("z", engine: .zImage)))])
        XCTAssertFalse(state.canEdit)
        XCTAssertTrue(state.canChooseEditStyle)
        state.setAvailability([.replace: .unavailable(.noModel(recommended: flux)),
                               .adult: .unavailable(.noModel(recommended: RoutingImageEngineTests.variant("z", engine: .zImage)))])
        XCTAssertFalse(state.canChooseEditStyle)
    }

    /// An Uncensored item opened while a job runs waits for it, and keeps its claim.
    func testAClaimWaitsWithItsFile() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.prompt = "a cat"
        state.generate()
        try await waitFor { fake.started }
        let file = try images.write(images.solid(width: 64, height: 64), as: .png, name: "plain.png")
        state.edit(HistoryItem(file: file, date: Date(), task: .create, style: .adultPhoto, prompt: "x", variantID: "",
                               seed: 0, width: 64, height: 64))
        fake.succeed(images.folder.appendingPathComponent("out.png"))
        try await waitFor { state.source != nil && !state.isOpening }
        XCTAssertEqual(state.sourceStamp, "")
    }
}
