import XCTest
@testable import ImagenCore

final class LaunchArgumentsTests: XCTestCase {
    private var fixtures: ImageFixtures!

    override func setUpWithError() throws { fixtures = try ImageFixtures() }
    override func tearDown() { fixtures.remove() }

    private func file(_ name: String) throws -> String {
        let url = fixtures.folder.appendingPathComponent(name)
        try Data([1]).write(to: url)
        return url.path
    }

    func testAPlainPathIsAFile() throws {
        let path = try file("x.png")
        XCTAssertEqual(LaunchArguments.files(in: ["imagen", path]).map(\.path), [path])
    }

    func testALoneDashDoesNotSwallowThePath() throws {
        let path = try file("x.png")
        XCTAssertEqual(LaunchArguments.files(in: ["imagen", "-", path]).map(\.path), [path])
        XCTAssertEqual(LaunchArguments.files(in: ["imagen", "-v", path]).map(\.path), [path])
    }

    func testUserDefaultsFlagsTakeTheirValue() throws {
        let path = try file("x.png")
        let value = try file("YES")
        XCTAssertEqual(LaunchArguments.files(in: ["imagen", "-NSDocumentRevisionsDebugMode", value, path]).map(\.path),
                       [path])
        XCTAssertEqual(LaunchArguments.files(in: ["imagen", "-AppleLanguages", "(sv)", path]).map(\.path), [path])
        XCTAssertEqual(LaunchArguments.files(in: ["imagen", "-com.example.key", value, path]).map(\.path), [path])
    }

    func testFinderProcessSerialNumberHasNoValue() throws {
        let path = try file("x.png")
        XCTAssertEqual(LaunchArguments.files(in: ["imagen", "-psn_0_12345", path]).map(\.path), [path])
    }

    func testMissingPathsURLsAndFoldersAreIgnored() {
        let missing = fixtures.folder.appendingPathComponent("gone.png").path
        XCTAssertEqual(LaunchArguments.files(in: ["imagen", missing, "https://example.com/a.png", "file:///tmp/a.png",
                                                  fixtures.folder.path]), [])
    }
}

final class SelfCheckFlagTests: XCTestCase {
    func testSelfCheckFlag() {
        XCTAssertTrue(LaunchArguments.wantsSelfCheck(["imagen", "--self-check"]))
        XCTAssertTrue(LaunchArguments.wantsSelfCheck(["imagen", "-NSDocumentRevisionsDebugMode", "YES", "--self-check"]))
        XCTAssertFalse(LaunchArguments.wantsSelfCheck(["imagen"]))
        XCTAssertFalse(LaunchArguments.wantsSelfCheck(["imagen", "--version"]))
        XCTAssertFalse(LaunchArguments.wantsSelfCheck(["--self-check"]), "the program's own name is not a flag")
        XCTAssertFalse(LaunchArguments.wantsSelfCheck(["imagen", "-AppleLanguages", "--self-check"]),
                       "a user-defaults flag's value is not a flag")
        XCTAssertFalse(LaunchArguments.wantsVersion(["imagen", "--self-check"]))
    }
}
