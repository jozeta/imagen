import CoreGraphics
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

    /// Brushing over what someone wears must never become "remove the swimwear": a person, a garment or a body part
    /// anywhere in the trusted labels names the whole person, so the model takes the person out, never their clothes.
    func testAPersonOrWhatTheyWearIsNamedPerson() {
        XCTAssertEqual(ObjectNamer.name(from: [("swimwear", 0.6)]), "person")
        XCTAssertEqual(ObjectNamer.name(from: [("shirt", 0.5), ("chair", 0.4)]), "person")
        XCTAssertEqual(ObjectNamer.name(from: [("chair", 0.7), ("people", 0.2)]), "person", "even below another object")
        XCTAssertEqual(ObjectNamer.name(from: [("bench", 0.7), ("underwear", 0.12)]), "person")
        XCTAssertEqual(ObjectNamer.name(from: [("bench", 0.7), ("underwear", 0.05)]), "bench", "unsure labels don't count")
    }
}

/// The whole decision: a person anywhere over the brushed area (found in the whole image) always wins.
final class ObjectNamerDecisionTests: XCTestCase {
    private let brushed = CGRect(x: 100, y: 100, width: 50, height: 50)

    func testAPersonOverlappingTheBrushIsRemovedWhole() {
        let person = CGRect(x: 140, y: 20, width: 80, height: 300)
        XCTAssertEqual(ObjectNamer.decide(labels: [("bench", 0.8)], people: [person], brushed: brushed,
                                          detectionFailed: false), "person")
    }

    func testAPersonElsewhereDoesNotCount() {
        let person = CGRect(x: 400, y: 20, width: 80, height: 300)
        XCTAssertEqual(ObjectNamer.decide(labels: [("bench", 0.8)], people: [person], brushed: brushed,
                                          detectionFailed: false), "bench")
    }

    func testAFailedDetectionCountsAsAPerson() {
        XCTAssertEqual(ObjectNamer.decide(labels: [("bench", 0.8)], people: [], brushed: brushed,
                                          detectionFailed: true), "person")
    }

    func testNothingNamedAndNoPersonIsTheObject() {
        XCTAssertEqual(ObjectNamer.decide(labels: [], people: [], brushed: brushed, detectionFailed: false), "object")
    }

    func testClothingLabelsStillNameThePerson() {
        XCTAssertEqual(ObjectNamer.decide(labels: [("swimwear", 0.5)], people: [], brushed: brushed,
                                          detectionFailed: false), "person")
    }
}
