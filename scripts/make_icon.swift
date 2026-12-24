import AppKit
import CoreGraphics

// Minimalist macOS squircle AppIcon.icns for IndexPulse (bull/bear candlestick glyph).
let outputIcns = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.icns"

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
        colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let cg = nsCtx.cgContext

    let inset = s * 0.08
    let rect = NSRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let squircle = NSBezierPath(roundedRect: rect, xRadius: s * 0.215, yRadius: s * 0.215)

    cg.saveGState()
    squircle.addClip()
    let bg = NSGradient(colors: [
        NSColor(calibratedRed: 0.08, green: 0.13, blue: 0.14, alpha: 1.0),
        NSColor(calibratedRed: 0.04, green: 0.06, blue: 0.08, alpha: 1.0)
    ])!
    bg.draw(in: squircle, angle: -90)

    let glowColors = [
        CGColor(red: 0.15, green: 0.85, blue: 0.48, alpha: 0.28),
        CGColor(red: 0.10, green: 0.65, blue: 0.40, alpha: 0.0)
    ] as CFArray
    if let rg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: glowColors, locations: [0.0, 1.0]) {
        cg.drawRadialGradient(rg, startCenter: CGPoint(x: s * 0.54, y: s * 0.50), startRadius: 0, endCenter: CGPoint(x: s * 0.54, y: s * 0.50), endRadius: s * 0.44, options: [.drawsBeforeStartLocation])
    }
    cg.restoreGState()

    NSColor(calibratedWhite: 1.0, alpha: 0.15).setStroke()
    squircle.lineWidth = max(1.0, s * 0.013)
    squircle.stroke()

    // 3 sleek candlesticks (red, green, tall green)
    func candle(xFrac: CGFloat, yLow: CGFloat, yHigh: CGFloat, bLow: CGFloat, bHigh: CGFloat, color: NSColor) {
        let cx = s * xFrac
        let w = s * 0.095
        color.setStroke()
        color.setFill()
        let wick = NSBezierPath()
        wick.move(to: NSPoint(x: cx, y: s * yLow))
        wick.line(to: NSPoint(x: cx, y: s * yHigh))
        wick.lineWidth = max(1.5, s * 0.022)
        wick.lineCapStyle = .round
        wick.stroke()

        let body = NSRect(x: cx - w / 2, y: s * bLow, width: w, height: s * (bHigh - bLow))
        NSBezierPath(roundedRect: body, xRadius: s * 0.02, yRadius: s * 0.02).fill()
    }

    candle(xFrac: 0.30, yLow: 0.26, yHigh: 0.58, bLow: 0.34, bHigh: 0.50, color: NSColor(calibratedRed: 0.96, green: 0.32, blue: 0.30, alpha: 1.0))
    candle(xFrac: 0.50, yLow: 0.30, yHigh: 0.68, bLow: 0.39, bHigh: 0.60, color: NSColor(calibratedRed: 0.20, green: 0.86, blue: 0.52, alpha: 1.0))
    candle(xFrac: 0.70, yLow: 0.42, yHigh: 0.78, bLow: 0.50, bHigh: 0.71, color: NSColor(calibratedRed: 0.24, green: 0.92, blue: 0.58, alpha: 1.0))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let chunks: [(String, Int)] = [
    ("icp4", 16), ("icp5", 32), ("icp6", 64),
    ("ic07", 128), ("ic08", 256), ("ic09", 512), ("ic10", 1024),
    ("ic11", 32), ("ic12", 64), ("ic13", 256), ("ic14", 512)
]
func be32(_ v: UInt32) -> Data { var b = v.bigEndian; return Data(bytes: &b, count: 4) }

var body = Data()
var preview: Data?
for (type, px) in chunks {
    let png = renderIcon(size: px)
    if px == 1024 { preview = png }
    body.append(Data(type.utf8))
    body.append(be32(UInt32(8 + png.count)))
    body.append(png)
}
var icns = Data("icns".utf8)
icns.append(be32(UInt32(8 + body.count)))
icns.append(body)
try icns.write(to: URL(fileURLWithPath: outputIcns))
if CommandLine.arguments.count > 2, let p = preview {
    try p.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
}
