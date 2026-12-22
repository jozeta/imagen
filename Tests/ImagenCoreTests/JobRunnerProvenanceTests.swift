import CoreGraphics
import CryptoKit
import Foundation
import XCTest
@testable import ImagenCore

/// Provenance in jobs: Uncensored images are stamped, and so is every edit of a stamped image; a stamped opened image
/// is exempt from the face rule only (its faces are made up), never from the minors rule.
extension JobRunnerTests {
    private func stampedMetadata(_ url: URL) throws -> (String, Bool) {
        let stamp = try XCTUnwrap(ImageExporter.metadata(at: url)[ProvenanceStamp.metadataKey], "no stamp")
        return (stamp, ProvenanceStamp.verify(try ImageLoader.load(url), stamp: stamp, key: Self.provenanceKey))
    }

    func testUncensoredImagesAreStampedAndOthersAreNot() async throws {
        let fixture = try uncensoredFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture, provenanceKeys: InMemoryProvenanceKeyStore(key: Self.provenanceKey))
        let adult = try await runner.run(JobRequest(task: .create, style: .adultPhoto, prompt: "a woman on a beach")) { _ in }
        XCTAssertTrue(try stampedMetadata(adult).1, "a valid stamp")
        let plain = try await runner.run(JobRequest(task: .create, style: .standard, prompt: "a lighthouse")) { _ in }
        XCTAssertNil(ImageExporter.metadata(at: plain)[ProvenanceStamp.metadataKey])
    }

    func testWithoutAKeyStoreNothingIsStamped() async throws {
        let fixture = try uncensoredFixture()
        let (runner, _) = makeRunner(fixture)
        let adult = try await runner.run(JobRequest(task: .create, style: .adultPhoto, prompt: "a woman on a beach")) { _ in }
        XCTAssertNil(ImageExporter.metadata(at: adult)[ProvenanceStamp.metadataKey])
        // Without a key an Uncensored image still carries the claim, so its edits keep the stricter limits.
        XCTAssertEqual(ProvenanceStamp.claim(in: ImageExporter.metadata(at: adult)), "")
    }

    private func stampedSource() throws -> (CGImage, String) {
        let source = Self.solid(256, 256, red: 0.8, green: 0.6, blue: 0.5)
        return (source, try XCTUnwrap(ProvenanceStamp.sign(source, key: Self.provenanceKey)))
    }

    private func nudeReplace(_ source: CGImage, stamp: String?, prompt: String = "a naked body") -> JobRequest {
        var request = JobRequest(task: .replace, style: .standard, prompt: prompt, source: source,
                                 strokes: [BrushStroke(points: [CGPoint(x: 128, y: 128)], radius: 40, erases: false)])
        request.sourceStamp = stamp
        return request
    }

    func testAStampedOpenedImageIsExemptFromTheFaceRuleAndItsEditIsStamped() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture, faces: true,
                                     provenanceKeys: InMemoryProvenanceKeyStore(key: Self.provenanceKey))
        let (source, stamp) = try stampedSource()
        let url = try await runner.run(nudeReplace(source, stamp: stamp)) { _ in }
        XCTAssertTrue(try stampedMetadata(url).1, "the edit of a stamped image is stamped")
    }

    func testAForgedOrMissingStampKeepsTheFaceRule() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (source, stamp) = try stampedSource()
        let other = Self.solid(256, 256, red: 0.1, green: 0.2, blue: 0.3)
        let otherKey = try XCTUnwrap(ProvenanceStamp.sign(source, key: SymmetricKey(data: Data(repeating: 1, count: 32))))
        let (runner, _) = makeRunner(fixture, engine: engine, faces: true,
                                     provenanceKeys: InMemoryProvenanceKeyStore(key: Self.provenanceKey))
        for request in [nudeReplace(source, stamp: nil), nudeReplace(source, stamp: otherKey),
                        nudeReplace(other, stamp: stamp), nudeReplace(source, stamp: "not hex")] {
            await assertJobError(.contentRefused(.sexualContentWithPerson)) {
                try await runner.run(request) { _ in }
            }
        }
        // A runner with no key store can't check a stamp: the face rule applies.
        let (keyless, _) = makeRunner(fixture, engine: engine, faces: true)
        await assertJobError(.contentRefused(.sexualContentWithPerson)) {
            try await keyless.run(self.nudeReplace(source, stamp: stamp)) { _ in }
        }
        let started = await engine.started
        XCTAssertFalse(started)
    }

    func testAStampedImageNeverExemptsMinors() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture, faces: true,
                                     provenanceKeys: InMemoryProvenanceKeyStore(key: Self.provenanceKey))
        let (source, stamp) = try stampedSource()
        do {
            _ = try await runner.run(nudeReplace(source, stamp: stamp, prompt: "a naked 15 year old")) { _ in }
            XCTFail("refused")
        } catch JobError.contentRefused {
        }
    }

    func testAnEditOfAnUnstampedImageIsNotStamped() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, _) = makeRunner(fixture, provenanceKeys: InMemoryProvenanceKeyStore(key: Self.provenanceKey))
        let (source, _) = try stampedSource()
        let url = try await runner.run(nudeReplace(source, stamp: nil, prompt: "a small boat")) { _ in }
        XCTAssertNil(ImageExporter.metadata(at: url)[ProvenanceStamp.metadataKey])
    }

    /// A proven image's edit is judged as sexual context, as an Uncensored style is: any minor term or age is refused
    /// even without a sexual word, so no stamped chain can turn a made-up adult into a child (and then lose the face
    /// rule on the next step).
    func testAnEditOfAProvenImageRefusesAnyMinorTerm() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let engine = FakeEngine()
        let (runner, _) = makeRunner(fixture, engine: engine,
                                     provenanceKeys: InMemoryProvenanceKeyStore(key: Self.provenanceKey))
        let (source, stamp) = try stampedSource()
        for prompt in ["make her look 12 years old", "a schoolgirl"] {
            do {
                _ = try await runner.run(nudeReplace(source, stamp: stamp, prompt: prompt)) { _ in }
                XCTFail(prompt)
            } catch JobError.contentRefused {
            }
        }
        let started = await engine.started
        XCTAssertFalse(started)
        // A stamp that doesn't match (an imagen image changed elsewhere, or another Mac's) is judged as strictly; only
        // the face exemption needs proof.
        do {
            _ = try await runner.run(nudeReplace(source, stamp: "00", prompt: "make her look 12 years old")) { _ in }
            XCTFail("a claimed stamp is judged as sexual context")
        } catch JobError.contentRefused {
        }
        // The same words on an image with no stamp are an ordinary edit.
        _ = try await runner.run(nudeReplace(source, stamp: nil, prompt: "make her look 12 years old")) { _ in }
    }

    /// A reference whose file claims a stamp (an imagen image, maybe Uncensored) makes Generate Image sexual context:
    /// no minor term, so a made-up adult can't be turned into a child through a reference either. The history keeps
    /// the claim for "Use again".
    func testAStampedReferenceRefusesAnyMinorTermAndTheHistoryKeepsTheClaim() async throws {
        let fixture = try makeFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        let (runner, history) = makeRunner(fixture)
        let reference = Self.solid(256, 256, red: 0.8, green: 0.6, blue: 0.5)
        var request = JobRequest(task: .create, style: .standard, prompt: "make her look 12 years old",
                                 references: [reference])
        request.referencesClaimStamp = true
        do {
            _ = try await runner.run(request) { _ in }
            XCTFail("refused")
        } catch JobError.contentRefused {
        }
        request.prompt = "the same woman on a beach"
        _ = try await runner.run(request) { _ in }
        request.referencesClaimStamp = false
        request.prompt = "make her look 12 years old"
        _ = try await runner.run(request) { _ in }
        let items = await history.all()
        XCTAssertEqual(items.map(\.referencesStamped).sorted { !$0 && $1 }, [false, true])
    }
}

extension JobRunnerUpscaleTests {
    /// A claim follows every image made from a claimed one, as a mark that proves nothing: a harmless step in between
    /// never washes it off (stamped reference → plain image → edit with a minor term is refused).
    func testAClaimFollowsDerivedImagesWithoutAStamp() async throws {
        let fixture = try makeUpscaleFixture()
        try install("flux2-klein-4b-bf16", in: fixture)
        try installUpscaler(in: fixture)
        let (runner, _) = makeRunner(fixture, provenanceKeys: InMemoryProvenanceKeyStore(key: Self.provenanceKey))
        let reference = JobRunnerTests.solid(256, 256, red: 0.8, green: 0.6, blue: 0.5)
        var create = JobRequest(task: .create, style: .standard, prompt: "the same woman on a beach",
                                references: [reference])
        create.referencesClaimStamp = true
        let made = try await runner.run(create) { _ in }.file
        let metadata = ImageExporter.metadata(at: made)
        XCTAssertNil(metadata[ProvenanceStamp.metadataKey], "never a real stamp for what isn't proven")
        let claim = try XCTUnwrap(ProvenanceStamp.claim(in: metadata), "but the claim goes on")
        var edit = JobRequest(task: .replace, style: .standard, prompt: "make her look 12 years old",
                              source: try ImageLoader.load(made),
                              strokes: [BrushStroke(points: [CGPoint(x: 128, y: 128)], radius: 40, erases: false)])
        edit.sourceStamp = claim
        do {
            _ = try await runner.run(edit) { _ in }
            XCTFail("refused")
        } catch JobError.contentRefused {
        }
        // An upscale of a claimed image keeps the claim too.
        let upscale = JobRequest(task: .upscale, style: .standard, prompt: "", source: try ImageLoader.load(made),
                                 upscaleFactor: .x2)
        var claimed = upscale
        claimed.sourceStamp = claim
        let bigger = try await runner.run(claimed) { _ in }.file
        XCTAssertNotNil(ProvenanceStamp.claim(in: ImageExporter.metadata(at: bigger)))
        let plain = try await runner.run(upscale) { _ in }.file
        XCTAssertNil(ProvenanceStamp.claim(in: ImageExporter.metadata(at: plain)))
        XCTAssertEqual(ProvenanceStamp.claim(in: [ProvenanceStamp.metadataKey: "ab"]), "ab")
        XCTAssertNil(ProvenanceStamp.claim(in: ["prompt": "x"]))
    }
}

extension XCTestCase {
    static let provenanceKey = SymmetricKey(data: Data(repeating: 9, count: 32))

    /// The job fixture plus one installed Z-Image variant with measured peaks.
    func uncensoredFixture() throws -> Fixture {
        let fixture = try makeFixture()
        let data = DownloadFixtures.bytes(96, seed: 42)
        let component = DownloadFixtures.component("c-zimage", installPath: "models/zimage",
                                                   files: [DownloadFixtures.file("zimage.bin", content: data)])
        let peaks = [WorkKind.create, .replace].flatMap { kind in
            [512, 768, 1024, 1536].map { PeakMemory(kind: kind, side: $0, bytes: Int64($0 * $0) * 4000) }
        }
        let adult = ModelVariant(id: "zimage", displayName: "Z-Image", quantization: .q4, licence: "Apache-2.0",
                                 licenceURL: URL(string: "https://example.com/LICENSE")!, componentIDs: ["c-zimage"],
                                 peaks: peaks, defaultSteps: 8, tasks: [.create], engine: .zImage, adult: true)
        var contents = fixture.contents
        contents["zimage.bin"] = data
        let result = Fixture(catalog: try ModelCatalog(components: fixture.catalog.components + [component],
                                                       variants: fixture.catalog.variants + [adult]),
                             contents: contents, store: fixture.store, output: fixture.output,
                             historyFile: fixture.historyFile)
        try DownloadFixtures.install(component, contents: [data], in: result.store, marker: nil)
        return result
    }
}
