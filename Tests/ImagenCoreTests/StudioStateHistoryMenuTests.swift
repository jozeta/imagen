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

    private func item(_ name: String) -> HistoryItem {
        HistoryItem(file: URL(fileURLWithPath: "/tmp/imagen-tests/\(name).png"), date: Date(), task: .create,
                    style: .standard, prompt: name, variantID: "flux2-klein-4b-q4", seed: 1, width: 512, height: 512)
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

    func testAFailedTrashSaysSoAndKeepsTheItem() async {
        let first = item("a")
        let history = FakeHistory([first])
        history.trashFailure = CocoaError(.fileWriteNoPermission)
        let state = await state(history)

        await state.removeFromHistory(first, trash: true)

        XCTAssertEqual(state.history, [first], "the item stays when its file couldn't be trashed")
        XCTAssertEqual(state.phase, .failed(StudioState.trashFailedMessage(first.file)))
    }

    func testAFailedRemoveSaysSo() async {
        let first = item("a")
        let history = FakeHistory([first])
        history.removeFailure = CocoaError(.fileWriteNoPermission)
        let state = await state(history)

        await state.removeFromHistory(first, trash: false)

        XCTAssertEqual(state.history, [first])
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
}
