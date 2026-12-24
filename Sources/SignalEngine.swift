import Foundation

enum SignalEngine {
    static func analyze(
        symbol: IndexSymbol,
        timeframe: Timeframe,
        price: Double,
        previousClose: Double,
        candles: [Candle],
        oiProfile: OIProfileSummary? = nil,
        feedLabel: String = "Yahoo 15m",
        isLiveFeed: Bool = false,
        quoteTimestamp: Date? = nil
    ) -> IndexAnalysis {
        let closes = candles.map(\.close)
        let ema9Series = ema(values: closes, period: 9)
        let ema15Series = ema(values: closes, period: 15)

        // Detect EMA Cross 9 / 15 crossover indices (just like TradingView "EMA Cross 9 15")
        var crossIndices: [Int] = []
        var lastCrossBull: Bool? = nil
        var lastCrossIdx: Int? = nil
        if candles.count >= 2 {
            for i in 1..<candles.count {
                guard let prev9 = ema9Series[i - 1], let prev15 = ema15Series[i - 1],
                      let cur9 = ema9Series[i], let cur15 = ema15Series[i] else { continue }
                if prev9 <= prev15 && cur9 > cur15 {
                    crossIndices.append(i)
                    lastCrossBull = true
                    lastCrossIdx = i
                } else if prev9 >= prev15 && cur9 < cur15 {
                    crossIndices.append(i)
                    lastCrossBull = false
                    lastCrossIdx = i
                }
            }
        }
        let freshCross: Bool? = (lastCrossIdx != nil && (candles.count - 1 - lastCrossIdx!) <= 3) ? lastCrossBull : nil

        // Traditional Floor Pivots (Auto) from previous completed IST session
        let pivots = traditionalPivots(candles: candles, timeframe: timeframe)

        // VWAP hlc3 Session series
        let vwapData = vwapHLC3Session(candles: candles, timeframe: timeframe)

        var votes: [IndicatorVote] = []

        // 1. EMA Cross 9 / 15 (Core #1 from user's TradingView setup)
        if let e9 = ema9Series.last ?? nil, let e15 = ema15Series.last ?? nil {
            let diff = e9 - e15
            let vote: VoteDirection
            let detail: String
            if let fc = freshCross {
                vote = fc ? .bull : .bear
                detail = fc ? "Fresh Cross ↑" : "Fresh Cross ↓"
            } else if e9 > e15 {
                vote = .bull
                detail = "9 > 15 (Bull)"
            } else if e9 < e15 {
                vote = .bear
                detail = "9 < 15 (Bear)"
            } else {
                vote = .flat
                detail = "Flat"
            }
            votes.append(IndicatorVote(
                name: "EMA Cross 9/15",
                valueText: String(format: "%+.1f", diff),
                detail: detail,
                vote: vote
            ))
        } else {
            votes.append(IndicatorVote(name: "EMA Cross 9/15", valueText: "—", detail: "Need data", vote: .flat))
        }

        // 2. Pivots Traditional Auto (Core #2 from user's TradingView setup)
        if let pv = pivots {
            let diffPct = pv.p > 0 ? ((price - pv.p) / pv.p) * 100.0 : 0
            let vote: VoteDirection
            let detail: String
            if price > pv.r1 {
                vote = .bull; detail = "Above R1"
            } else if diffPct > 0.05 {
                vote = .bull; detail = "Above P"
            } else if price < pv.s1 {
                vote = .bear; detail = "Below S1"
            } else if diffPct < -0.05 {
                vote = .bear; detail = "Below P"
            } else {
                vote = .flat; detail = "Near Pivot P"
            }
            votes.append(IndicatorVote(
                name: "Pivot (Trad)",
                valueText: PriceFormatter.formatCompact(pv.p, isUSD: symbol.isUSD),
                detail: detail,
                vote: vote
            ))
        } else {
            votes.append(IndicatorVote(name: "Pivot (Trad)", valueText: "—", detail: "Need prev day", vote: .flat))
        }

        // 3. VWAP hlc3 Session (Core #3 from user's TradingView setup)
        if let lastVwap = vwapData.series.last ?? nil {
            let pct = lastVwap > 0 ? ((price - lastVwap) / lastVwap) * 100.0 : 0
            let vote: VoteDirection
            let detail: String
            if pct > 0.05 {
                vote = .bull; detail = vwapData.usedVolume ? "Above VWAP" : "Above hlc3*"
            } else if pct < -0.05 {
                vote = .bear; detail = vwapData.usedVolume ? "Below VWAP" : "Below hlc3*"
            } else {
                vote = .flat; detail = "At VWAP"
            }
            votes.append(IndicatorVote(
                name: "VWAP hlc3",
                valueText: PriceFormatter.formatCompact(lastVwap, isUSD: symbol.isUSD),
                detail: detail,
                vote: vote
            ))
        } else {
            votes.append(IndicatorVote(name: "VWAP hlc3", valueText: "—", detail: "Need data", vote: .flat))
        }

        // 4. Supertrend (10, 3) — trend confirmation
        if let st = supertrend(candles: candles, period: 10, multiplier: 3.0) {
            let vote: VoteDirection = st.bullish ? .bull : .bear
            votes.append(IndicatorVote(
                name: "Supertrend",
                valueText: PriceFormatter.formatCompact(st.level, isUSD: symbol.isUSD),
                detail: st.bullish ? "Uptrend" : "Downtrend",
                vote: vote
            ))
        } else {
            votes.append(IndicatorVote(name: "Supertrend", valueText: "—", detail: "Need data", vote: .flat))
        }

        // 5. RSI (14) — momentum filter
        if let r = rsi(closes: closes, period: 14) {
            let vote: VoteDirection
            let detail: String
            if r >= 55 && r <= 72 {
                vote = .bull; detail = "Bullish"
            } else if r > 72 {
                vote = .flat; detail = "Overbought"
            } else if r <= 45 && r >= 28 {
                vote = .bear; detail = "Bearish"
            } else if r < 28 {
                vote = .flat; detail = "Oversold"
            } else {
                vote = .flat; detail = "Sideways"
            }
            votes.append(IndicatorVote(
                name: "RSI (14)",
                valueText: String(format: "%.1f", r),
                detail: detail,
                vote: vote
            ))
        } else {
            votes.append(IndicatorVote(name: "RSI (14)", valueText: "—", detail: "Need data", vote: .flat))
        }

        // 6. OI Profile 20 (REAL live Option Chain from Dhan HQ v2 when connected!)
        if let oi = oiProfile {
            let vote: VoteDirection
            let detail: String
            if oi.pcr >= 1.15 {
                vote = .bull
                detail = "Sup \(PriceFormatter.formatCompact(oi.maxPutStrike))"
            } else if oi.pcr <= 0.85 {
                vote = .bear
                detail = "Res \(PriceFormatter.formatCompact(oi.maxCallStrike))"
            } else {
                vote = .flat
                detail = "Balanced"
            }
            votes.append(IndicatorVote(
                name: "OI Profile 20",
                valueText: String(format: "PCR %.2f", oi.pcr),
                detail: detail,
                vote: vote
            ))
        }

        let bullCount = votes.filter { $0.vote == .bull }.count
        let bearCount = votes.filter { $0.vote == .bear }.count
        let score = bullCount - bearCount

        // Core rule bonus: all 3 of user's primary setup indicators agree → clear signal
        let coreAgreeBull = votes[0].vote == .bull && votes[1].vote == .bull && votes[2].vote == .bull
        let coreAgreeBear = votes[0].vote == .bear && votes[1].vote == .bear && votes[2].vote == .bear

        let verdict: SignalVerdict
        if score >= 4 || (coreAgreeBull && score >= 3) {
            verdict = .strongBuy
        } else if score >= 2 || coreAgreeBull {
            verdict = .buy
        } else if score <= -4 || (coreAgreeBear && score <= -3) {
            verdict = .strongSell
        } else if score <= -2 || coreAgreeBear {
            verdict = .sell
        } else {
            verdict = .neutral
        }

        // Trade levels: prefer real Traditional Pivot targets when aligned, ATR fallback otherwise
        let atrVal = atr(candles: candles, period: 14) ?? 0
        var levels: TradeLevels? = nil
        if atrVal > 0 {
            let risk = atrVal * 1.5
            let sl: Double
            let t1: Double
            let t2: Double
            if verdict.isBullish {
                t1 = (pivots != nil && pivots!.r1 > price + atrVal * 0.4) ? pivots!.r1 : (price + risk * 1.5)
                t2 = (pivots != nil && pivots!.r2 > t1 + atrVal * 0.3) ? pivots!.r2 : (price + risk * 2.5)
                sl = (pivots != nil && pivots!.p < price - atrVal * 0.3 && (price - pivots!.p) < risk * 1.6) ? pivots!.p : (price - risk)
            } else if verdict.isBearish {
                t1 = (pivots != nil && pivots!.s1 < price - atrVal * 0.4) ? pivots!.s1 : (price - risk * 1.5)
                t2 = (pivots != nil && pivots!.s2 < t1 - atrVal * 0.3) ? pivots!.s2 : (price - risk * 2.5)
                sl = (pivots != nil && pivots!.p > price + atrVal * 0.3 && (pivots!.p - price) < risk * 1.6) ? pivots!.p : (price + risk)
            } else {
                // In WAIT mode, pick genuine nearest Support BELOW price & nearest Resistance ABOVE price!
                var sups: [Double] = [price - risk]
                var ress: [Double] = [price + risk]
                if let pv = pivots {
                    sups.append(contentsOf: [pv.p, pv.s1, pv.s2, pv.s3].filter { $0 < price - atrVal * 0.2 })
                    ress.append(contentsOf: [pv.p, pv.r1, pv.r2, pv.r3].filter { $0 > price + atrVal * 0.2 })
                }
                sups.sort(by: >) // closest below first
                ress.sort(by: <) // closest above first
                sl = sups.first ?? (price - risk)
                t1 = ress.first ?? (price + risk)
                t2 = ress.dropFirst().first ?? (t1 + risk)
            }
            let rPts = max(0.01, abs(price - sl))
            let t1Pts = abs(t1 - price)
            let t2Pts = abs(t2 - price)
            levels = TradeLevels(
                entry: price,
                stopLoss: sl,
                target1: t1,
                target2: t2,
                atr: atrVal,
                riskPoints: rPts,
                reward1Points: t1Pts,
                reward2Points: t2Pts,
                rr1: t1Pts / rPts,
                rr2: t2Pts / rPts
            )
        }

        // Clear plain-English BUY / SELL / WAIT action callout for the green/red/orange zone
        let rsiVal = rsi(closes: closes, period: 14)
        let actionHeadline: String
        let actionGuidance: String
        switch verdict {
        case .strongBuy:
            actionHeadline = "BUY ZONE — Look for Long / CE Entry"
            if let rv = rsiVal, rv > 72 {
                actionGuidance = "Strong uptrend, but RSI is high (\(String(format: "%.1f", rv))) — wait for a small dip near EMA 9 before buying."
            } else if freshCross == true {
                actionGuidance = "Fresh EMA 9/15 bullish cross with trend confirmation — consider entering on candle close."
            } else {
                actionGuidance = "All trend indicators aligned bullish — stay long or enter on minor pullback toward EMA 9/15."
            }
        case .buy:
            actionHeadline = "BUY BIAS — Enter Long / CE on Dip"
            actionGuidance = "Bullish setup forming (\(bullCount)/\(votes.count)). Confirm candle holds above VWAP/EMA 15 with strict SL."
        case .strongSell:
            actionHeadline = "SELL ZONE — Look for Short / PE Entry"
            if let rv = rsiVal, rv < 28 {
                actionGuidance = "Strong downtrend, but RSI is oversold (\(String(format: "%.1f", rv))) — wait for a small bounce near EMA 9."
            } else if freshCross == false {
                actionGuidance = "Fresh EMA 9/15 bearish cross with trend confirmation — consider shorting on candle close."
            } else {
                actionGuidance = "All trend indicators aligned bearish — stay short or enter on weak pullback toward EMA 9/15."
            }
        case .sell:
            actionHeadline = "SELL BIAS — Enter Short / PE on Bounce"
            actionGuidance = "Bearish setup forming (\(bearCount)/\(votes.count)). Confirm candle stays below VWAP/EMA 15 with strict SL."
        case .neutral:
            actionHeadline = "WAIT — No Clear Entry (Stay Sidelines)"
            actionGuidance = "Mixed/choppy signals (\(bullCount) Bull / \(bearCount) Bear). Wait for a clean EMA 9/15 cross or Pivot break."
        }

        let change = price - previousClose
        let changePct = previousClose > 0 ? (change / previousClose) * 100.0 : 0

        return IndexAnalysis(
            symbol: symbol,
            timeframe: timeframe,
            price: price,
            previousClose: previousClose,
            change: change,
            changePercent: changePct,
            candles: candles,
            ema9: ema9Series,
            ema15: ema15Series,
            emaCrossIndices: crossIndices,
            freshCrossBull: freshCross,
            vwapSeries: vwapData.series,
            vwapUsesVolume: vwapData.usedVolume,
            pivots: pivots,
            oiProfile: oiProfile,
            feedLabel: feedLabel,
            isLiveFeed: isLiveFeed,
            verdict: verdict,
            actionHeadline: actionHeadline,
            actionGuidance: actionGuidance,
            score: score,
            bullishCount: bullCount,
            bearishCount: bearCount,
            votes: votes,
            levels: levels,
            quoteTimestamp: quoteTimestamp,
            updatedAt: Date()
        )
    }

    // MARK: - Indicators

    private static func ema(values: [Double], period: Int) -> [Double?] {
        guard values.count >= period, period > 0 else {
            return Array(repeating: nil, count: values.count)
        }
        var result: [Double?] = Array(repeating: nil, count: values.count)
        let seed = values[0..<period].reduce(0, +) / Double(period)
        result[period - 1] = seed
        let k = 2.0 / Double(period + 1)
        var prev = seed
        for i in period..<values.count {
            let cur = (values[i] - prev) * k + prev
            result[i] = cur
            prev = cur
        }
        return result
    }

    private static func traditionalPivots(candles: [Candle], timeframe: Timeframe) -> PivotLevels? {
        guard candles.count >= 4 else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .current

        let ref: (h: Double, l: Double, c: Double)?
        if timeframe == .d1 {
            let prev = candles[candles.count - 2]
            ref = (h: prev.high, l: prev.low, c: prev.close)
        } else {
            // Group by IST calendar day and use previous completed session
            var grouped: [Date: [Candle]] = [:]
            for c in candles {
                let day = cal.startOfDay(for: c.time)
                grouped[day, default: []].append(c)
            }
            let days = grouped.keys.sorted()
            if days.count >= 2 {
                let prevDay = days[days.count - 2]
                let session = grouped[prevDay]!
                let h = session.map(\.high).max() ?? 0
                let l = session.map(\.low).min() ?? 0
                let c = session.last!.close
                ref = (h: h, l: l, c: c)
            } else {
                // Fallback for 1m (range=1d): use earlier session portion
                let earlier = Array(candles.prefix(max(2, candles.count / 2)))
                ref = (h: earlier.map(\.high).max() ?? 0, l: earlier.map(\.low).min() ?? 0, c: earlier.last!.close)
            }
        }

        guard let r = ref, r.h > 0, r.l > 0 else { return nil }
        let p = (r.h + r.l + r.c) / 3.0
        let range = r.h - r.l
        return PivotLevels(
            p: p,
            r1: 2.0 * p - r.l,
            r2: p + range,
            r3: r.h + 2.0 * (p - r.l),
            s1: 2.0 * p - r.h,
            s2: p - range,
            s3: r.l - 2.0 * (r.h - p)
        )
    }

    private static func vwapHLC3Session(candles: [Candle], timeframe: Timeframe) -> (series: [Double?], usedVolume: Bool) {
        guard !candles.isEmpty else { return ([], false) }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .current

        var out: [Double?] = Array(repeating: nil, count: candles.count)
        let totalVolAll = candles.reduce(0.0) { $0 + $1.volume }
        let hasVolume = totalVolAll > 0

        var currentDay: Date? = nil
        var cumPV = 0.0
        var cumV = 0.0
        var cumTP = 0.0
        var count = 0

        for (i, c) in candles.enumerated() {
            let day = timeframe == .d1 ? cal.date(from: cal.dateComponents([.year, .month], from: c.time)) : cal.startOfDay(for: c.time)
            if day != currentDay {
                currentDay = day
                cumPV = 0; cumV = 0; cumTP = 0; count = 0
            }
            let hlc3 = (c.high + c.low + c.close) / 3.0
            if hasVolume && c.volume > 0 {
                cumPV += hlc3 * c.volume
                cumV += c.volume
                out[i] = cumV > 0 ? (cumPV / cumV) : hlc3
            } else {
                cumTP += hlc3
                count += 1
                out[i] = cumTP / Double(count)
            }
        }
        return (series: out, usedVolume: hasVolume)
    }

    private static func rsi(closes: [Double], period: Int) -> Double? {
        guard closes.count > period else { return nil }
        var gains = 0.0
        var losses = 0.0
        for i in 1...period {
            let d = closes[i] - closes[i - 1]
            if d >= 0 { gains += d } else { losses -= d }
        }
        var avgGain = gains / Double(period)
        var avgLoss = losses / Double(period)
        for i in (period + 1)..<closes.count {
            let d = closes[i] - closes[i - 1]
            let g = d > 0 ? d : 0
            let l = d < 0 ? -d : 0
            avgGain = (avgGain * Double(period - 1) + g) / Double(period)
            avgLoss = (avgLoss * Double(period - 1) + l) / Double(period)
        }
        if avgLoss == 0 { return 100 }
        return 100.0 - (100.0 / (1.0 + avgGain / avgLoss))
    }

    private static func atrSeries(candles: [Candle], period: Int) -> [Double?] {
        guard candles.count > period else { return Array(repeating: nil, count: candles.count) }
        var tr: [Double] = [candles[0].high - candles[0].low]
        for i in 1..<candles.count {
            let c = candles[i]
            let pc = candles[i - 1].close
            tr.append(max(c.high - c.low, max(abs(c.high - pc), abs(c.low - pc))))
        }
        var out: [Double?] = Array(repeating: nil, count: candles.count)
        var prev = tr[0..<period].reduce(0, +) / Double(period)
        out[period - 1] = prev
        for i in period..<candles.count {
            prev = (prev * Double(period - 1) + tr[i]) / Double(period)
            out[i] = prev
        }
        return out
    }

    private static func atr(candles: [Candle], period: Int) -> Double? {
        atrSeries(candles: candles, period: period).last ?? nil
    }

    private static func supertrend(candles: [Candle], period: Int, multiplier: Double) -> (level: Double, bullish: Bool)? {
        guard candles.count > period + 2 else { return nil }
        let atrs = atrSeries(candles: candles, period: period)
        var finalUpper = 0.0
        var finalLower = 0.0
        var bullish = true
        var initialized = false

        for i in period..<candles.count {
            guard let a = atrs[i] else { continue }
            let hl2 = (candles[i].high + candles[i].low) * 0.5
            let basicUpper = hl2 + multiplier * a
            let basicLower = hl2 - multiplier * a
            let prevClose = candles[i - 1].close

            if !initialized {
                finalUpper = basicUpper
                finalLower = basicLower
                bullish = candles[i].close >= hl2
                initialized = true
                continue
            }

            finalUpper = (basicUpper < finalUpper || prevClose > finalUpper) ? basicUpper : finalUpper
            finalLower = (basicLower > finalLower || prevClose < finalLower) ? basicLower : finalLower

            if bullish && candles[i].close < finalLower {
                bullish = false
            } else if !bullish && candles[i].close > finalUpper {
                bullish = true
            }
        }
        guard initialized else { return nil }
        return (level: bullish ? finalLower : finalUpper, bullish: bullish)
    }
}
