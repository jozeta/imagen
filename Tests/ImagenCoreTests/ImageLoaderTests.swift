import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import ImagenCore

final class ImageLoaderTests: XCTestCase {
    private var fixtures: ImageFixtures!

    override func setUpWithError() throws { fixtures = try ImageFixtures() }
    override func tearDown() { fixtures.remove() }

    func testLoadsPNG() throws {
        let url = try fixtures.write(fixtures.solid(width: 20, height: 10), as: .png, name: "a.png")
        let image = try ImageLoader.load(url)
        XCTAssertEqual(image.width, 20)
        XCTAssertEqual(image.height, 10)
        XCTAssertEqual(image.bitsPerComponent, 8)
    }

    func testRejectsTextFileRenamedToJPG() throws {
        let url = fixtures.folder.appendingPathComponent("fake.jpg")
        try Data("hello, not an image".utf8).write(to: url)
        XCTAssertThrowsError(try ImageLoader.load(url)) { XCTAssertEqual($0 as? ImageLoadError, .notAnImage) }
    }

    func testRejectsOverPixelLimitWithoutDecoding() throws {
        let url = try fixtures.write(fixtures.solid(width: 20, height: 20), as: .png, name: "a.png")
        XCTAssertThrowsError(try ImageLoader.load(url, maxPixels: 100)) {
            XCTAssertEqual($0 as? ImageLoadError, .tooLarge(pixels: 400, max: 100))
        }
    }

    func testRejectsOverByteLimit() throws {
        let url = try fixtures.write(fixtures.solid(width: 20, height: 20), as: .png, name: "a.png")
        XCTAssertThrowsError(try ImageLoader.load(url, maxBytes: 10)) {
            guard case .fileTooBig(let bytes, let max)? = $0 as? ImageLoadError else { return XCTFail("wrong error \($0)") }
            XCTAssertGreaterThan(bytes, 10)
            XCTAssertEqual(max, 10)
        }
    }

    func testRejectsMissingFile() {
        let url = fixtures.folder.appendingPathComponent("missing.png")
        XCTAssertThrowsError(try ImageLoader.load(url)) { XCTAssertEqual($0 as? ImageLoadError, .unreadable) }
    }

    func testAppliesEXIFOrientation() throws {
        let url = try fixtures.write(fixtures.solid(width: 20, height: 10), as: .jpeg, name: "o.jpg",
                                     properties: [kCGImagePropertyOrientation: 6])
        let image = try ImageLoader.load(url)
        XCTAssertEqual(image.width, 10)
        XCTAssertEqual(image.height, 20)
    }

    func testSixteenBitAndCMYKNormalizeToEightBitSRGB() throws {
        let sixteen = fixtures.solid(width: 8, height: 8, bits: 16)
        XCTAssertEqual(sixteen.bitsPerComponent, 16)
        let url16 = try fixtures.write(sixteen, as: .png, name: "16.png")

        let cmykSpace = CGColorSpace(name: CGColorSpace.genericCMYK)!
        let cmykCtx = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: cmykSpace,
                                bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        cmykCtx.setFillColor(CGColor(colorSpace: cmykSpace, components: [0, 1, 1, 0, 1])!)
        cmykCtx.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
        let urlCMYK = try fixtures.write(cmykCtx.makeImage()!, as: .jpeg, name: "cmyk.jpg")

        for url in [url16, urlCMYK] {
            let image = try ImageLoader.load(url)
            XCTAssertEqual(image.bitsPerComponent, 8)
            XCTAssertEqual(image.colorSpace?.name as String?, CGColorSpace.sRGB as String)
        }
    }

    func testTransparentPNGKeepsAlpha() throws {
        let url = try fixtures.write(fixtures.solid(width: 4, height: 4, alphaValue: 0.5), as: .png, name: "t.png")
        let image = try ImageLoader.load(url)
        let ctx = ImageFixtures.rgbContext(width: 4, height: 4)
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: 4, height: 4))
        let bytes = ctx.data!.assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual(Int(bytes[3]), 128, accuracy: 2)
    }

    func testLoadsHEICWhenSupported() throws {
        let image = fixtures.solid(width: 16, height: 16)
        let url: URL
        do {
            url = try fixtures.write(image, as: .heic, name: "a.heic")
        } catch {
            throw XCTSkip("This Mac cannot write HEIC")
        }
        XCTAssertEqual(try ImageLoader.load(url).width, 16)
    }
}
