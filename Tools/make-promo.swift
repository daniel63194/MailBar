// Draws the promotional pictures Screenshots/00-menu-bar*.png: a mock menu bar with the MailBar
// item open and the real popover hanging below it, next to the icon, name and tagline.
// The popover picture comes from demo mode, with made-up mail:
//   MAILBAR_SNAPSHOT=list.png MAILBAR_SNAPSHOT_STATE=list MAILBAR_SNAPSHOT_DARK=0 MAILBAR_SNAPSHOT_SCALE=2 \
//     MailBar.app/Contents/MacOS/MailBar -AppleLanguages '(en)'
// usage: swift Tools/make-promo.swift <popover.png> <out.png> <dark 0|1> Resources/AppIcon.icns
// With - instead of the icon: no icon and no headline (docs/assets/menu-bar-plain*.jpg, cropped).
import AppKit

let args = CommandLine.arguments
let popoverImage = NSImage(contentsOfFile: args[1])!
let outPath = args[2]
let dark = args.count > 3 && args[3] == "1"

let canvas = NSSize(width: 1100, height: 780)
let scale: CGFloat = 2
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(canvas.width * scale), pixelsHigh: Int(canvas.height * scale),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
rep.size = canvas
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSApplication.shared.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)

// Wallpaper.
let wallpaper = dark
    ? NSGradient(colors: [NSColor(srgbRed: 0.10, green: 0.13, blue: 0.30, alpha: 1), NSColor(srgbRed: 0.30, green: 0.14, blue: 0.40, alpha: 1)])!
    : NSGradient(colors: [NSColor(srgbRed: 0.42, green: 0.58, blue: 1.00, alpha: 1), NSColor(srgbRed: 0.80, green: 0.56, blue: 0.95, alpha: 1)])!
wallpaper.draw(in: NSRect(origin: .zero, size: canvas), angle: -35)
NSGradient(colors: [NSColor.white.withAlphaComponent(dark ? 0.10 : 0.30), NSColor.white.withAlphaComponent(0)])!
    .draw(fromCenter: NSPoint(x: 260, y: 220), radius: 0, toCenter: NSPoint(x: 260, y: 220), radius: 520, options: [])

// Menu bar.
let barHeight: CGFloat = 30
let barRect = NSRect(x: 0, y: canvas.height - barHeight, width: canvas.width, height: barHeight)
(dark ? NSColor.black.withAlphaComponent(0.35) : NSColor.white.withAlphaComponent(0.45)).setFill()
barRect.fill()
let ink = dark ? NSColor.white : NSColor.black.withAlphaComponent(0.85)

func text(_ string: String, _ x: CGFloat, bold: Bool = false) -> CGFloat {
    let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13.5, weight: bold ? .bold : .medium), .foregroundColor: ink]
    let s = NSAttributedString(string: string, attributes: attributes)
    let size = s.size()
    s.draw(at: NSPoint(x: x, y: barRect.midY - size.height / 2))
    return size.width
}

func symbol(_ name: String, centerX: CGFloat, size: CGFloat = 15) -> CGFloat {
    let config = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
    guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config) else { return 0 }
    let tinted = NSImage(size: image.size, flipped: false) { rect in
        image.draw(in: rect)
        ink.set()
        rect.fill(using: .sourceAtop)
        return true
    }
    tinted.draw(in: NSRect(x: centerX - image.size.width / 2, y: barRect.midY - image.size.height / 2, width: image.size.width, height: image.size.height))
    return image.size.width
}

var x: CGFloat = 20
for (index, item) in ["Finder", "File", "Edit", "View", "Go", "Window", "Help"].enumerated() {
    x += text(item, x, bold: index == 0) + 20
}

// Right side, from the right edge.
let clock = "Fri 18 Dec  13:10"
let clockWidth = NSAttributedString(string: clock, attributes: [.font: NSFont.systemFont(ofSize: 13.5, weight: .medium)]).size().width
var right = canvas.width - 18 - clockWidth
_ = text(clock, right)
right -= 22
for name in ["switch.2", "wifi", "battery.75percent"] {
    let width = symbol(name, centerX: right - 10)
    right -= max(width, 20) + 16
}

// The MailBar item, highlighted because its popover is open.
let badge = NSAttributedString(string: "3", attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13.5, weight: .medium), .foregroundColor: ink])
let itemWidth: CGFloat = 26 + badge.size().width + 12
let itemRect = NSRect(x: right - itemWidth, y: barRect.minY + 3, width: itemWidth, height: barHeight - 6)
(dark ? NSColor.white.withAlphaComponent(0.22) : NSColor.black.withAlphaComponent(0.12)).setFill()
NSBezierPath(roundedRect: itemRect, xRadius: 6, yRadius: 6).fill()
_ = symbol("envelope.badge", centerX: itemRect.minX + 16, size: 14)
badge.draw(at: NSPoint(x: itemRect.minX + 28, y: barRect.midY - badge.size().height / 2))

// The popover, with its arrow pointing at the item.
let popSize = NSSize(width: 440, height: 600)
let arrowHeight: CGFloat = 9, arrowHalf: CGFloat = 11, gap: CGFloat = 4
var popX = itemRect.midX - popSize.width / 2
popX = min(popX, canvas.width - popSize.width - 14)
let popRect = NSRect(x: popX, y: barRect.minY - gap - arrowHeight - popSize.height, width: popSize.width, height: popSize.height)
let radius: CGFloat = 12
let shape = NSBezierPath(roundedRect: popRect, xRadius: radius, yRadius: radius)
let arrow = NSBezierPath()
arrow.move(to: NSPoint(x: itemRect.midX - arrowHalf, y: popRect.maxY - 1))
arrow.curve(to: NSPoint(x: itemRect.midX, y: popRect.maxY + arrowHeight),
            controlPoint1: NSPoint(x: itemRect.midX - arrowHalf * 0.45, y: popRect.maxY), controlPoint2: NSPoint(x: itemRect.midX - 2.5, y: popRect.maxY + arrowHeight))
arrow.curve(to: NSPoint(x: itemRect.midX + arrowHalf, y: popRect.maxY - 1),
            controlPoint1: NSPoint(x: itemRect.midX + 2.5, y: popRect.maxY + arrowHeight), controlPoint2: NSPoint(x: itemRect.midX + arrowHalf * 0.45, y: popRect.maxY))
arrow.close()
shape.append(arrow)

// Background of the popover: the colour of the picture's top row, so the arrow matches.
let source = NSBitmapImageRep(data: popoverImage.tiffRepresentation!)!
let background = source.colorAt(x: source.pixelsWide / 2, y: 2) ?? .windowBackgroundColor

NSGraphicsContext.saveGraphicsState()
let shadow = NSShadow()
shadow.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.55 : 0.30)
shadow.shadowBlurRadius = 30
shadow.shadowOffset = NSSize(width: 0, height: -10)
shadow.set()
background.setFill()
shape.fill()
NSGraphicsContext.restoreGraphicsState()

NSGraphicsContext.saveGraphicsState()
NSBezierPath(roundedRect: popRect, xRadius: radius, yRadius: radius).addClip()
popoverImage.draw(in: popRect)
NSGraphicsContext.restoreGraphicsState()
(dark ? NSColor.white.withAlphaComponent(0.14) : NSColor.black.withAlphaComponent(0.12)).setStroke()
shape.lineWidth = 0.5
shape.stroke()

// Headline on the left.
let iconPath = args.count > 4 ? args[4] : ""
// Without an icon (pass "-"), no headline either: the picture for the website, whose page
// already shows them.
let icon = NSImage(contentsOfFile: iconPath)
icon?.draw(in: NSRect(x: 70, y: 470, width: 112, height: 112))
func line(_ string: String, y: CGFloat, size: CGFloat, weight: NSFont.Weight, alpha: CGFloat) {
    let s = NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight),
                                                            .foregroundColor: NSColor.white.withAlphaComponent(alpha)])
    if icon != nil { s.draw(at: NSPoint(x: 78, y: y)) }
}
line("MailBar", y: 388, size: 64, weight: .bold, alpha: 1)
line("Your Mail inbox,", y: 340, size: 28, weight: .semibold, alpha: 0.95)
line("one click away in the menu bar.", y: 304, size: 28, weight: .semibold, alpha: 0.95)
line("Free · Source on GitHub · macOS 14+", y: 252, size: 19, weight: .medium, alpha: 0.85)

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: outPath))
print("wrote \(outPath)")
