// Draws the app icon (a dark squircle with a white voice waveform and a trim of soft color)
// into an .iconset.
// Usage: swift scripts/make-icon.swift <output.iconset>
import AppKit
import SwiftUI

let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
try? FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func draw(_ px: Int) -> Data {
    let s = CGFloat(px)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // The shape is the one macOS 26 cuts every icon to: a square 824/1024 of the canvas with
    // smooth corners (measured from what the system draws, December 2026). macOS 26 reshapes an
    // old-style icon to this anyway, and with the older, squarer shape that cut took the trim
    // off the corners. Drawn in this shape already, nothing is cut. On older systems the icon
    // is a touch rounder than its neighbors.
    let inset = s * 100 / 1024
    let rect = CGRect(x: inset, y: inset, width: s - 2 * inset, height: s - 2 * inset)
    let shape = RoundedRectangle(cornerRadius: rect.width * 0.26, style: .continuous).path(in: rect).cgPath

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.35).cgColor)
    ctx.addPath(shape)
    ctx.setFillColor(NSColor.black.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(red: 0.20, green: 0.21, blue: 0.27, alpha: 1).cgColor,
        NSColor(red: 0.04, green: 0.04, blue: 0.06, alpha: 1).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: rect.maxY), end: CGPoint(x: 0, y: rect.minY), options: [])
    // A soft warm glow behind the waveform.
    let glow = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [
        NSColor(red: 1.0, green: 0.55, blue: 0.35, alpha: 0.28).cgColor,
        NSColor(red: 1.0, green: 0.55, blue: 0.35, alpha: 0).cgColor,
    ] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(glow, startCenter: CGPoint(x: rect.midX, y: rect.midY), startRadius: 0,
                           endCenter: CGPoint(x: rect.midX, y: rect.midY), endRadius: rect.width * 0.5, options: [])
    ctx.restoreGState()

    // A thin trim of soft color just inside the edge, the same colors as the pill's
    // (RainbowTrim in Sources/Utter/Pill.swift). Drawn as narrow wedges around the center,
    // cut to a ring that follows the shape.
    let trim: [(CGFloat, CGFloat, CGFloat)] = [(1.00, 0.45, 0.47), (1.00, 0.70, 0.40), (0.98, 0.90, 0.45), (0.45, 0.92, 0.62),
                                               (0.40, 0.80, 1.00), (0.58, 0.52, 1.00), (0.95, 0.50, 0.88), (1.00, 0.45, 0.47)]
    //
    // The Dock shows this icon at about 80 pixels, scaled down from the 128 pixel drawing, and
    // macOS 26 reshapes old-style icons: it rounds the corners further and lays a pale glass
    // edge over the outermost pixel or two. A trim of 1.6% of the canvas (the first version)
    // came out near one washed-out pixel there and couldn't be seen. So the trim is wider in
    // proportion on the small drawings, and a soft glow of the same colors falls inward from it.
    // Widened and made a little more vivid once more after Sean saw it in his Dock ("the trim
    // might need a bit more visibility"); the drawing one step stronger than this one started
    // to look like a gaming keyboard.
    let trimWidth = max(s * 0.027, min(s * 0.043, 5.5), 1)
    func ring(width: CGFloat, alpha: CGFloat) {
        ctx.saveGState()
        ctx.addPath(shape)
        ctx.clip()
        ctx.addPath(shape)
        ctx.setLineWidth(width * 2)       // half of it falls outside the shape and is cut off
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        // The wedges overlap a hair so no seams show. They are drawn solid into a layer and the
        // layer is faded as one, or the overlaps would show as a pattern in the glow.
        ctx.setAlpha(alpha)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        let wedges = 720
        let reach = s
        for i in 0..<wedges {
            let t = CGFloat(i) / CGFloat(wedges)
            let place = t * CGFloat(trim.count - 1)
            let k = min(Int(place), trim.count - 2), f = place - CGFloat(k)
            let (r0, g0, b0) = trim[k], (r1, g1, b1) = trim[k + 1]
            let (mr, mg, mb) = (r0 + (r1 - r0) * f, g0 + (g1 - g0) * f, b0 + (b1 - b0) * f)
            // A little more vivid than the pill's trim, which is lit from behind by the screen it sits on.
            let lum = 0.3 * mr + 0.59 * mg + 0.11 * mb, vivid: CGFloat = 1.18
            ctx.setFillColor(NSColor(red: min(max(lum + (mr - lum) * vivid, 0), 1), green: min(max(lum + (mg - lum) * vivid, 0), 1), blue: min(max(lum + (mb - lum) * vivid, 0), 1), alpha: 1).cgColor)
            // Starts at the top left and runs clockwise.
            let a0 = CGFloat.pi * 0.75 - t * 2 * .pi, a1 = a0 - (2 * .pi / CGFloat(wedges)) * 1.6
            ctx.move(to: CGPoint(x: rect.midX, y: rect.midY))
            ctx.addLine(to: CGPoint(x: rect.midX + cos(a0) * reach, y: rect.midY + sin(a0) * reach))
            ctx.addLine(to: CGPoint(x: rect.midX + cos(a1) * reach, y: rect.midY + sin(a1) * reach))
            ctx.closePath()
            ctx.fillPath()
        }
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
    // The glow: faint rings, each a little wider than the last, so the color fades inward.
    let glowSteps = 12
    for step in stride(from: glowSteps, through: 1, by: -1) {
        let far = CGFloat(step) / CGFloat(glowSteps)
        ring(width: trimWidth * (1 + 1.7 * far * far), alpha: 0.05)
    }
    ring(width: trimWidth, alpha: 0.97)

    // Waveform: tapered bars, tallest in the middle.
    let heights: [CGFloat] = [0.16, 0.30, 0.52, 0.38, 0.66, 0.44, 0.24]
    let barW = rect.width * 0.062
    let gap = rect.width * 0.052
    let total = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap
    var x = rect.midX - total / 2
    ctx.setFillColor(NSColor.white.cgColor)
    for h in heights {
        let bh = rect.height * h
        let bar = CGRect(x: x, y: rect.midY - bh / 2, width: barW, height: bh)
        ctx.addPath(CGPath(roundedRect: bar, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil))
        ctx.fillPath()
        x += barW + gap
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try! draw(px).write(to: URL(fileURLWithPath: "\(out)/icon_\(name).png"))
}
print("wrote \(out)")
