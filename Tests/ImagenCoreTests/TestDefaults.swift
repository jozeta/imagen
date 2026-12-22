import Foundation
import XCTest

/// A settings suite for one test, kept out of `~/Library/Preferences`: its name is an absolute path in a temporary
/// folder, where cfprefsd keeps the file (a plain suite name leaves an empty plist there even after
/// `removePersistentDomain`, written after any attempt to delete it). `remove()` empties it and deletes the folder.
struct TestDefaults {
    let folder: URL
    let name: String
    let defaults: UserDefaults

    init(prefix: String) {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("\(prefix)-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        name = folder.appendingPathComponent(prefix).path
        defaults = UserDefaults(suiteName: name)!
    }

    /// A suite removed when `test` ends.
    static func make(_ prefix: String, for test: XCTestCase) -> TestDefaults {
        let suite = TestDefaults(prefix: prefix)
        test.addTeardownBlock { suite.remove() }
        return suite
    }

    func remove() {
        UserDefaults().removePersistentDomain(forName: name)
        try? FileManager.default.removeItem(at: folder)
    }
}
