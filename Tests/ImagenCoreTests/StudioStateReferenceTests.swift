import CoreGraphics
import Foundation
import UniformTypeIdentifiers
import XCTest
import os
@testable import ImagenCore

/// Reference images in Generate Image: up to three, numbered in order, loaded as untrusted files, sent with the job and
/// restored by "Use again".
@MainActor
final class StudioStateReferenceTests: XCTestCase {
    private var images: ImageFixtures!
    private let output = URL(fileURLWithPath: "/tmp/imagen-tests/2026-12-21 14.05.00.png")

    override func setUpWithError() throws {
        images = try ImageFixtures()
    }

    override func tearDown() {
        images.remove()
    }

    private func png(_ name: String, width: Int = 64, height: Int = 48) throws -> URL {
        try images.write(images.solid(width: width, height: height), as: .png, name: name)
    }

    private func added(_ state: StudioState, _ urls: [URL]) async throws {
        state.addReferences(urls)
        try await waitFor { !state.isAddingReferences }
    }

    func testReferencesAreAddedInOrderUpToThree() async throws {
        let state = StudioState(run: FakeJob().runner)
        XCTAssertTrue(state.canAddReferences)
        try await added(state, [try png("a.png"), try png("b.png")])
        XCTAssertEqual(state.references.map(\.name), ["a.png", "b.png"])
        XCTAssertNil(state.referenceMessage)

        try await added(state, [try png("c.png"), try png("d.png")])
        XCTAssertEqual(state.references.map(\.name), ["a.png", "b.png", "c.png"])
        XCTAssertEqual(state.referenceMessage, "Use up to 3 images. Remove one to add another.")
        XCTAssertFalse(state.canAddReferences)
    }

    func testRemovingAndReorderingReferences() async throws {
        let state = StudioState(run: FakeJob().runner)
        try await added(state, [try png("a.png"), try png("b.png"), try png("c.png")])
        let ids = state.references.map(\.id)

        state.moveReference(ids[0], by: 1)
        XCTAssertEqual(state.references.map(\.name), ["b.png", "a.png", "c.png"])
        state.moveReference(ids[2], by: -2)
        XCTAssertEqual(state.references.map(\.name), ["c.png", "b.png", "a.png"])
        state.moveReference(ids[2], by: -1)
        XCTAssertEqual(state.references.map(\.name), ["c.png", "b.png", "a.png"], "the first can't move further left")
        state.moveReference(ids[0], before: ids[2])
        XCTAssertEqual(state.references.map(\.name), ["a.png", "c.png", "b.png"])
        state.moveReference(ids[0], before: nil)
        XCTAssertEqual(state.references.map(\.name), ["c.png", "b.png", "a.png"], "nil moves it to the end")

        state.removeReference(ids[1])
        XCTAssertEqual(state.references.map(\.name), ["c.png", "a.png"])
        XCTAssertTrue(state.canAddReferences)
    }

    func testFilesThatArentImagesAreIgnored() async throws {
        let text = images.folder.appendingPathComponent("notes.txt")
        try Data("hello".utf8).write(to: text)
        let lock = OSAllocatedUnfairLock<[String]>(initialState: [])
        let state = StudioState(run: FakeJob().runner, loadImage: { url in
            lock.withLock { $0.append(url.lastPathComponent) }
            return try ImageLoader.load(url)
        })
        try await added(state, [text, try png("a.png")])
        XCTAssertEqual(state.references.map(\.name), ["a.png"])
        XCTAssertNil(state.referenceMessage, "a dropped file that isn't an image is skipped quietly")
        XCTAssertEqual(lock.withLock { $0 }, ["a.png"], "only image files are opened")
        XCTAssertFalse(StudioState.isImageFile(text))
        XCTAssertTrue(StudioState.isImageFile(try png("b.png")))
    }

    func testAnImageThatCantBeOpenedSaysWhy() async throws {
        let broken = images.folder.appendingPathComponent("broken.png")
        try Data("not a png".utf8).write(to: broken)
        let state = StudioState(run: FakeJob().runner)
        try await added(state, [broken])
        XCTAssertEqual(state.references.count, 0)
        XCTAssertEqual(state.referenceMessage, "broken.png: This file isn't an image imagen can open.")
    }

    func testGenerateSendsTheReferencesInOrder() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        try await added(state, [try png("a.png", width: 64), try png("b.png", width: 96)])
        state.moveReference(state.references[1].id, by: -1)
        state.prompt = "the dog from image 1 on the sofa from image 2"
        state.generate()
        try await waitFor { fake.started }
        XCTAssertEqual(fake.requests.first?.references.map(\.width), [96, 64])

        // Changing the list while the job runs changes nothing for it.
        state.removeReference(state.references[0].id)
        XCTAssertEqual(fake.requests.first?.references.count, 2)
        fake.succeed(output)
        try await waitFor { !state.isRunning }
    }

    func testReferencesStayOutOfEdits() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        try await added(state, [try png("a.png")])
        state.open(try png("photo.png", width: 300, height: 200))
        try await waitFor { state.source != nil }
        state.editTask = .instruct
        state.editPrompt = "make it night"
        state.edit()
        try await waitFor { fake.started }
        XCTAssertEqual(fake.requests.first?.references.count, 0)
        XCTAssertFalse(state.showsReferences, "references are a Generate Image thing")
        state.mode = .create
        XCTAssertTrue(state.showsReferences)
        fake.fail(JobError.cancelled)
    }

    func testUseAgainRestoresTheStylePromptAndReferencesThroughTheLoader() async throws {
        let first = try png("item-1.png", width: 80)
        let second = try png("item-2.png", width: 40)
        let lock = OSAllocatedUnfairLock<[URL]>(initialState: [])
        let folder = images.folder
        let state = StudioState(run: FakeJob().runner, loadImage: { url in
            lock.withLock { $0.append(url) }
            return try ImageLoader.load(url)
        }, referenceURL: { name in
            name.contains("/") ? nil : folder.appendingPathComponent(name)
        })
        let item = HistoryItem(file: output, date: Date(), task: .create, style: .mangaAnime,
                               prompt: "a manga character, clean line art", variantID: "flux2-klein-4b-q8", seed: 1,
                               width: 768, height: 1024, references: ["item-2.png", "../escape.png", "item-1.png"],
                               originalPrompt: "the woman from image 1 as a manga character")
        state.mode = .edit

        state.useAgain(item)
        try await waitFor { !state.isAddingReferences }

        XCTAssertEqual(state.mode, .create)
        XCTAssertEqual(state.style, .mangaAnime)
        XCTAssertEqual(state.aspect, .portrait)
        XCTAssertEqual(state.prompt, "a manga character, clean line art")
        XCTAssertEqual(state.references.map(\.image.width), [40, 80], "in the item's order; a bad name is skipped")
        XCTAssertEqual(state.referenceMessage, "Some of this image's reference images are no longer there.")
        XCTAssertEqual(lock.withLock { $0 }, [second, first], "copies are opened with the untrusted-file loader")
        XCTAssertTrue(state.canUndoImprove, "the improved prompt can go back to the user's own")
        state.undoImprove()
        XCTAssertEqual(state.prompt, "the woman from image 1 as a manga character")
    }

    func testUseAgainWaitsForTheRunningJob() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        state.prompt = "a cat"
        state.generate()
        try await waitFor { fake.started }
        state.useAgain(HistoryItem(file: output, date: Date(), task: .create, style: .cartoon, prompt: "a dog",
                                   variantID: "", seed: 0, width: 1024, height: 768))
        XCTAssertEqual(state.prompt, "a cat")
        XCTAssertEqual(state.aspect, .square)
        fake.succeed(output)
        try await waitFor { !state.isRunning }
    }

    func testUseAgainSaysWhenACopyIsMissing() async throws {
        let folder = images.folder
        let state = StudioState(run: FakeJob().runner, referenceURL: { folder.appendingPathComponent($0) })
        state.useAgain(HistoryItem(file: output, date: Date(), task: .create, style: .standard, prompt: "a cat",
                                   variantID: "", seed: 0, width: 1024, height: 1024, references: ["gone.png"]))
        try await waitFor { !state.isAddingReferences }
        XCTAssertEqual(state.references.count, 0)
        XCTAssertEqual(state.referenceMessage, "Some of this image's reference images are no longer there.")
    }

    func testUseAgainWithoutReferencesClearsTheCurrentOnes() async throws {
        let state = StudioState(run: FakeJob().runner)
        try await added(state, [try png("a.png")])
        state.useAgain(HistoryItem(file: output, date: Date(), task: .create, style: .standard, prompt: "a cat",
                                   variantID: "", seed: 0, width: 1024, height: 1024))
        try await waitFor { !state.isAddingReferences }
        XCTAssertEqual(state.references.count, 0)
        XCTAssertEqual(state.prompt, "a cat")
        XCTAssertFalse(state.canUndoImprove)
    }

    func testAReferenceRefusalShowsItsMessage() async throws {
        let fake = FakeJob()
        let state = StudioState(run: fake.runner)
        try await added(state, [try png("a.png")])
        state.prompt = "the person in image 1"
        state.generate()
        try await waitFor { fake.started }
        fake.fail(JobError.contentRefused(.sexualContentWithPerson))
        try await waitFor { !state.isRunning }
        XCTAssertEqual(state.phase, .failed(ContentLimits.Reason.sexualContentWithPerson.message))
    }
}
