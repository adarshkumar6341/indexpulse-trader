import Foundation

final class MarketDataClient {
    private let session: URLSession
    private var goldCandleCache: [String: (fetchedAt: Date, candles: [Candle], prevClose: Double)] = [:]
    private var mcCandleCache: [String: (fetchedAt: Date, candles: [Candle])] = [:]
    private let cacheLock = NSLock()

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
    }

    func fetchAll(timeframe: Timeframe, completion: @escaping ([IndexSymbol: IndexAnalysis], String?) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var results: [IndexSymbol: IndexAnalysis] = [:]
        var firstError: String?

        for sym in IndexSymbol.indianIndices {
            group.enter()
            fetchIndianLive(symbol: sym, timeframe: timeframe) { [weak self] res in
                switch res {
                case .success(let analysis):
                    lock.lock(); results[sym] = analysis; lock.unlock()
                    group.leave()
                case .failure:
                    // Graceful fallback to Yahoo only if Moneycontrol is temporarily unreachable
                    self?.fetch(symbol: sym, timeframe: timeframe) { yRes in
                        lock.lock()
                        switch yRes {
                        case .success(let a): results[sym] = a
                        case .failure(let err): if firstError == nil { firstError = err.localizedDescription }
                        }
                        lock.unlock()
                        group.leave()
                    }
                }
            }
        }

        group.notify(queue: .main) {
            completion(results, firstError)
        }
    }

    // Real-time FREE Indian index feed (NIFTY, BANKNIFTY, SENSEX) via Moneycontrol — ~2s lag, exact day % change!
    func fetchIndianLive(symbol: IndexSymbol, timeframe: Timeframe, completion: @escaping (Result<IndexAnalysis, Error>) -> Void) {
        guard let mcSym = symbol.mcSymbol,
              let quoteURL = URL(string: "https://priceapi.moneycontrol.com/pricefeed/notapplicable/inidicesindia/\(mcSym)") else {
            completion(.failure(NSError(domain: "MC", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid MC symbol"])))
            return
        }

        let g = DispatchGroup()
        let l = NSLock()
        var livePrice: Double?
        var prevClose: Double?
        var quoteDate: Date?
        var candles: [Candle] = []
        var firstErr: Error?

        // 1. Live spot quote + exact previous close
        g.enter()
        var qReq = URLRequest(url: quoteURL)
        qReq.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/126.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
        qReq.setValue("application/json", forHTTPHeaderField: "Accept")
        qReq.setValue("https://www.moneycontrol.com/", forHTTPHeaderField: "Referer")
        session.dataTask(with: qReq) { data, _, err in
            l.lock()
            if let err = err {
                firstErr = err
            } else if let data = data,
                      let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                      let d = root["data"] as? [String: Any] {
                if let pStr = d["pricecurrent"] as? String, let p = Double(pStr.replacingOccurrences(of: ",", with: "")) {
                    livePrice = p
                }
                if let pcStr = d["priceprevclose"] as? String, let pc = Double(pcStr.replacingOccurrences(of: ",", with: "")) {
                    prevClose = pc
                }
                if let upd = d["lastupd"] as? String {
                    let df = DateFormatter()
                    df.timeZone = TimeZone(identifier: "Asia/Kolkata")
                    df.dateFormat = "yyyy-MM-dd HH:mm:ss"
                    quoteDate = df.date(from: upd)
                }
            }
            l.unlock()
            g.leave()
        }.resume()

        // 2. Live candles (cached 8s so 0.5s spot polling stays ultra-fast & gentle)
        let cKey = "\(mcSym)_\(timeframe.mcResolution)"
        cacheLock.lock()
        let cached = mcCandleCache[cKey]
        cacheLock.unlock()

        if let c = cached, Date().timeIntervalSince(c.fetchedAt) < 8.0, !c.candles.isEmpty {
            candles = c.candles
        } else {
            let to = Int(Date().timeIntervalSince1970)
            let fr = Int(Date().timeIntervalSince1970 - timeframe.mcLookbackSeconds)
            if let cURL = URL(string: "https://priceapi.moneycontrol.com/techCharts/indianMarket/index/history?symbol=\(mcSym)&resolution=\(timeframe.mcResolution)&from=\(fr)&to=\(to)&countback=160&currencyCode=INR") {
                g.enter()
                var cReq = URLRequest(url: cURL)
                cReq.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/126.0 Safari/537.36", forHTTPHeaderField: "User-Agent")
                cReq.setValue("application/json", forHTTPHeaderField: "Accept")
                cReq.setValue("https://www.moneycontrol.com/", forHTTPHeaderField: "Referer")
                session.dataTask(with: cReq) { [weak self] data, _, err in
                    l.lock()
                    if let data = data,
                       let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                       (j["s"] as? String) == "ok",
                       let ts = j["t"] as? [Any],
                       let os = j["o"] as? [Any],
                       let hs = j["h"] as? [Any],
                       let ls = j["l"] as? [Any],
                       let cs = j["c"] as? [Any] {
                        let vs = (j["v"] as? [Any]) ?? []
                        let n = min(ts.count, min(os.count, min(hs.count, min(ls.count, cs.count))))
                        var parsed: [Candle] = []
                        parsed.reserveCapacity(n)
                        for i in 0..<n {
                            guard let t = Self.asDouble(ts[i]),
                                  let o = Self.asDouble(os[i]),
                                  let h = Self.asDouble(hs[i]),
                                  let lo = Self.asDouble(ls[i]),
                                  let c = Self.asDouble(cs[i]) else { continue }
                            let v = i < vs.count ? (Self.asDouble(vs[i]) ?? 0) : 0
                            parsed.append(Candle(time: Date(timeIntervalSince1970: t), open: o, high: h, low: lo, close: c, volume: v))
                        }
                        if !parsed.isEmpty {
                            candles = parsed
                            self?.cacheLock.lock()
                            self?.mcCandleCache[cKey] = (Date(), parsed)
                            self?.cacheLock.unlock()
                        }
                    } else if let old = cached?.candles, !old.isEmpty {
                        candles = old
                    } else if let err = err, firstErr == nil {
                        firstErr = err
                    }
                    l.unlock()
                    g.leave()
                }.resume()
            }
        }

        g.notify(queue: .main) {
            guard let price = livePrice ?? candles.last?.close, !candles.isEmpty else {
                completion(.failure(firstErr ?? NSError(domain: "MC", code: -2, userInfo: [NSLocalizedDescriptionKey: "No live MC data"])))
                return
            }
            var patched = candles
            var last = patched.removeLast()
            last = Candle(time: last.time, open: last.open, high: max(last.high, price), low: min(last.low, price), close: price, volume: last.volume)
            patched.append(last)

            let prev = prevClose ?? patched.first?.open ?? price
            let analysis = SignalEngine.analyze(
                symbol: symbol,
                timeframe: timeframe,
                price: price,
                previousClose: prev,
                candles: patched,
                oiProfile: nil,
                feedLabel: "LIVE MC",
                isLiveFeed: true,
                quoteTimestamp: quoteDate ?? Date()
            )
            completion(.success(analysis))
        }
    }

    // Real-time XAU/USD spot price (api.gold-api.com) + basis-aligned GC=F candles (Yahoo)
    func fetchGoldLive(timeframe: Timeframe, completion: @escaping (Result<IndexAnalysis, Error>) -> Void) {
        let group = DispatchGroup()
        var spotPrice: Double?
        var spotTime: Date?
        var candles: [Candle] = []
        var prevClose: Double = 0
        var fetchErr: Error?
        let l = NSLock()

        // 1. Live XAU/USD spot
        if let spotURL = URL(string: "https://api.gold-api.com/price/XAU") {
            group.enter()
            var req = URLRequest(url: spotURL)
            req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            session.dataTask(with: req) { data, _, err in
                l.lock()
                if let err = err {
                    fetchErr = err
                } else if let data = data,
                          let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                          let p = Self.asDouble(json["price"] ?? NSNull()) {
                    spotPrice = p
                    if let iso = json["updatedAt"] as? String {
                        let f = ISO8601DateFormatter()
                        spotTime = f.date(from: iso) ?? Date()
                    } else {
                        spotTime = Date()
                    }
                }
                l.unlock()
                group.leave()
            }.resume()
        }

        // 2. GC=F candles (cached 20s for fast ticks without spamming Yahoo)
        let key = "GCF_\(timeframe.rawValue)"
        cacheLock.lock()
        let cached = goldCandleCache[key]
        cacheLock.unlock()

        if let c = cached, Date().timeIntervalSince(c.fetchedAt) < 20.0, !c.candles.isEmpty {
            candles = c.candles
            prevClose = c.prevClose
        } else {
            group.enter()
            fetch(symbol: .gold, timeframe: timeframe) { [weak self] res in
                l.lock()
                switch res {
                case .success(let a):
                    candles = a.candles
                    prevClose = a.previousClose
                    self?.cacheLock.lock()
                    self?.goldCandleCache[key] = (Date(), a.candles, a.previousClose)
                    self?.cacheLock.unlock()
                case .failure(let err):
                    if let old = cached, !old.candles.isEmpty {
                        candles = old.candles
                        prevClose = old.prevClose
                    } else if fetchErr == nil {
                        fetchErr = err
                    }
                }
                l.unlock()
                group.leave()
            }
        }

        group.notify(queue: .main) {
            guard let finalPrice = spotPrice ?? candles.last?.close else {
                completion(.failure(fetchErr ?? NSError(domain: "Gold", code: -1, userInfo: [NSLocalizedDescriptionKey: "No Gold quote"])))
                return
            }

            var aligned = candles
            var adjPrev = prevClose > 0 ? prevClose : finalPrice
            // Align futures candles smoothly to XAU/USD spot price (removes COMEX basis gap)
            if let lastFut = candles.last?.close, let spot = spotPrice {
                let basis = spot - lastFut
                if abs(basis) < 120 {
                    aligned = candles.map {
                        Candle(time: $0.time, open: $0.open + basis, high: $0.high + basis, low: $0.low + basis, close: $0.close + basis, volume: $0.volume)
                    }
                    adjPrev = prevClose + basis
                }
            }
            if !aligned.isEmpty {
                var last = aligned.removeLast()
                last = Candle(time: last.time, open: last.open, high: max(last.high, finalPrice), low: min(last.low, finalPrice), close: finalPrice, volume: last.volume)
                aligned.append(last)
            }

            let isLive = spotPrice != nil
            let analysis = SignalEngine.analyze(
                symbol: .gold,
                timeframe: timeframe,
                price: finalPrice,
                previousClose: adjPrev,
                candles: aligned,
                oiProfile: nil,
                feedLabel: isLive ? "XAU LIVE" : "GC=F 10m",
                isLiveFeed: isLive,
                quoteTimestamp: spotTime ?? Date()
            )
            completion(.success(analysis))
        }
    }

    func fetch(symbol: IndexSymbol, timeframe: Timeframe, completion: @escaping (Result<IndexAnalysis, Error>) -> Void) {
        let urlStr = "https://query1.finance.yahoo.com/v8/finance/chart/\(symbol.encodedSymbol)?interval=\(timeframe.rawValue)&range=\(timeframe.yahooRange)"
        guard let url = URL(string: urlStr) else {
            completion(.failure(NSError(domain: "IndexPulse", code: -1, userInfo: [NSLocalizedDescriptionKey: "Invalid URL"])))
            return
        }

        var req = URLRequest(url: url)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")

        session.dataTask(with: req) { data, response, error in
            if let error = error {
                completion(.failure(error))
                return
            }
            guard let data = data else {
                completion(.failure(NSError(domain: "IndexPulse", code: -2, userInfo: [NSLocalizedDescriptionKey: "Empty response"])))
                return
            }

            do {
                guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let chart = root["chart"] as? [String: Any],
                      let resArr = chart["result"] as? [[String: Any]],
                      let first = resArr.first,
                      let meta = first["meta"] as? [String: Any] else {
                    throw NSError(domain: "IndexPulse", code: -3, userInfo: [NSLocalizedDescriptionKey: "Unexpected quote format"])
                }

                let timestamps = (first["timestamp"] as? [Double]) ?? []
                let indicators = first["indicators"] as? [String: Any]
                let quotes = (indicators?["quote"] as? [[String: Any]])?.first
                let opens = (quotes?["open"] as? [Any]) ?? []
                let highs = (quotes?["high"] as? [Any]) ?? []
                let lows = (quotes?["low"] as? [Any]) ?? []
                let closes = (quotes?["close"] as? [Any]) ?? []
                let vols = (quotes?["volume"] as? [Any]) ?? []

                var candles: [Candle] = []
                let count = min(timestamps.count, min(opens.count, min(highs.count, min(lows.count, closes.count))))
                for i in 0..<count {
                    guard let o = Self.asDouble(opens[i]),
                          let h = Self.asDouble(highs[i]),
                          let l = Self.asDouble(lows[i]),
                          let c = Self.asDouble(closes[i]) else { continue }
                    let v = i < vols.count ? (Self.asDouble(vols[i]) ?? 0) : 0
                    candles.append(Candle(time: Date(timeIntervalSince1970: timestamps[i]), open: o, high: h, low: l, close: c, volume: v))
                }

                let price = (meta["regularMarketPrice"] as? Double) ?? candles.last?.close ?? 0
                let prevClose = (meta["chartPreviousClose"] as? Double)
                    ?? (meta["previousClose"] as? Double)
                    ?? candles.first?.open
                    ?? price

                let marketTime: Date? = (meta["regularMarketTime"] as? Double).map { Date(timeIntervalSince1970: $0) }
                let analysis = SignalEngine.analyze(
                    symbol: symbol,
                    timeframe: timeframe,
                    price: price,
                    previousClose: prevClose,
                    candles: candles,
                    quoteTimestamp: marketTime
                )
                completion(.success(analysis))
            } catch {
                completion(.failure(error))
            }
        }.resume()
    }

    private static func asDouble(_ val: Any) -> Double? {
        if let d = val as? Double { return d.isFinite ? d : nil }
        if let n = val as? NSNumber { return n.doubleValue.isFinite ? n.doubleValue : nil }
        return nil
    }
}
