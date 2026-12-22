import CoreGraphics
import CryptoKit
import Foundation
import XCTest
@testable import ImagenCore

/// The provenance stamp: an HMAC over an image's pixels with this Mac's own key, kept in the PNG's metadata, that proves
/// imagen made the image. Only a match with the key counts; the text in the file is just a claim.
final class ProvenanceTests: XCTestCase {
    private let key = SymmetricKey(data: Data(repeating: 7, count: 32))

    /// A 40 × 30 image with every pixel different.
    private func pattern(_ seed: UInt8 = 0) -> CGImage {
        let context = ImageFixtures.rgbContext(width: 40, height: 30)
        let pixels = context.data!.assumingMemoryBound(to: UInt8.self)
        for index in 0..<(40 * 30) {
            pixels[index * 4] = UInt8(truncatingIfNeeded: index &+ Int(seed))
            pixels[index * 4 + 1] = UInt8(truncatingIfNeeded: index / 7)
            pixels[index * 4 + 2] = UInt8(truncatingIfNeeded: index * 3)
            pixels[index * 4 + 3] = 255
        }
        return context.makeImage()!
    }

    func testAStampMatchesOnlyTheSamePixelsAndKey() throws {
        let image = pattern()
        let stamp = try XCTUnwrap(ProvenanceStamp.sign(image, key: key))
        XCTAssertEqual(stamp.count, 64, "hex SHA-256")
        XCTAssertTrue(ProvenanceStamp.verify(image, stamp: stamp, key: key))
        XCTAssertFalse(ProvenanceStamp.verify(pattern(1), stamp: stamp, key: key), "other pixels")
        XCTAssertFalse(ProvenanceStamp.verify(image, stamp: stamp, key: SymmetricKey(data: Data(repeating: 8, count: 32))))
        for bad in ["", "zz", String(repeating: "0", count: 64), stamp.uppercased() + "0"] {
            XCTAssertFalse(ProvenanceStamp.verify(image, stamp: bad, key: key), bad)
        }
    }

    func testAStampSurvivesTheSavedPNG() throws {
        let fixtures = try ImageFixtures()
        defer { fixtures.remove() }
        let image = pattern()
        let stamp = try XCTUnwrap(ProvenanceStamp.sign(image, key: key))
        let url = try ImageExporter.savePNG(image, to: fixtures.folder, date: Date(),
                                            metadata: ["prompt": "a test", "provenance": stamp, "seed": "4"])
        let metadata = ImageExporter.metadata(at: url)
        XCTAssertEqual(metadata["provenance"], stamp)
        XCTAssertEqual(metadata["seed"], "4")
        XCTAssertEqual(metadata["prompt"], "a test")
        XCTAssertTrue(ProvenanceStamp.verify(try ImageLoader.load(url), stamp: stamp, key: key))
    }

    func testMetadataReadsEscapedPairsBack() throws {
        let fixtures = try ImageFixtures()
        defer { fixtures.remove() }
        let pairs = ["a=b": "c\\d\ne", "plain": "x=y"]
        let url = try ImageExporter.savePNG(pattern(), to: fixtures.folder, date: Date(), metadata: pairs)
        XCTAssertEqual(ImageExporter.metadata(at: url), pairs)
        XCTAssertEqual(ImageExporter.metadata(at: fixtures.folder.appendingPathComponent("missing.png")), [:])
    }

    func testTheKeychainKeyIsMadeOnceAndKept() throws {
        let keychain = FakeKeyKeychain()
        let store = KeychainProvenanceKeyStore(api: keychain.api)
        let first = try store.key()
        XCTAssertEqual(first.bitCount, 256)
        XCTAssertEqual(try store.key(), first)
        XCTAssertEqual(keychain.adds, 1)
        XCTAssertEqual(try KeychainProvenanceKeyStore(api: keychain.api).key(), first, "read back, not remade")
    }

    func testAStoredKeyOfTheWrongLengthIsRefused() {
        let keychain = FakeKeyKeychain()
        keychain.stored = Data(repeating: 1, count: 16)
        XCTAssertThrowsError(try KeychainProvenanceKeyStore(api: keychain.api).key())
    }
}

/// One generic password in memory, standing in for the Keychain.
final class FakeKeyKeychain: @unchecked Sendable {
    private let lock = NSLock()
    private var item: Data?
    private var addCount = 0

    var stored: Data? {
        get { lock.withLock { item } }
        set { lock.withLock { item = newValue } }
    }
    var adds: Int { lock.withLock { addCount } }

    var api: KeychainAPI {
        KeychainAPI(copy: { _ in self.lock.withLock { self.item.map { (errSecSuccess, $0) } ?? (errSecItemNotFound, nil) } },
                    add: { query in
                        self.lock.withLock {
                            guard self.item == nil else { return errSecDuplicateItem }
                            self.item = query[kSecValueData as String] as? Data
                            self.addCount += 1
                            return errSecSuccess
                        }
                    },
                    update: { _, _ in errSecUnimplemented },
                    delete: { _ in self.lock.withLock { self.item = nil; return errSecSuccess } })
    }
}
