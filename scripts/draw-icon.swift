// Draws the placeholder app icon as a 1024 × 1024 PNG: a dark glass rounded square with a brush stroke and a
// sparkle. Run by scripts/make-icon.sh; takes the output path as its only argument.
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024.0
guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: draw-icon.swift <output.png>\n".utf8))
    exit(2)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1])
let space = CGColorSpace(name: CGColorSpace.sRGB)!
guard let context = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                              space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { exit(1) }

func color(_ red: Double, _ green: Double, _ blue: Double, _ alpha: Double = 1) -> CGColor {
    CGColor(colorSpace: space, components: [red, green, blue, alpha])!
}

// The macOS icon grid: an 824-point rounded square centred on the 1024 canvas.
let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
let tilePath = CGPath(roundedRect: tile, cornerWidth: 185, cornerHeight: 185, transform: nil)

// Soft drop shadow, then the dark glass gradient.
context.saveGState()
context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0, 0, 0.45))
context.addPath(tilePath)
context.setFillColor(color(0.07, 0.08, 0.12))
context.fillPath()
context.restoreGState()

context.saveGState()
context.addPath(tilePath)
context.clip()
let glass = CGGradient(colorsSpace: space, colors: [color(0.20, 0.22, 0.34), color(0.06, 0.07, 0.11)] as CFArray,
                       locations: [0, 1])!
context.drawLinearGradient(glass, start: CGPoint(x: 0, y: tile.maxY), end: CGPoint(x: 0, y: tile.minY), options: [])
// A glow behind the stroke.
let glow = CGGradient(colorsSpace: space, colors: [color(0.45, 0.55, 1.0, 0.45), color(0.45, 0.55, 1.0, 0)] as CFArray,
                      locations: [0, 1])!
context.drawRadialGradient(glow, startCenter: CGPoint(x: 470, y: 470), startRadius: 0,
                           endCenter: CGPoint(x: 470, y: 470), endRadius: 420, options: [])
// The glass highlight across the top.
context.setFillColor(color(1, 1, 1, 0.07))
context.fillEllipse(in: CGRect(x: -200, y: 620, width: 1424, height: 600))
context.restoreGState()

// The rim.
context.addPath(tilePath)
context.setStrokeColor(color(1, 1, 1, 0.18))
context.setLineWidth(6)
context.strokePath()

// A brush stroke: a thick curve fading from blue to violet.
let stroke = CGMutablePath()
stroke.move(to: CGPoint(x: 270, y: 330))
stroke.addCurve(to: CGPoint(x: 700, y: 560), control1: CGPoint(x: 420, y: 230), control2: CGPoint(x: 560, y: 640))
context.saveGState()
context.addPath(stroke.copy(strokingWithWidth: 90, lineCap: .round, lineJoin: .round, miterLimit: 10))
context.clip()
let paint = CGGradient(colorsSpace: space, colors: [color(0.38, 0.62, 1.0), color(0.72, 0.48, 1.0)] as CFArray,
                       locations: [0, 1])!
context.drawLinearGradient(paint, start: CGPoint(x: 270, y: 330), end: CGPoint(x: 700, y: 560),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
context.restoreGState()

// A four-pointed sparkle at the top right.
func sparkle(center: CGPoint, radius: Double, waist: Double) -> CGPath {
    let path = CGMutablePath()
    for index in 0..<8 {
        let angle = Double(index) * .pi / 4 + .pi / 2
        let distance = index.isMultiple(of: 2) ? radius : waist
        let point = CGPoint(x: center.x + cos(angle) * distance, y: center.y + sin(angle) * distance)
        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
    }
    path.closeSubpath()
    return path
}
context.setFillColor(color(1, 1, 1, 0.95))
context.addPath(sparkle(center: CGPoint(x: 690, y: 730), radius: 120, waist: 26))
context.fillPath()
context.setFillColor(color(1, 1, 1, 0.75))
context.addPath(sparkle(center: CGPoint(x: 800, y: 600), radius: 52, waist: 12))
context.fillPath()

guard let image = context.makeImage(),
      let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else {
    exit(1)
}
CGImageDestinationAddImage(destination, image, nil)
exit(CGImageDestinationFinalize(destination) ? 0 : 1)
