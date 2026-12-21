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

    func testSymlinkToAnOversizedFileIsMeasuredAtItsTarget() throws {
        // A sparse 400 MB file: the byte limit must apply to it, not to the small link pointing at it.
        let big = fixtures.folder.appendingPathComponent("big.png")
        FileManager.default.createFile(atPath: big.path, contents: nil)
        let handle = try FileHandle(forWritingTo: big)
        try handle.seek(toOffset: 400 << 20)
        try handle.write(contentsOf: Data([0]))
        try handle.close()
        let link = fixtures.folder.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: big)

        XCTAssertThrowsError(try ImageLoader.load(link)) {
            guard case let .fileTooBig(bytes, max)? = $0 as? ImageLoadError else { return XCTFail("wrong error \($0)") }
            XCTAssertGreaterThan(bytes, 400 << 20)
            XCTAssertEqual(max, 300 << 20)
        }
    }

    func testSymlinkToAnImageOpens() throws {
        let url = try fixtures.write(fixtures.solid(width: 20, height: 10), as: .png, name: "a.png")
        let link = fixtures.folder.appendingPathComponent("link.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        XCTAssertEqual(try ImageLoader.load(link).width, 20)
    }

    func testRejectsADirectory() throws {
        let folder = fixtures.folder.appendingPathComponent("photos.png", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertThrowsError(try ImageLoader.load(folder)) { XCTAssertEqual($0 as? ImageLoadError, .notAnImage) }
    }

    func testRejectsAFIFOWithoutBlocking() throws {
        let fifo = fixtures.folder.appendingPathComponent("pipe.png")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        let done = expectation(description: "load returns")
        let outcome = Outcome()
        Thread.detachNewThread {
            do { _ = try ImageLoader.load(fifo) } catch { outcome.error = error as? ImageLoadError }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        XCTAssertEqual(outcome.error, .notAnImage)
    }

    func testThumbnailIsScaledDownWithinTheLimits() throws {
        let url = try fixtures.write(fixtures.solid(width: 400, height: 200), as: .png, name: "a.png")
        let thumbnail = try XCTUnwrap(ImageLoader.thumbnail(url, maxPixelSize: 100))
        XCTAssertEqual([thumbnail.width, thumbnail.height], [100, 50])
        XCTAssertNil(ImageLoader.thumbnail(url, maxPixelSize: 100, maxBytes: 10))
        XCTAssertNil(ImageLoader.thumbnail(url, maxPixelSize: 100, maxPixels: 1000))
    }

    func testThumbnailOfAnythingButARegularImageFileIsNil() throws {
        let folder = fixtures.folder.appendingPathComponent("photos.png", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertNil(ImageLoader.thumbnail(folder, maxPixelSize: 100))
        XCTAssertNil(ImageLoader.thumbnail(fixtures.folder.appendingPathComponent("missing.png"), maxPixelSize: 100))

        let fifo = fixtures.folder.appendingPathComponent("pipe.png")
        XCTAssertEqual(mkfifo(fifo.path, 0o600), 0)
        let done = expectation(description: "thumbnail returns")
        Thread.detachNewThread {
            XCTAssertNil(ImageLoader.thumbnail(fifo, maxPixelSize: 100))
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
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

    func testOrientationMovesTheRightPixelsAndTheResultIsPremultipliedRGBA() throws {
        // 20 × 10: left half red, right half blue. EXIF 6 rotates a quarter turn clockwise, so red ends up on top.
        let ctx = ImageFixtures.rgbContext(width: 20, height: 10)
        ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: 10, height: 10))
        ctx.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        ctx.fill(CGRect(x: 10, y: 0, width: 10, height: 10))
        let url = try fixtures.write(ctx.makeImage()!, as: .jpeg, name: "o.jpg",
                                     properties: [kCGImagePropertyOrientation: 6, kCGImageDestinationLossyCompressionQuality: 1])
        let image = try ImageLoader.load(url)
        XCTAssertEqual(image.alphaInfo, .premultipliedLast)
        XCTAssertEqual([image.width, image.height], [10, 20])
        let top = pixel(image, 5, 3), bottom = pixel(image, 5, 16)
        XCTAssertGreaterThan(Int(top[0]), 200)
        XCTAssertLessThan(Int(top[2]), 60)
        XCTAssertGreaterThan(Int(bottom[2]), 200)
        XCTAssertLessThan(Int(bottom[0]), 60)
    }

    func testMultiFrameFileOpensAsItsFirstFrame() throws {
        let url = fixtures.folder.appendingPathComponent("two.gif")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 2, nil))
        CGImageDestinationAddImage(destination, fixtures.solid(width: 8, height: 8, red: 1, green: 0, blue: 0), nil)
        CGImageDestinationAddImage(destination, fixtures.solid(width: 8, height: 8, red: 0, green: 0, blue: 1), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let image = try ImageLoader.load(url)
        let sample = pixel(image, 4, 4)
        XCTAssertGreaterThan(Int(sample[0]), 200, "frame 0 is red")
        XCTAssertLessThan(Int(sample[2]), 60)
    }

    private func pixel(_ image: CGImage, _ col: Int, _ row: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -col, y: -(image.height - 1 - row), width: image.width, height: image.height))
        return bytes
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

/// The error a background load ended with.
private final class Outcome: @unchecked Sendable {
    var error: ImageLoadError?
}
