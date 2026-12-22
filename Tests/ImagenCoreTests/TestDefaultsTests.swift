import Foundation
import XCTest

/// A test's settings suite leaves nothing behind in `~/Library/Preferences`.
final class TestDefaultsTests: XCTestCase {
    private var preferences: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences")
    }

    private func preferenceFiles() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: preferences.path).filter { $0.hasPrefix("imagen-") })
    }

    func testASuiteLivesInItsOwnFolderAndGoesWithIt() async throws {
        let before = try preferenceFiles()
        let suite = TestDefaults(prefix: "imagen-defaults-tests")
        suite.defaults.set("value", forKey: "key")
        XCTAssertTrue(suite.defaults.synchronize())
        XCTAssertEqual(suite.defaults.string(forKey: "key"), "value")
        XCTAssertEqual(UserDefaults().persistentDomain(forName: suite.name)?["key"] as? String, "value")
        XCTAssertTrue(FileManager.default.fileExists(atPath: suite.folder.appendingPathComponent(
            "imagen-defaults-tests.plist").path))

        suite.remove()
        try await Task.sleep(for: .seconds(1))

        XCTAssertFalse(FileManager.default.fileExists(atPath: suite.folder.path))
        XCTAssertEqual(try preferenceFiles().subtracting(before).filter { $0.hasPrefix("imagen-defaults-tests") }, [])
    }
}
