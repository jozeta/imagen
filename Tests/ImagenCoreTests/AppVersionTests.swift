import XCTest
@testable import ImagenCore

final class AppVersionTests: XCTestCase {
    /// The bundled copy must match the repo's `VERSION`, the one source of truth.
    func testVersionMatchesRepoFile() throws {
        let repoFile = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("VERSION")
        let expected = try String(contentsOf: repoFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        XCTAssertFalse(expected.isEmpty)
        XCTAssertEqual(AppVersion.current, expected)
    }

    func testVersionFlag() {
        XCTAssertTrue(LaunchArguments.wantsVersion(["imagen", "--version"]))
        XCTAssertTrue(LaunchArguments.wantsVersion(["imagen", "-NSDocumentRevisionsDebugMode", "YES", "--version"]))
        XCTAssertFalse(LaunchArguments.wantsVersion(["imagen"]))
        XCTAssertFalse(LaunchArguments.wantsVersion(["imagen", "/tmp/--version"]))
        XCTAssertFalse(LaunchArguments.wantsVersion(["--version"]), "the program's own name is not a flag")
        XCTAssertFalse(LaunchArguments.wantsVersion(["imagen", "-AppleLanguages", "--version"]),
                       "a user-defaults flag's value is not a flag")
    }

    func testVersionLine() {
        XCTAssertEqual(LaunchArguments.versionLine, "imagen \(AppVersion.current)")
    }
}
