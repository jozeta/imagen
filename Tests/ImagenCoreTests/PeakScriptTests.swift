import Foundation
import XCTest

/// `scripts/measure-9b-peaks.sh` runs under `set -u` in `/bin/sh`: a non-ASCII character right after `$name` (such as
/// "…") is read as part of the name and stops the script as an unbound variable. So the script stays ASCII and names
/// every variable in braces.
final class PeakScriptTests: XCTestCase {
    private var script: String {
        get throws {
            let url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("scripts/measure-9b-peaks.sh")
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    func testTheScriptIsASCII() throws {
        let odd = try script.unicodeScalars.filter { !$0.isASCII }
        XCTAssertTrue(odd.isEmpty, "non-ASCII: \(String(String.UnicodeScalarView(odd)))")
    }

    func testEveryVariableIsInBraces() throws {
        let bare = try script.split(separator: "\n").filter { line in
            !line.hasPrefix("#") && line.range(of: #"\$[A-Za-z_]"#, options: .regularExpression) != nil
        }
        XCTAssertEqual(bare, [], "use ${name}")
    }
}
