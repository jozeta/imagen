import CoreGraphics
import ImageIO
import XCTest
@testable import ImagenCore

final class ImageExporterTests: XCTestCase {
    private var fixtures: ImageFixtures!
    private var calendar: Calendar!

    override func setUpWithError() throws {
        fixtures = try ImageFixtures()
        calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Stockholm")!
    }

    override func tearDown() { fixtures.remove() }

    private var date: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 21, hour: 14, minute: 5, second: 30))!
    }

    func testFileNameUses24HourClock() {
        XCTAssertEqual(ImageExporter.fileName(date: date, calendar: calendar), "imagen-2026-12-21-14.05.30.png")
        let evening = calendar.date(from: DateComponents(year: 2026, month: 1, day: 2, hour: 23, minute: 9, second: 1))!
        XCTAssertEqual(ImageExporter.fileName(date: evening, calendar: calendar), "imagen-2026-01-02-23.09.01.png")
    }

    func testSaveDoesNotOverwrite() throws {
        let image = fixtures.solid(width: 4, height: 4)
        let folder = fixtures.folder.appendingPathComponent("out/nested")
        let first = try ImageExporter.savePNG(image, to: folder, date: date, metadata: [:], calendar: calendar)
        let second = try ImageExporter.savePNG(image, to: folder, date: date, metadata: [:], calendar: calendar)
        let third = try ImageExporter.savePNG(image, to: folder, date: date, metadata: [:], calendar: calendar)
        XCTAssertEqual(first.lastPathComponent, "imagen-2026-12-21-14.05.30.png")
        XCTAssertEqual(second.lastPathComponent, "imagen-2026-12-21-14.05.30-2.png")
        XCTAssertEqual(third.lastPathComponent, "imagen-2026-12-21-14.05.30-3.png")
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        XCTAssertEqual(files.count, 3, "no temp files left behind")
    }

    func testMetadataWrittenToPNG() throws {
        let image = fixtures.solid(width: 4, height: 4)
        let url = try ImageExporter.savePNG(image, to: fixtures.folder, date: date,
                                            metadata: ["prompt": "a red square", "seed": "42"], calendar: calendar)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let png = try XCTUnwrap(props[kCGImagePropertyPNGDictionary] as? [String: Any])
        XCTAssertEqual(png[kCGImagePropertyPNGDescription as String] as? String, "a red square")
        XCTAssertEqual(png[kCGImagePropertyPNGTitle as String] as? String, "seed=42")
    }

    func testFileNameIsGregorianWhateverCalendarIsPassed() {
        for identifier in [Calendar.Identifier.buddhist, .japanese, .islamic, .republicOfChina] {
            var other = Calendar(identifier: identifier)
            other.timeZone = TimeZone(identifier: "Europe/Stockholm")!
            XCTAssertEqual(ImageExporter.fileName(date: date, calendar: other), "imagen-2026-12-21-14.05.30.png", "\(identifier)")
        }
    }

    func testFileNameUsesThePassedTimeZone() {
        var tokyo = Calendar(identifier: .gregorian)
        tokyo.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        XCTAssertEqual(ImageExporter.fileName(date: date, calendar: tokyo), "imagen-2026-12-21-22.05.30.png")
    }

    func testMetadataSeparatorsInValuesAreEscaped() throws {
        let image = fixtures.solid(width: 4, height: 4)
        let url = try ImageExporter.savePNG(image, to: fixtures.folder, date: date,
                                            metadata: ["note": "a=b\nc\\d\re", "x=y": "z"], calendar: calendar)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let png = try XCTUnwrap(props[kCGImagePropertyPNGDictionary] as? [String: Any])
        let title = try XCTUnwrap(png[kCGImagePropertyPNGTitle as String] as? String)
        // One line per pair: every `=` that is not escaped separates a key from its value.
        XCTAssertEqual(title, "note=a\\=b\\nc\\\\d\\re\nx\\=y=z")
        XCTAssertEqual(title.split(separator: "\n").count, 2)
    }
}
