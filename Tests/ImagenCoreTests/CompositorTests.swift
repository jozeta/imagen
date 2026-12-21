import CoreGraphics
import XCTest
@testable import ImagenCore

final class CompositorTests: XCTestCase {
    func solid(_ width: Int, _ height: Int, red: UInt8, green: UInt8, blue: UInt8) -> CGImage {
        let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(red: CGFloat(red) / 255, green: CGFloat(green) / 255, blue: CGFloat(blue) / 255, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()!
    }

    func pixel(_ image: CGImage, _ col: Int, _ row: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(image, in: CGRect(x: -col, y: -(image.height - 1 - row), width: image.width, height: image.height))
        return bytes
    }

    func testCropRectAddsMarginAndAlignsTo16() {
        let bounds = CGRect(x: 100, y: 100, width: 50, height: 50)
        let crop = Compositor.cropRect(maskBounds: bounds, imageSize: CGSize(width: 1000, height: 1000))
        XCTAssertTrue(crop.contains(bounds))
        XCTAssertGreaterThan(crop.width, bounds.width)
        for value in [crop.minX, crop.minY, crop.width, crop.height] {
            XCTAssertEqual(Int(value) % 16, 0)
        }
    }

    func testCropRectClampedAtImageEdge() {
        let image = CGSize(width: 1000, height: 800)
        let crop = Compositor.cropRect(maskBounds: CGRect(x: 0, y: 0, width: 1000, height: 800), imageSize: image)
        XCTAssertTrue(CGRect(origin: .zero, size: image).contains(crop))
        let corner = Compositor.cropRect(maskBounds: CGRect(x: 960, y: 760, width: 40, height: 40), imageSize: image)
        XCTAssertTrue(CGRect(origin: .zero, size: image).contains(corner))
        XCTAssertTrue(corner.contains(CGRect(x: 960, y: 760, width: 40, height: 40)))
    }

    func testWholeImageMaskCropsWholeImage() {
        let image = CGSize(width: 1024, height: 768)
        let crop = Compositor.cropRect(maskBounds: CGRect(origin: .zero, size: image), imageSize: image)
        XCTAssertEqual(crop, CGRect(origin: .zero, size: image))
    }

    func testTinyMaskStillGetsMinimumCrop() {
        let crop = Compositor.cropRect(maskBounds: CGRect(x: 500, y: 500, width: 2, height: 2),
                                       imageSize: CGSize(width: 1000, height: 1000))
        XCTAssertGreaterThanOrEqual(crop.width, 64)
        XCTAssertGreaterThanOrEqual(crop.height, 64)
        XCTAssertTrue(crop.contains(CGRect(x: 500, y: 500, width: 2, height: 2)))
        let corner = Compositor.cropRect(maskBounds: CGRect(x: 0, y: 0, width: 2, height: 2),
                                         imageSize: CGSize(width: 1000, height: 1000))
        XCTAssertGreaterThanOrEqual(corner.width, 64)
        XCTAssertEqual(corner.minX, 0)
    }

    func testImageSmallerThanMinimumClampsToImage() {
        let crop = Compositor.cropRect(maskBounds: CGRect(x: 10, y: 10, width: 2, height: 2),
                                       imageSize: CGSize(width: 40, height: 50))
        XCTAssertEqual(crop, CGRect(x: 0, y: 0, width: 40, height: 50))
    }

    func testCropRectPadsTheShortSideOfAStrokeAlongTheBottomEdge() {
        let image = CGSize(width: 4000, height: 3000)
        let stroke = CGRect(x: 200, y: 2990, width: 3000, height: 10)
        let crop = Compositor.cropRect(maskBounds: stroke, imageSize: image)
        XCTAssertTrue(CGRect(origin: .zero, size: image).contains(crop))
        XCTAssertTrue(crop.contains(stroke))
        XCTAssertGreaterThanOrEqual(crop.height, crop.width / 4)
        XCTAssertEqual(crop.maxY, 3000)
        // 3000 is no multiple of 16, so only the far edge is unaligned.
        for value in [crop.minX, crop.minY, crop.width] {
            XCTAssertEqual(Int(value) % 16, 0)
        }
    }

    func testCropRectPadsATallThinStrokeSideways() {
        let image = CGSize(width: 4000, height: 3000)
        let stroke = CGRect(x: 0, y: 100, width: 8, height: 2800)
        let crop = Compositor.cropRect(maskBounds: stroke, imageSize: image)
        XCTAssertTrue(crop.contains(stroke))
        XCTAssertEqual(crop.minX, 0)
        XCTAssertGreaterThanOrEqual(crop.width, crop.height / 4)
    }

    func testCropRectCannotPadBeyondAThinImage() {
        let image = CGSize(width: 4000, height: 100)
        let crop = Compositor.cropRect(maskBounds: CGRect(x: 0, y: 40, width: 4000, height: 20), imageSize: image)
        XCTAssertEqual(crop, CGRect(x: 0, y: 0, width: 4000, height: 100))
    }

    func testModelSizeKeepsAspectAndMultipleOf16() {
        let size = Compositor.modelSize(for: CGSize(width: 1600, height: 800), side: 1024)
        XCTAssertEqual(Int(size.width) % 16, 0)
        XCTAssertEqual(Int(size.height) % 16, 0)
        XCTAssertEqual(size.width, 1440, accuracy: 16)
        XCTAssertEqual(size.width / size.height, 2, accuracy: 0.05)
        XCTAssertLessThanOrEqual(size.width * size.height, 1024 * 1024)
    }

    func testModelSizeNeverUpscalesSmallCrops() {
        XCTAssertEqual(Compositor.modelSize(for: CGSize(width: 320, height: 320), side: 1024), CGSize(width: 320, height: 320))
        XCTAssertEqual(Compositor.modelSize(for: CGSize(width: 330, height: 20), side: 1024), CGSize(width: 320, height: 16))
    }

    func testBlendKeepsSizeAndOutsidePixels() throws {
        let width = 6000, height = 4000
        let original = solid(width, height, red: 10, green: 20, blue: 30)
        let stroke = BrushStroke(points: [CGPoint(x: 3000, y: 2000)], radius: 100, erases: false)
        let mask = try Mask.render([stroke], size: CGSize(width: width, height: height))
        let bounds = try XCTUnwrap(Mask.bounds(of: mask))
        let crop = Compositor.cropRect(maskBounds: bounds, imageSize: CGSize(width: width, height: height))
        let patch = solid(Int(crop.width), Int(crop.height), red: 200, green: 100, blue: 50)
        let out = try Compositor.blend(original: original, patch: patch, at: crop, mask: mask, featherPixels: 8)
        XCTAssertEqual(out.width, 6000)
        XCTAssertEqual(out.height, 4000)
        XCTAssertEqual(pixel(out, 100, 100), pixel(original, 100, 100))
        XCTAssertEqual(pixel(out, 3000, 2000 + 140), pixel(original, 3000, 2140))
        XCTAssertEqual(pixel(out, 5999, 3999), pixel(original, 5999, 3999))
        XCTAssertEqual(pixel(out, 3000, 2000), pixel(patch, 3000 - Int(crop.minX), 2000 - Int(crop.minY)))
    }

    func testBlendScalesModelSizedPatchToCrop() throws {
        let original = solid(400, 300, red: 0, green: 0, blue: 0)
        let stroke = BrushStroke(points: [CGPoint(x: 200, y: 150)], radius: 40, erases: false)
        let mask = try Mask.render([stroke], size: CGSize(width: 400, height: 300))
        let crop = Compositor.cropRect(maskBounds: try XCTUnwrap(Mask.bounds(of: mask)), imageSize: CGSize(width: 400, height: 300))
        let patch = solid(128, 128, red: 255, green: 255, blue: 255)
        let out = try Compositor.blend(original: original, patch: patch, at: crop, mask: mask, featherPixels: 6)
        XCTAssertEqual(pixel(out, 200, 150), [255, 255, 255, 255])
        XCTAssertEqual(pixel(out, 5, 5), [0, 0, 0, 255])
    }

    func testBlendThrowsInsteadOfReturningTheOriginalUnchanged() throws {
        let original = solid(400, 300, red: 0, green: 0, blue: 0)
        let stroke = BrushStroke(points: [CGPoint(x: 200, y: 150)], radius: 40, erases: false)
        let mask = try Mask.render([stroke], size: CGSize(width: 400, height: 300))
        let patch = solid(64, 64, red: 255, green: 255, blue: 255)
        // A crop that lies outside the image leaves nothing to blend: a silent no-op edit must be an error.
        XCTAssertThrowsError(try Compositor.blend(original: original, patch: patch, at: CGRect(x: 500, y: 500, width: 64, height: 64),
                                                  mask: mask, featherPixels: 4)) { error in
            XCTAssertEqual(error as? CompositeError, .failed)
        }
    }

    /// A grey mask the size of the image: white from column `from` to the right edge, black before it.
    func halfPlaneMask(width: Int, height: Int, from column: Int) -> CGImage {
        let ctx = Mask.greyContext(width: width, height: height, data: nil)!
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fill(CGRect(x: column, y: 0, width: width - column, height: height))
        return ctx.makeImage()!
    }

    func testFeatherOfOneReachesExactlyOnePixel() throws {
        let original = solid(200, 100, red: 0, green: 0, blue: 0)
        let patch = solid(200, 100, red: 255, green: 255, blue: 255)
        let mask = halfPlaneMask(width: 200, height: 100, from: 100)
        let out = try Compositor.blend(original: original, patch: patch, at: CGRect(x: 0, y: 0, width: 200, height: 100),
                                       mask: mask, featherPixels: 1)
        XCTAssertGreaterThan(pixel(out, 99, 50)[0], 0, "one pixel outside the mask is softened")
        XCTAssertEqual(pixel(out, 98, 50), pixel(original, 98, 50), "two pixels outside is untouched")
        XCTAssertEqual(pixel(out, 0, 0), pixel(original, 0, 0))
    }

    func testPixelJustPastTheFeatherIsUntouched() throws {
        let original = solid(200, 100, red: 0, green: 0, blue: 0)
        let patch = solid(200, 100, red: 255, green: 255, blue: 255)
        let mask = halfPlaneMask(width: 200, height: 100, from: 100)
        for feather in [2, 3, 4, 7, 8] {
            let out = try Compositor.blend(original: original, patch: patch, at: CGRect(x: 0, y: 0, width: 200, height: 100),
                                           mask: mask, featherPixels: CGFloat(feather))
            XCTAssertGreaterThan(pixel(out, 100 - feather, 50)[0], 0, "feather \(feather) reaches \(feather) pixels")
            XCTAssertEqual(pixel(out, 99 - feather, 50), pixel(original, 99 - feather, 50), "feather \(feather)")
        }
    }

    func testBlendAtAClampedUnalignedEdge() throws {
        // 100 × 90 is not a multiple of 16, so the crop is clamped to the image edge on its far sides.
        let original = solid(100, 90, red: 0, green: 0, blue: 0)
        let stroke = BrushStroke(points: [CGPoint(x: 94, y: 84)], radius: 8, erases: false)
        let mask = try Mask.render([stroke], size: CGSize(width: 100, height: 90))
        let crop = Compositor.cropRect(maskBounds: try XCTUnwrap(Mask.bounds(of: mask)), imageSize: CGSize(width: 100, height: 90))
        XCTAssertEqual(crop.maxX, 100)
        XCTAssertEqual(crop.maxY, 90)
        XCTAssertNotEqual(Int(crop.width) % 16, 0)
        let patch = solid(Int(crop.width), Int(crop.height), red: 255, green: 255, blue: 255)
        let out = try Compositor.blend(original: original, patch: patch, at: crop, mask: mask, featherPixels: 4)
        XCTAssertEqual(pixel(out, 94, 84), [255, 255, 255, 255])
        XCTAssertEqual(pixel(out, 0, 0), [0, 0, 0, 255])
        XCTAssertEqual(pixel(out, 99, 70), pixel(original, 99, 70), "outside the disc and its feather")
    }

    func testBlendIntoATransparentOriginal() throws {
        let original = ImageFixtures.rgbContext(width: 64, height: 64)
        original.clear(CGRect(x: 0, y: 0, width: 64, height: 64))
        let clear = original.makeImage()!
        let mask = halfPlaneMask(width: 64, height: 64, from: 32)
        let patch = solid(64, 64, red: 255, green: 255, blue: 255)
        let out = try Compositor.blend(original: clear, patch: patch, at: CGRect(x: 0, y: 0, width: 64, height: 64),
                                       mask: mask, featherPixels: 4)
        XCTAssertEqual(pixel(out, 63, 10), [255, 255, 255, 255])
        XCTAssertEqual(pixel(out, 0, 10), [0, 0, 0, 0], "outside the feather stays transparent")
    }

    func testBlendRejectsAMaskThatIsNotTheSizeOfTheOriginal() throws {
        let original = solid(400, 300, red: 0, green: 0, blue: 0)
        let patch = solid(64, 64, red: 255, green: 255, blue: 255)
        let small = halfPlaneMask(width: 200, height: 150, from: 100)
        XCTAssertThrowsError(try Compositor.blend(original: original, patch: patch, at: CGRect(x: 0, y: 0, width: 64, height: 64),
                                                  mask: small, featherPixels: 4)) {
            XCTAssertEqual($0 as? CompositeError, .failed)
        }
    }

    func testBlendRejectsACropThatSticksOutOfTheImage() throws {
        let original = solid(400, 300, red: 0, green: 0, blue: 0)
        let patch = solid(64, 64, red: 255, green: 255, blue: 255)
        let mask = halfPlaneMask(width: 400, height: 300, from: 200)
        XCTAssertThrowsError(try Compositor.blend(original: original, patch: patch, at: CGRect(x: 380, y: 250, width: 64, height: 64),
                                                  mask: mask, featherPixels: 4)) {
            XCTAssertEqual($0 as? CompositeError, .failed)
        }
    }
}
