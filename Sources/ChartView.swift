import AppKit

final class ChartView: NSView {
    private var analysis: IndexAnalysis?

    override var isFlipped: Bool { false }

    func update(analysis: IndexAnalysis?) {
        self.analysis = analysis
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        guard let analysis = analysis, analysis.candles.count >= 4 else {
            let msg = "Waiting for market candles…"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 11.5),
                .foregroundColor: NSColor.tertiaryLabelColor
            ]
            let size = (msg as NSString).size(withAttributes: attrs)
            (msg as NSString).draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attrs)
            return
        }

        let visibleCount = min(48, analysis.candles.count)
        let startIdx = analysis.candles.count - visibleCount
        let candles = Array(analysis.candles[startIdx...])
        let ema9 = Array(analysis.ema9[startIdx...])
        let ema15 = Array(analysis.ema15[startIdx...])
        let vwap = Array(analysis.vwapSeries[startIdx...])

        let rect = bounds.insetBy(dx: 8, dy: 12)
        var minP = candles.map(\.low).min() ?? 0
        var maxP = candles.map(\.high).max() ?? 1
        for v in ema9.compactMap({ $0 }) + ema15.compactMap({ $0 }) + vwap.compactMap({ $0 }) {
            minP = min(minP, v)
            maxP = max(maxP, v)
        }
        // Include Pivot P if reasonably close to current range
        if let pv = analysis.pivots {
            let span = max(1.0, maxP - minP)
            if pv.p >= minP - span * 0.45 && pv.p <= maxP + span * 0.45 {
                minP = min(minP, pv.p)
                maxP = max(maxP, pv.p)
            }
        }
        let pad = max(0.01, (maxP - minP) * 0.12)
        minP -= pad
        maxP += pad
        let range = max(0.01, maxP - minP)

        func yFor(_ price: Double) -> CGFloat {
            rect.minY + CGFloat((price - minP) / range) * rect.height
        }

        // Subtle gridlines
        ctx.setStrokeColor(NSColor.separatorColor.withAlphaComponent(isDark ? 0.22 : 0.16).cgColor)
        ctx.setLineWidth(0.75)
        for frac in [0.25, 0.5, 0.75] as [CGFloat] {
            let y = rect.minY + rect.height * frac
            ctx.move(to: CGPoint(x: rect.minX, y: y))
            ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        ctx.strokePath()

        // Traditional Pivot lines (orange P, subtle R1/S1 matching user's TradingView chart!)
        if let pv = analysis.pivots {
            drawPivotLine(ctx: ctx, rect: rect, y: yFor(pv.p), label: "P", color: .systemOrange, dashed: false)
            if pv.r1 >= minP && pv.r1 <= maxP {
                drawPivotLine(ctx: ctx, rect: rect, y: yFor(pv.r1), label: "R1", color: .systemRed.withAlphaComponent(0.65), dashed: true)
            }
            if pv.s1 >= minP && pv.s1 <= maxP {
                drawPivotLine(ctx: ctx, rect: rect, y: yFor(pv.s1), label: "S1", color: .systemGreen.withAlphaComponent(0.65), dashed: true)
            }
        }

        // Candlesticks
        let slotW = rect.width / CGFloat(candles.count)
        let bodyW = max(2.2, min(6.0, slotW * 0.62))

        for (i, c) in candles.enumerated() {
            let cx = rect.minX + (CGFloat(i) + 0.5) * slotW
            let bull = c.close >= c.open
            let color = (bull ? NSColor.systemGreen : NSColor.systemRed).withAlphaComponent(isDark ? 0.92 : 0.85)
            ctx.setStrokeColor(color.cgColor)
            ctx.setFillColor(color.cgColor)

            ctx.setLineWidth(1.0)
            ctx.move(to: CGPoint(x: cx, y: yFor(c.low)))
            ctx.addLine(to: CGPoint(x: cx, y: yFor(c.high)))
            ctx.strokePath()

            let yOpen = yFor(c.open)
            let yClose = yFor(c.close)
            let bodyMinY = min(yOpen, yClose)
            let bodyH = max(1.3, abs(yClose - yOpen))
            ctx.fill(CGRect(x: cx - bodyW / 2, y: bodyMinY, width: bodyW, height: bodyH))
        }

        // VWAP hlc3 line (dark slate / crisp light line matching user's TradingView VWAP)
        let vwapColor = isDark ? NSColor.white.withAlphaComponent(0.75) : NSColor(calibratedWhite: 0.15, alpha: 0.85)
        drawLine(ctx: ctx, rect: rect, slotW: slotW, values: vwap, yFor: yFor, color: vwapColor, width: 1.35)

        // EMA 15 (GREEN — exact match to user's TradingView "EMA Cross 9 15")
        drawLine(ctx: ctx, rect: rect, slotW: slotW, values: ema15, yFor: yFor,
                 color: NSColor.systemGreen, width: 1.4)

        // EMA 9 (ORANGE — exact match to user's TradingView "EMA Cross 9 15")
        drawLine(ctx: ctx, rect: rect, slotW: slotW, values: ema9, yFor: yFor,
                 color: NSColor.systemOrange, width: 1.45)

        // Blue Cross Marker dots where EMA 9 crossed EMA 15 (exact match to TradingView!)
        for absIdx in analysis.emaCrossIndices where absIdx >= startIdx {
            let localIdx = absIdx - startIdx
            guard let crossVal = ema9[localIdx] else { continue }
            let cx = rect.minX + (CGFloat(localIdx) + 0.5) * slotW
            let cy = yFor(crossVal)
            ctx.setFillColor(NSColor.systemBlue.cgColor)
            ctx.setStrokeColor((isDark ? NSColor.black : NSColor.white).cgColor)
            ctx.setLineWidth(1.2)
            let dotRect = CGRect(x: cx - 3.5, y: cy - 3.5, width: 7, height: 7)
            ctx.fillEllipse(in: dotRect)
            ctx.strokeEllipse(in: dotRect)
        }

        // Last price dashed line
        let lastY = yFor(analysis.price)
        let lineColor = analysis.verdict.isBullish ? NSColor.systemGreen : (analysis.verdict.isBearish ? NSColor.systemRed : NSColor.secondaryLabelColor)
        ctx.saveGState()
        ctx.setStrokeColor(lineColor.withAlphaComponent(0.6).cgColor)
        ctx.setLineWidth(1.0)
        ctx.setLineDash(phase: 0, lengths: [3, 3])
        ctx.move(to: CGPoint(x: rect.minX, y: lastY))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: lastY))
        ctx.strokePath()
        ctx.restoreGState()

        // Legend matching exact TradingView colors
        let a9: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8.8, weight: .bold), .foregroundColor: NSColor.systemOrange]
        let a15: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8.8, weight: .bold), .foregroundColor: NSColor.systemGreen]
        let aX: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8.8, weight: .bold), .foregroundColor: NSColor.systemBlue]
        let aV: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 8.8, weight: .bold), .foregroundColor: vwapColor]
        ("EMA9" as NSString).draw(at: NSPoint(x: rect.minX + 2, y: rect.maxY - 9), withAttributes: a9)
        ("EMA15" as NSString).draw(at: NSPoint(x: rect.minX + 34, y: rect.maxY - 9), withAttributes: a15)
        ("●X" as NSString).draw(at: NSPoint(x: rect.minX + 70, y: rect.maxY - 9), withAttributes: aX)
        ("VWAP" as NSString).draw(at: NSPoint(x: rect.minX + 90, y: rect.maxY - 9), withAttributes: aV)
    }

    private func drawPivotLine(ctx: CGContext, rect: NSRect, y: CGFloat, label: String, color: NSColor, dashed: Bool) {
        guard y >= rect.minY && y <= rect.maxY else { return }
        ctx.saveGState()
        ctx.setStrokeColor(color.withAlphaComponent(0.72).cgColor)
        ctx.setLineWidth(1.0)
        if dashed { ctx.setLineDash(phase: 0, lengths: [4, 3]) }
        ctx.move(to: CGPoint(x: rect.minX, y: y))
        ctx.addLine(to: CGPoint(x: rect.maxX, y: y))
        ctx.strokePath()
        ctx.restoreGState()

        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 8.5, weight: .bold),
            .foregroundColor: color
        ]
        (label as NSString).draw(at: NSPoint(x: rect.minX + 2, y: y + 1), withAttributes: attrs)
    }

    private func drawLine(ctx: CGContext, rect: NSRect, slotW: CGFloat, values: [Double?],
                          yFor: (Double) -> CGFloat, color: NSColor, width: CGFloat) {
        let path = CGMutablePath()
        var started = false
        for (i, v) in values.enumerated() {
            guard let val = v else { continue }
            let pt = CGPoint(x: rect.minX + (CGFloat(i) + 0.5) * slotW, y: yFor(val))
            if !started {
                path.move(to: pt)
                started = true
            } else {
                path.addLine(to: pt)
            }
        }
        guard started else { return }
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.strokePath()
        ctx.restoreGState()
    }
}
