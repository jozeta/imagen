import XCTest
@testable import ImagenCore

/// Models folders adopted from elsewhere (a Settings change, an earlier version's markers) are hashed once; a file
/// that changes afterwards is hashed again.
final class ModelCheckTests: XCTestCase {
    typealias Fixture = DownloadFixtures

    let weights = Fixture.bytes(40)
    let config = Fixture.bytes(12, seed: 3)

    var component: ModelComponent {
        Fixture.component("transformer", installPath: "org/model-bf16", files: [
            Fixture.file("transformer/w.safetensors", content: weights),
            Fixture.file("vae/config.json", content: config, installName: "config.json"),
        ])
    }

    var catalog: ModelCatalog {
        get throws { try ModelCatalog(components: [component], variants: [Fixture.variant("v", components: ["transformer"])]) }
    }

    /// Counts the files hashed.
    final class HashCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var files: [String] = []
        var hashed: [String] { lock.withLock { files } }

        func hash(_ url: URL, _ read: @escaping @Sendable (Int64) -> Void) throws -> String {
            lock.withLock { files.append(url.lastPathComponent) }
            return try ModelCheck.sha256(ofFileAt: url, read: read)
        }
    }

    private func weightsURL(_ store: ModelStore) -> URL {
        store.directory(for: component).appendingPathComponent("transformer/w.safetensors")
    }

    private func setModified(_ url: URL, _ date: Date) throws {
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    func testMatchingStampIsInstalledWithoutHashing() async throws {
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        try Fixture.install(component, contents: [weights, config], in: store)

        XCTAssertEqual(store.state(of: component), .installed)
        XCTAssertEqual(store.uncheckedComponents(in: try catalog), [])
        let counter = HashCounter()
        let passed = try await ModelCheck.run(store.uncheckedComponents(in: try catalog), in: store,
                                              hash: { try counter.hash($0, $1) }, progress: { _ in })
        XCTAssertTrue(passed)
        XCTAssertEqual(counter.hashed, [])
    }

    func testEarlierVersionsMarkerIsCheckedOnceThenStamped() async throws {
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        try Fixture.install(component, contents: [weights, config], in: store, marker: component.revision)
        XCTAssertFalse(store.isInstalled(component), "unchecked files don't count until hashed")
        XCTAssertEqual(store.state(of: component), .unchecked)

        let counter = HashCounter()
        let progress = ProgressLog()
        let passed = try await ModelCheck.run(store.uncheckedComponents(in: try catalog), in: store,
                                              hash: { try counter.hash($0, $1) }, progress: { progress.add($0) })

        XCTAssertTrue(passed)
        XCTAssertEqual(counter.hashed.sorted(), ["config.json", "w.safetensors"])
        XCTAssertTrue(store.isInstalled(component))
        XCTAssertEqual(progress.values.last, 1)
        XCTAssertEqual(store.uncheckedComponents(in: try catalog), [], "the stamp means no second check")
    }

    func testTamperedFileOfTheSameSizeIsNotInstalledAndIsKept() async throws {
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        try Fixture.install(component, contents: [weights, config], in: store)
        let tampered = Fixture.bytes(40, seed: 99)
        try tampered.write(to: weightsURL(store))
        try setModified(weightsURL(store), Date(timeIntervalSince1970: 1_000_000))
        XCTAssertFalse(store.isInstalled(component))
        XCTAssertEqual(store.state(of: component), .unchecked)

        let passed = try await ModelCheck.run(store.uncheckedComponents(in: try catalog), in: store) { _ in }

        XCTAssertFalse(passed)
        XCTAssertFalse(store.isInstalled(component))
        XCTAssertEqual(store.state(of: component), .missing, "offered for download again, not checked again")
        XCTAssertEqual(try Data(contentsOf: weightsURL(store)), tampered, "never deleted silently")
    }

    func testTouchedFileIsHashedAgain() async throws {
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        try Fixture.install(component, contents: [weights, config], in: store)
        try setModified(weightsURL(store), Date(timeIntervalSince1970: 2_000_000))
        XCTAssertFalse(store.isInstalled(component))

        let counter = HashCounter()
        let passed = try await ModelCheck.run(store.uncheckedComponents(in: try catalog), in: store,
                                              hash: { try counter.hash($0, $1) }, progress: { _ in })

        XCTAssertTrue(passed)
        XCTAssertEqual(counter.hashed.sorted(), ["config.json", "w.safetensors"])
        XCTAssertTrue(store.isInstalled(component))
    }

    func testCancelledCheckLeavesTheComponentUnchecked() async throws {
        let store = ModelStore(root: try Fixture.temporaryRoot(self))
        try Fixture.install(component, contents: [weights, config], in: store, marker: component.revision)
        let check = Task { try await ModelCheck.run([self.component], in: store) { _ in } }
        check.cancel()
        do {
            _ = try await check.value
            XCTFail("Expected a cancellation")
        } catch {
            XCTAssertTrue(error is CancellationError, "got \(error)")
        }
        XCTAssertEqual(store.state(of: component), .unchecked)
    }
}

/// Records progress fractions.
final class ProgressLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [Double] = []
    var values: [Double] { lock.withLock { stored } }
    func add(_ value: Double) { lock.withLock { stored.append(value) } }
}
