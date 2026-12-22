import XCTest
@testable import ImagenCore

/// Remove names what was brushed from Apple's on-device classifier, so the model is told what to take out.
final class ObjectNamerTests: XCTestCase {
    func testThePickedNameIsTheFirstObjectLabel() {
        let labels: [(String, Float)] = [("sky", 0.6), ("outdoor", 0.5), ("park_bench", 0.4), ("chair", 0.3)]
        XCTAssertEqual(ObjectNamer.name(from: labels), "park bench", "scene words skipped, underscores made spaces")
    }

    func testUnsureLabelsAreIgnored() {
        XCTAssertNil(ObjectNamer.name(from: [("bicycle", 0.05)]))
    }

    func testOnlySceneWordsNameNothing() {
        XCTAssertNil(ObjectNamer.name(from: [("sky", 0.9), ("blue_sky", 0.8), ("outdoor", 0.7), ("water", 0.5)]))
    }

    func testAnOddLabelIsNotUsed() {
        XCTAssertNil(ObjectNamer.name(from: [("a\nb", 0.9)]), "only lowercase letters and underscores")
        XCTAssertNil(ObjectNamer.name(from: [(String(repeating: "a", count: 60), 0.9)]))
    }
}
