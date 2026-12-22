import Foundation
import XCTest
@testable import ImagenCore

/// The history's context menu: Remove from History keeps the file, Move to Trash also trashes it; either way the item
/// leaves the strip, and an image shown on the canvas from it goes too.
@MainActor
final class StudioStateHistoryMenuTests: XCTestCase {
    private final class FakeHistory: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [HistoryItem]
        private(set) var trashed: [URL] = []
        var trashFailure: Error?
        var removeFailure: Error?

        init(_ items: [HistoryItem]) { self.items = items }

        var all: [HistoryItem] { lock.withLock { items } }

        func remove(_ id: UUID) throws {
            if let removeFailure { throw removeFailure }
            lock.withLock { items.removeAll { $0.id == id } }
        }

        func trash(_ url: URL) throws {
            if let trashFailure { throw trashFailure }
            lock.withLock { trashed.append(url) }
        }
    }

    private lazy var folder: URL = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("imagen-menu-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }()

    /// An item whose image is a real PNG file (only those are ever trashed), or `file` as given.
    private func item(_ name: String, file: URL? = nil) -> HistoryItem {
        let url = file ?? folder.appendingPathComponent("\(name).png")
        if file == nil { FileManager.default.createFile(atPath: url.path, contents: Data("png".utf8)) }
        return HistoryItem(file: url, date: Date(), task: .create, style: .standard, prompt: name,
                           variantID: "flux2-klein-4b-q4", seed: 1, width: 512, height: 512)
    }

    private func state(_ history: FakeHistory) async -> StudioState {
        let state = StudioState(run: FakeJob().runner, loadHistory: { history.all },
                                removeHistory: { try history.remove($0) }, trashFile: { try history.trash($0) })
        await state.refreshHistory()
        return state
    }

    func testRemoveFromHistoryKeepsTheFile() async {
        let first = item("a"), second = item("b")
        let history = FakeHistory([first, second])
        let state = await state(history)

        await state.removeFromHistory(first, trash: false)

        XCTAssertEqual(state.history, [second])
        XCTAssertEqual(history.trashed, [])
    }

    func testMoveToTrashRemovesItAndTrashesTheFile() async {
        let first = item("a")
        let history = FakeHistory([first])
        let state = await state(history)

        await state.removeFromHistory(first, trash: true)

        XCTAssertEqual(state.history, [])
        XCTAssertEqual(history.trashed, [first.file])
    }

    func testTheShownImageLeavesTheCanvas() async {
        let first = item("a"), second = item("b")
        let history = FakeHistory([first, second])
        let state = await state(history)
        state.show(first)

        await state.removeFromHistory(second, trash: true)
        XCTAssertEqual(state.phase, .done(first.file), "another item's image stays")

        await state.removeFromHistory(first, trash: true)
        XCTAssertEqual(state.phase, .idle)
    }

    /// The entry goes first: a file that then can't be trashed stays where it is, and the message says so.
    func testAFailedTrashLeavesTheFileAndSaysSo() async {
        let first = item("a")
        let history = FakeHistory([first])
        history.trashFailure = CocoaError(.fileWriteNoPermission)
        let state = await state(history)

        await state.removeFromHistory(first, trash: true)

        XCTAssertEqual(state.history, [])
        XCTAssertEqual(state.phase, .failed(StudioState.trashFailedMessage(first.file)))
    }

    /// history.json is untrusted: only a plain PNG file is ever moved to the Trash, never a folder, a link, an app or a
    /// web address. The entry still goes.
    func testOnlyAPlainImageFileIsTrashed() async throws {
        let target = folder.appendingPathComponent("real.png")
        FileManager.default.createFile(atPath: target.path, contents: Data("png".utf8))
        let link = folder.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let odd = [folder, link, URL(fileURLWithPath: "/Applications/Safari.app"),
                   try XCTUnwrap(URL(string: "https://example.invalid/a.png"))]
        for file in odd {
            let entry = item("x", file: file)
            let history = FakeHistory([entry])
            let state = await state(history)

            await state.removeFromHistory(entry, trash: true)

            XCTAssertEqual(history.trashed, [], "\(file)")
            XCTAssertEqual(state.history, [], "\(file)")
            XCTAssertEqual(state.phase, .failed(StudioState.trashFailedMessage(file)), "\(file)")
        }
        XCTAssertTrue(HistoryItem.isPlainImageFile(target))
        XCTAssertFalse(HistoryItem.isPlainImageFile(link))
    }

    /// Trashing the edit result on screen takes it off the canvas, as Back to the original would.
    func testTrashingTheShownEditResultClearsIt() async {
        let first = item("a")
        let history = FakeHistory([first])
        let state = await state(history)
        state.mode = .edit
        state.editResult = first.file
        state.phase = .done(first.file)

        await state.removeFromHistory(first, trash: true)

        XCTAssertNil(state.editResult)
        XCTAssertEqual(state.phase, .idle)
    }

    func testAFailedRemoveSaysSo() async {
        let first = item("a")
        let history = FakeHistory([first])
        history.removeFailure = CocoaError(.fileWriteNoPermission)
        let state = await state(history)

        await state.removeFromHistory(first, trash: true)

        XCTAssertEqual(state.history, [first])
        XCTAssertEqual(history.trashed, [], "nothing is trashed when the entry can't go")
        XCTAssertEqual(state.phase, .failed(StudioState.historyRemoveFailedMessage))
    }

    func testNothingIsRemovedWhileAJobRuns() async {
        let first = item("a")
        let history = FakeHistory([first])
        let state = await state(history)
        state.prompt = "a cat"
        state.generate()
        XCTAssertTrue(state.isRunning)

        await state.removeFromHistory(first, trash: true)

        XCTAssertEqual(state.history, [first])
        XCTAssertEqual(history.trashed, [])
    }

    /// A file already gone (deleted in Finder, or a second Move to Trash) is fine: no message.
    func testTrashingAMissingFileSaysNothing() async throws {
        let first = item("a")
        try FileManager.default.removeItem(at: first.file)
        let history = FakeHistory([first])
        let state = await state(history)

        await state.removeFromHistory(first, trash: true)

        XCTAssertEqual(state.history, [])
        XCTAssertEqual(state.phase, .idle)
    }

    /// Removing an earlier edit's result while another image is shown leaves that image on the canvas.
    func testRemovingAnOldEditResultKeepsTheShownImage() async {
        let old = item("old"), shown = item("shown")
        let history = FakeHistory([old, shown])
        let state = await state(history)
        state.editResult = old.file
        state.show(shown)

        await state.removeFromHistory(old, trash: false)

        XCTAssertNil(state.editResult)
        XCTAssertEqual(state.phase, .done(shown.file))
    }

    /// A job started while the entry was being removed keeps its progress: a failed trash says nothing then.
    func testAFailedTrashDoesntCoverAJobStartedMeanwhile() async {
        let first = item("a")
        let history = FakeHistory([first])
        history.trashFailure = CocoaError(.fileWriteNoPermission)
        let gate = Gate(), entered = Gate()
        let state = StudioState(run: FakeJob().runner, loadHistory: { history.all },
                                removeHistory: { _ in
                                    await entered.open()
                                    await gate.wait()
                                }, trashFile: { try history.trash($0) })
        await state.refreshHistory()
        state.prompt = "a cat"
        let removal = Task { await state.removeFromHistory(first, trash: true) }
        await entered.wait() // the removal now waits for the history file
        state.generate()
        await gate.open()
        await removal.value

        XCTAssertTrue(state.isRunning)
        XCTAssertEqual(state.phase, .generating(0))
    }

    /// Copy Image reads only a regular file, never through a link, and never more than the limit.
    func testReadPlainFileRefusesLinksFoldersAndBigFiles() throws {
        let target = folder.appendingPathComponent("t.png")
        FileManager.default.createFile(atPath: target.path, contents: Data("12345".utf8))
        let link = folder.appendingPathComponent("l.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

        XCTAssertEqual(HistoryItem.readPlainFile(target), Data("12345".utf8))
        XCTAssertNil(HistoryItem.readPlainFile(link))
        XCTAssertNil(HistoryItem.readPlainFile(folder))
        XCTAssertNil(HistoryItem.readPlainFile(target, maxBytes: 4))
        XCTAssertNil(HistoryItem.readPlainFile(folder.appendingPathComponent("missing.png")))
    }
}
