// Draws the app icon and writes it as an .iconset folder.
//   swiftc Tools/make-icon.swift -o /tmp/make-icon && /tmp/make-icon <folder.iconset>
// build.sh runs this and turns the folder into Resources/AppIcon.icns when that file is missing.
import AppKit
import CoreGraphics

/// Draws the icon into a square of `side` pixels. All measures are on a 1024 grid.
func drawIcon(side: Int) -> Data? {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    guard let context = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    context.scaleBy(x: CGFloat(side) / 1024, y: CGFloat(side) / 1024)
    context.setShouldAntialias(true)
    context.interpolationQuality = .high

    func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
        CGColor(colorSpace: space, components: [r / 255, g / 255, b / 255, a])!
    }

    // The plate: the rounded square every macOS icon sits on, with a soft shadow under it.
    let plate = CGRect(x: 100, y: 100, width: 824, height: 824)
    let platePath = CGPath(roundedRect: plate, cornerWidth: 186, cornerHeight: 186, transform: nil)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: color(0, 0, 0, 0.32))
    context.addPath(platePath)
    context.setFillColor(color(40, 90, 230))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    context.addPath(platePath)
    context.clip()
    let gradient = CGGradient(
        colorsSpace: space,
        colors: [color(64, 156, 255), color(38, 92, 235), color(52, 58, 200)] as CFArray,
        locations: [0, 0.6, 1])!
    context.drawLinearGradient(gradient, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])

    // The menu bar: a translucent strip along the top of the plate, with a few "items".
    context.setFillColor(color(255, 255, 255, 0.22))
    context.fill(CGRect(x: 100, y: 786, width: 824, height: 138))
    context.setFillColor(color(255, 255, 255, 0.55))
    for x in [200.0, 262.0, 324.0] {
        context.fillEllipse(in: CGRect(x: x, y: 838, width: 34, height: 34))
    }
    // The one item that is MailBar's, lit up.
    context.setFillColor(color(255, 255, 255, 1))
    context.addPath(CGPath(roundedRect: CGRect(x: 688, y: 830, width: 96, height: 50), cornerWidth: 14, cornerHeight: 14, transform: nil))
    context.fillPath()
    context.restoreGState()

    // The popover hanging from that item: a white card with a pointer, drawn as an envelope.
    let card = CGRect(x: 216, y: 226, width: 592, height: 440)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: color(10, 20, 90, 0.42))
    // Card and pointer are filled separately inside one layer, so they share a single shadow
    // and no seam shows where they overlap.
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    context.setFillColor(color(255, 255, 255))
    context.addPath(CGPath(roundedRect: card, cornerWidth: 62, cornerHeight: 62, transform: nil))
    context.fillPath()
    context.move(to: CGPoint(x: 688, y: card.maxY - 8))
    context.addLine(to: CGPoint(x: 736, y: card.maxY + 60))
    context.addLine(to: CGPoint(x: 784, y: card.maxY - 8))
    context.closePath()
    context.fillPath()
    context.endTransparencyLayer()
    context.restoreGState()

    // The envelope's flap and the two lower folds.
    context.saveGState()
    context.addPath(CGPath(roundedRect: card, cornerWidth: 62, cornerHeight: 62, transform: nil))
    context.clip()
    context.setStrokeColor(color(52, 110, 240))
    context.setLineWidth(34)
    context.setLineJoin(.round)
    context.setLineCap(.round)
    context.move(to: CGPoint(x: card.minX + 20, y: card.maxY - 46))
    context.addLine(to: CGPoint(x: card.midX, y: card.midY - 16))
    context.addLine(to: CGPoint(x: card.maxX - 20, y: card.maxY - 46))
    context.strokePath()
    context.setStrokeColor(color(52, 110, 240, 0.35))
    context.setLineWidth(22)
    context.move(to: CGPoint(x: card.minX + 20, y: card.minY + 40))
    context.addLine(to: CGPoint(x: card.midX - 92, y: card.midY - 62))
    context.move(to: CGPoint(x: card.maxX - 20, y: card.minY + 40))
    context.addLine(to: CGPoint(x: card.midX + 92, y: card.midY - 62))
    context.strokePath()
    context.restoreGState()

    guard let image = context.makeImage() else { return nil }
    return NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
}

let arguments = CommandLine.arguments
guard arguments.count == 2 else {
    FileHandle.standardError.write(Data("usage: make-icon <folder.iconset>\n".utf8))
    exit(64)
}
let folder = URL(fileURLWithPath: arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
let sizes: [(name: String, side: Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for entry in sizes {
    guard let png = drawIcon(side: entry.side) else {
        FileHandle.standardError.write(Data("could not draw \(entry.name)\n".utf8))
        exit(1)
    }
    try png.write(to: folder.appendingPathComponent(entry.name + ".png"))
}
