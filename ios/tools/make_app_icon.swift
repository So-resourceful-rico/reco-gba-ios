// Renders the 1024x1024 app icon with CoreGraphics.
//
// Kept as a script (rather than a checked-in binary) so the artwork can be
// tweaked and regenerated: `swift make_app_icon.swift out.png`.
import CoreGraphics
import CoreText
import Foundation
import ImageIO

let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"
let side = 1024

guard let ctx = CGContext(data: nil,
                          width: side,
                          height: side,
                          bitsPerComponent: 8,
                          bytesPerRow: 0,
                          space: CGColorSpaceCreateDeviceRGB(),
                          // Opaque: the App Store rejects icons with alpha.
                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
    FileHandle.standardError.write(Data("cannot create bitmap context\n".utf8))
    exit(1)
}

// Flip to a top-left origin so the coordinates below read like a design file.
ctx.translateBy(x: 0, y: CGFloat(side))
ctx.scaleBy(x: 1, y: -1)
ctx.setShouldAntialias(true)
ctx.interpolationQuality = .high

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}

let space = CGColorSpaceCreateDeviceRGB()
let S = CGFloat(side)

// 1. Deep violet field, lit from the top-left.
let bg = CGGradient(colorsSpace: space,
                    colors: [rgb(0.45, 0.38, 0.98),
                             rgb(0.31, 0.23, 0.78),
                             rgb(0.07, 0.05, 0.20)] as CFArray,
                    locations: [0, 0.50, 1])!
ctx.drawLinearGradient(bg,
                       start: CGPoint(x: 0, y: 0),
                       end: CGPoint(x: S, y: S),
                       options: [])

let glow = CGGradient(colorsSpace: space,
                      colors: [rgb(1, 1, 1, 0.22), rgb(1, 1, 1, 0)] as CFArray,
                      locations: [0, 1])!
ctx.drawRadialGradient(glow,
                       startCenter: CGPoint(x: 240, y: 120), startRadius: 0,
                       endCenter: CGPoint(x: 240, y: 120), endRadius: 680,
                       options: [])

// 2. The screen: the hero element, dark glass with a thin light edge.
let screenRect = CGRect(x: 92, y: 118, width: 840, height: 472)
let screenPath = CGPath(roundedRect: screenRect, cornerWidth: 82, cornerHeight: 82,
                        transform: nil)

ctx.saveGState()
ctx.addPath(screenPath)
ctx.clip()
let glass = CGGradient(colorsSpace: space,
                       colors: [rgb(0.05, 0.04, 0.12),
                                rgb(0.13, 0.11, 0.30)] as CFArray,
                       locations: [0, 1])!
ctx.drawLinearGradient(glass,
                       start: CGPoint(x: 0, y: screenRect.minY),
                       end: CGPoint(x: 0, y: screenRect.maxY),
                       options: [])
// Glass sheen across the top third.
let sheen = CGGradient(colorsSpace: space,
                       colors: [rgb(1, 1, 1, 0.10), rgb(1, 1, 1, 0)] as CFArray,
                       locations: [0, 1])!
ctx.drawLinearGradient(sheen,
                       start: CGPoint(x: 0, y: screenRect.minY),
                       end: CGPoint(x: 0, y: screenRect.minY + screenRect.height * 0.55),
                       options: [])
ctx.restoreGState()

ctx.addPath(screenPath)
ctx.setStrokeColor(rgb(1, 1, 1, 0.26))
ctx.setLineWidth(5)
ctx.strokePath()

// 3. Pixel heart on the screen — the one bit of "this is a game".
let heart = ["0110011",
             "1111111",
             "1111111",
             "0111110",
             "0011100",
             "0001000"]
let cell: CGFloat = 30
let hw = cell * 7
let hh = cell * 6
let hx = 512 - hw / 2
let hy = screenRect.midY - hh / 2 - 4

ctx.saveGState()
ctx.setShadow(offset: .zero, blur: 28, color: rgb(1, 0.36, 0.47, 0.60))
ctx.setFillColor(rgb(1, 0.37, 0.48))
let pixels = CGMutablePath()
for (row, line) in heart.enumerated() {
    for (col, ch) in line.enumerated() where ch == "1" {
        pixels.addRect(CGRect(x: hx + CGFloat(col) * cell + 2,
                              y: hy + CGFloat(row) * cell + 2,
                              width: cell - 4,
                              height: cell - 4))
    }
}
ctx.addPath(pixels)
ctx.fillPath()
ctx.restoreGState()

// Draws a letter upright inside the flipped coordinate system.
func drawLetter(_ text: String, at center: CGPoint, size: CGFloat, color: CGColor) {
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
    let attributes: [NSAttributedString.Key: Any] = [
        NSAttributedString.Key(kCTFontAttributeName as String): font,
        NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
    ]
    let line = CTLineCreateWithAttributedString(
        NSAttributedString(string: text, attributes: attributes))
    let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.scaleBy(x: 1, y: -1)
    ctx.textPosition = CGPoint(x: -bounds.width / 2 - bounds.minX,
                               y: -bounds.height / 2 - bounds.minY)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

// 4. Controls: d-pad on the left, A/B on the right, mirroring the in-app
// landscape layout so the icon matches the app it belongs to.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 14), blur: 36, color: rgb(0, 0, 0, 0.40))
ctx.setFillColor(rgb(0.97, 0.96, 1.0))

let arm: CGFloat = 58
let span: CGFloat = 206
let crossX: CGFloat = 288
let crossY: CGFloat = 806
let horizontal = CGRect(x: crossX - span / 2, y: crossY - arm / 2,
                        width: span, height: arm)
let vertical = CGRect(x: crossX - arm / 2, y: crossY - span / 2,
                      width: arm, height: span)
let dpad = CGMutablePath()
dpad.addPath(CGPath(roundedRect: horizontal, cornerWidth: 17, cornerHeight: 17,
                    transform: nil))
dpad.addPath(CGPath(roundedRect: vertical, cornerWidth: 17, cornerHeight: 17,
                    transform: nil))
ctx.addPath(dpad)
ctx.fillPath()

let keyRadius: CGFloat = 57
let bCenter = CGPoint(x: 672, y: 856)
let aCenter = CGPoint(x: 806, y: 758)
ctx.addEllipse(in: CGRect(x: bCenter.x - keyRadius, y: bCenter.y - keyRadius,
                          width: keyRadius * 2, height: keyRadius * 2))
ctx.addEllipse(in: CGRect(x: aCenter.x - keyRadius, y: aCenter.y - keyRadius,
                          width: keyRadius * 2, height: keyRadius * 2))
ctx.fillPath()
ctx.restoreGState()

// Letters are cut into the keys in the background violet, which is how a real
// handheld labels them.
let ink = rgb(0.24, 0.18, 0.62)
drawLetter("B", at: bCenter, size: 58, color: ink)
drawLetter("A", at: aCenter, size: 58, color: ink)

guard let image = ctx.makeImage() else {
    FileHandle.standardError.write(Data("cannot snapshot context\n".utf8))
    exit(1)
}

let url = URL(fileURLWithPath: outPath)
guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
    FileHandle.standardError.write(Data("cannot create \(outPath)\n".utf8))
    exit(1)
}
CGImageDestinationAddImage(dest, image, nil)
guard CGImageDestinationFinalize(dest) else {
    FileHandle.standardError.write(Data("cannot write \(outPath)\n".utf8))
    exit(1)
}
print("wrote \(outPath)")
