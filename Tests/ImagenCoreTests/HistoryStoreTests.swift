import CoreGraphics
import Foundation
import XCTest
@testable import ImagenCore

final class HistoryStoreTests: XCTestCase {
    fileprivate func item(_ seconds: TimeInterval, prompt: String = "a cat") -> HistoryItem {
        HistoryItem(id: UUID(), file: URL(fileURLWithPath: "/tmp/imagen-\(seconds).png"),
                    date: Date(timeIntervalSince1970: 1_800_000_000 + seconds), task: .create, style: .standard,
                    prompt: prompt, variantID: "flux2-klein-4b-bf16", seed: 42, width: 1024, height: 1024)
    }

    fileprivate func historyFile() throws -> URL {
        try DownloadFixtures.temporaryRoot(self).appendingPathComponent("history.json")
    }

    func testStartsEmptyWithoutAFile() async throws {
        let store = HistoryStore(file: try historyFile())
        let all = await store.all()
        XCTAssertEqual(all, [])
    }

    func testNewestFirst() async throws {
        let store = HistoryStore(file: try historyFile())
        let old = item(1), new = item(2), middle = item(1.5)
        try await store.add(old)
        try await store.add(new)
        try await store.add(middle)
        let all = await store.all()
        XCTAssertEqual(all.map(\.id), [new.id, middle.id, old.id])
    }

    func testKeepsTheNewest500() async throws {
        let store = HistoryStore(file: try historyFile())
        let items = (0..<505).map { item(TimeInterval($0)) }
        for entry in items { try await store.add(entry) }
        let all = await store.all()
        XCTAssertEqual(all.count, 500)
        XCTAssertEqual(all.first?.id, items.last?.id)
        XCTAssertEqual(all.last?.id, items[5].id)
    }

    func testSurvivesReloadFromDisk() async throws {
        let file = try historyFile()
        let first = item(1), second = item(2, prompt: "a dog")
        do {
            let store = HistoryStore(file: file)
            try await store.add(first)
            try await store.add(second)
        }
        let reloaded = HistoryStore(file: file)
        let all = await reloaded.all()
        XCTAssertEqual(all, [second, first])
    }

    func testRemoveByID() async throws {
        let file = try historyFile()
        let store = HistoryStore(file: file)
        let keep = item(1), drop = item(2)
        try await store.add(keep)
        try await store.add(drop)
        try await store.remove(id: drop.id)
        let all = await store.all()
        XCTAssertEqual(all, [keep])
        let reloaded = await HistoryStore(file: file).all()
        XCTAssertEqual(reloaded, [keep])
        try await store.remove(id: UUID()) // an unknown id is not an error
    }

    func testCorruptFileIsMovedAsideAndHistoryStartsEmpty() async throws {
        let file = try historyFile()
        let folder = file.deletingLastPathComponent()
        try Data("{ not json".utf8).write(to: file)

        let store = HistoryStore(file: file)
        let all = await store.all()
        XCTAssertEqual(all, [])

        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        let aside = try XCTUnwrap(names.first { $0.hasPrefix("history.corrupt-") && $0.hasSuffix(".json") })
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(aside)), Data("{ not json".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))

        let fresh = item(3)
        try await store.add(fresh)
        let reloaded = await HistoryStore(file: file).all()
        XCTAssertEqual(reloaded, [fresh])
    }

    func testCorruptFileThatCannotBeMovedAsideIsNeverOverwritten() async throws {
        let file = try historyFile()
        let folder = file.deletingLastPathComponent()
        let corrupt = Data("{ not json".utf8)
        try corrupt.write(to: file)
        // A read-only folder: the corrupt file can't be renamed.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        let store = HistoryStore(file: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)

        let all = await store.all()
        XCTAssertEqual(all, [])
        // Writable again, but this session's store stays read-only so the user's file survives.
        do {
            try await store.add(item(1))
            XCTFail("Expected the store to be read-only")
        } catch {
            XCTAssertEqual(error as? HistoryError, .readOnly(file))
        }
        XCTAssertEqual(try Data(contentsOf: file), corrupt)
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(names, ["history.json"])
    }

    func testOldItemsWithAProfileReadAsItsStyle() async throws {
        let file = try historyFile()
        let store = HistoryStore(file: file)
        try await store.add(item(1))
        try await store.add(item(2))
        try await store.add(item(3))
        // Rewrite the file as an earlier version wrote it: "profile" in place of "style".
        let data = try Data(contentsOf: file)
        var objects = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        for (index, old) in ["mangaAnime", "art", "photo"].enumerated() {
            objects[index].removeValue(forKey: "style")
            objects[index]["profile"] = old
        }
        try JSONSerialization.data(withJSONObject: objects).write(to: file)

        let reread = await HistoryStore(file: file).all()
        XCTAssertEqual(reread.map(\.style), [.mangaAnime, .art, .standard])
        XCTAssertEqual(reread.map(\.style.recordedName),
                       ["Cartoon & anime / Manga/Anime", "Painting & drawing / Art", "Photo / Standard"])
    }

    /// Items the three-profile version wrote keep their style key; styles that moved section read the same.
    func testItemsFromTheProfileVersionReadTheirStyle() async throws {
        let file = try historyFile()
        let store = HistoryStore(file: file)
        for index in [1.0, 2, 3, 4] { try await store.add(item(index)) }
        let data = try Data(contentsOf: file)
        var objects = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        for (index, old) in ["logoIcon", "animation3D", "text", "darkAntihero"].enumerated() {
            objects[index]["style"] = old
        }
        try JSONSerialization.data(withJSONObject: objects).write(to: file)

        let reread = await HistoryStore(file: file).all()
        XCTAssertEqual(reread.map(\.style), [.logoIcon, .animation3D, .text, .darkAntihero])
        XCTAssertEqual(reread.map(\.style.group), [.text, .game3D, .text, .comic])
    }

    func testAnItemKeepsItsStyle() async throws {
        let file = try historyFile()
        var entry = item(1)
        entry.style = .isometric
        try await HistoryStore(file: file).add(entry)
        let reread = await HistoryStore(file: file).all()
        XCTAssertEqual(reread.first?.style, .isometric)
    }

    // MARK: - References and improved prompts

    private func reference(_ green: CGFloat) -> CGImage {
        JobRunnerTests.solid(96, 64, red: 0, green: green, blue: 1)
    }

    func testReferencesAndOriginalPromptRoundTrip() async throws {
        let file = try historyFile()
        var entry = item(1, prompt: "a barn at dusk, warm light")
        entry.originalPrompt = "a barn"
        let store = HistoryStore(file: file)
        try await store.add(entry, references: [reference(0), reference(1)])

        let rereadValue = await HistoryStore(file: file).all().first

        let reread = try XCTUnwrap(rereadValue)
        XCTAssertEqual(reread.originalPrompt, "a barn")
        XCTAssertEqual(reread.references.count, 2)
        for name in reread.references {
            XCTAssertFalse(name.contains("/"))
            let url = try XCTUnwrap(store.referenceURL(name))
            XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "references")
            let copy = try ImageLoader.load(url)
            XCTAssertEqual([copy.width, copy.height], [96, 64])
        }
    }

    func testAnItemWithoutReferencesWritesNoReferencesFolder() async throws {
        let file = try historyFile()
        let store = HistoryStore(file: file)
        try await store.add(item(1))
        let rereadValue = await HistoryStore(file: file).all().first
        let reread = try XCTUnwrap(rereadValue)
        XCTAssertEqual(reread.references, [])
        XCTAssertNil(reread.originalPrompt)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.referencesFolder.path))
    }

    func testRemovingAnItemRemovesItsReferences() async throws {
        let store = HistoryStore(file: try historyFile())
        let keep = item(1), drop = item(2)
        try await store.add(keep, references: [reference(0)])
        try await store.add(drop, references: [reference(0.5), reference(1)])
        let all = await store.all()
        let dropped = try XCTUnwrap(all.first { $0.id == drop.id }).references.compactMap(store.referenceURL)
        let kept = try XCTUnwrap(all.first { $0.id == keep.id }).references.compactMap(store.referenceURL)
        XCTAssertEqual(dropped.count, 2)

        try await store.remove(id: drop.id)
        for url in dropped { XCTAssertFalse(FileManager.default.fileExists(atPath: url.path)) }
        for url in kept { XCTAssertTrue(FileManager.default.fileExists(atPath: url.path)) }
    }

    func testItemsBeyondTheLimitTakeTheirReferencesWithThem() async throws {
        let store = HistoryStore(file: try historyFile())
        let oldest = item(0)
        try await store.add(oldest, references: [reference(0)])
        let urlValue = await store.all().first?.references.first.flatMap(store.referenceURL)
        let url = try XCTUnwrap(urlValue)
        for index in 1...HistoryStore.limit { try await store.add(item(TimeInterval(index))) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testUnsafeReferenceNamesResolveToNothing() {
        let store = HistoryStore(file: URL(fileURLWithPath: "/tmp/imagen-history-test/history.json"))
        for name in ["../history.json", "a/b.png", "", ".hidden.png", "..", "x.json"] {
            XCTAssertNil(store.referenceURL(name), name)
        }
        XCTAssertNotNil(store.referenceURL("0A1B-2.png"))
    }

    /// Items written before references and Improve have neither key.
    func testItemsWithoutReferenceKeysStillDecode() async throws {
        let file = try historyFile()
        try await HistoryStore(file: file).add(item(1))
        let data = try Data(contentsOf: file)
        var objects = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        objects[0].removeValue(forKey: "references")
        objects[0].removeValue(forKey: "originalPrompt")
        try JSONSerialization.data(withJSONObject: objects).write(to: file)

        let rereadValue = await HistoryStore(file: file).all().first

        let reread = try XCTUnwrap(rereadValue)
        XCTAssertEqual(reread.references, [])
        XCTAssertNil(reread.originalPrompt)
        XCTAssertEqual(reread.prompt, "a cat")
    }

    // MARK: - Extend

    func testAnExtendItemRoundTrips() async throws {
        let file = try historyFile()
        var entry = item(1, prompt: "")
        entry.task = .extend
        entry.layout = .zoomOut
        try await HistoryStore(file: file).add(entry)
        let data = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(data.contains("\"extend\""), "the raw value is stored")

        let rereadValue = await HistoryStore(file: file).all().first

        let reread = try XCTUnwrap(rereadValue)
        XCTAssertEqual(reread.task, .extend)
        XCTAssertEqual(reread.prompt, "")
        XCTAssertEqual(reread.layout, .zoomOut)
    }

    /// A history written before Extend (every task it knew) still decodes.
    func testAHistoryFromBeforeExtendStillDecodes() async throws {
        let file = try historyFile()
        let objects: [[String: Any]] = ["create", "replace", "remove", "instruct"].enumerated().map { index, task in
            ["id": UUID().uuidString, "file": "file:///tmp/imagen-\(index).png", "date": 800_000_000.0 - Double(index),
             "task": task, "style": "standard", "prompt": "a cat", "variantID": "flux2-klein-4b-q8", "seed": 7,
             "width": 512, "height": 512]
        }
        try JSONSerialization.data(withJSONObject: objects).write(to: file)

        let reread = await HistoryStore(file: file).all()

        XCTAssertEqual(reread.map(\.task), [.create, .replace, .remove, .instruct])
        XCTAssertEqual(reread.map(\.layout), [nil, nil, nil, nil])
    }

    /// A layout imagen doesn't know (a later version, or an edited file) is ignored, not the whole history.
    func testAnUnknownLayoutIsIgnored() async throws {
        let file = try historyFile()
        var entry = item(1, prompt: "")
        entry.task = .extend
        entry.layout = .wider
        try await HistoryStore(file: file).add(entry)
        var objects = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        objects[0]["layout"] = "../../etc"
        try JSONSerialization.data(withJSONObject: objects).write(to: file)

        let reread = await HistoryStore(file: file).all()

        XCTAssertEqual(reread.count, 1)
        XCTAssertNil(reread.first?.layout)
        XCTAssertEqual(reread.first.map(StudioState.historyLabel), "Extended")
    }
}

// MARK: - Upscale

extension HistoryStoreTests {
    func testAnUpscaleItemRoundTrips() async throws {
        let file = try historyFile()
        var entry = item(1, prompt: "")
        entry.task = .upscale
        entry.upscaleFactor = .x4
        try await HistoryStore(file: file).add(entry)
        let data = try String(contentsOf: file, encoding: .utf8)
        XCTAssertTrue(data.contains("\"upscaleFactor\" : 4"), "the raw value is stored")

        let items = await HistoryStore(file: file).all()
        let reread = try XCTUnwrap(items.first)
        XCTAssertEqual(reread.task, .upscale)
        XCTAssertEqual(reread.upscaleFactor, .x4)
    }

    /// A factor imagen doesn't know (a later version, or an edited file) is ignored, not the whole history; items from
    /// before Upscale have none.
    func testAnUnknownFactorIsIgnoredAndOldItemsHaveNone() async throws {
        let file = try historyFile()
        var upscaled = item(1, prompt: "")
        upscaled.task = .upscale
        upscaled.upscaleFactor = .x2
        try await HistoryStore(file: file).add(item(2, prompt: "a cat"))
        try await HistoryStore(file: file).add(upscaled)
        var objects = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]])
        let index = try XCTUnwrap(objects.firstIndex { $0["task"] as? String == "upscale" })
        objects[index]["upscaleFactor"] = 3
        try JSONSerialization.data(withJSONObject: objects).write(to: file)

        let reread = await HistoryStore(file: file).all()

        XCTAssertEqual(reread.count, 2)
        XCTAssertEqual(reread.map(\.upscaleFactor), [nil, nil])
    }
}
