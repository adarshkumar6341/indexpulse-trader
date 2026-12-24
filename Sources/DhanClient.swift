import Foundation

struct DhanLiveQuote {
    let lastPrice: Double
    let open: Double
    let high: Double
    let low: Double
    let prevClose: Double
}

final class DhanClient {
    private let baseURL = "https://api.dhan.co/v2"
    private let session: URLSession

    private var candleCache: [String: (fetchedAt: Date, candles: [Candle])] = [:]
    private var expiryCache: [IndexSymbol: (dayKey: String, expiry: String)] = [:]
    private var oiCache: [IndexSymbol: (fetchedAt: Date, profile: OIProfileSummary)] = [:]
    private var lastOhlcAt: Date = .distantPast
    private var lastOiAt: Date = .distantPast
    private var backoffUntil: Date = .distantPast
    private var isFetching = false
    private let lock = NSLock()

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 8
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        session = URLSession(configuration: cfg)
    }

    func clearCaches() {
        lock.lock()
        candleCache.removeAll()
        expiryCache.removeAll()
        oiCache.removeAll()
        backoffUntil = .distantPast
        lock.unlock()
    }

    // MARK: - Connection Test

    func testConnection(clientId: String, accessToken: String, completion: @escaping (Result<String, Error>) -> Void) {
        let body: [String: Any] = ["IDX_I": [13, 25, 51]]
        post(path: "/marketfeed/ohlc", body: body, clientId: clientId, accessToken: accessToken) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let json):
                    if let data = json["data"] as? [String: Any],
                       let idx = data["IDX_I"] as? [String: Any],
                       let nifty = idx["13"] as? [String: Any],
                       let ltp = Self.num(nifty["last_price"]) {
                        self.lock.lock(); self.lastOhlcAt = Date(); self.backoffUntil = .distantPast; self.lock.unlock()
                        completion(.success("Connected! NIFTY LIVE: \(PriceFormatter.format(ltp))"))
                    } else {
                        let msg = Self.extractDhanError(from: json, httpCode: 200)
                        completion(.failure(NSError(domain: "Dhan", code: -2, userInfo: [NSLocalizedDescriptionKey: msg])))
                    }
                case .failure(let err):
                    let ns = err as NSError
                    if ns.code == 429 {
                        self.lock.lock(); self.backoffUntil = Date().addingTimeInterval(15); self.lock.unlock()
                    }
                    completion(.failure(err))
                }
            }
        }
    }

    // MARK: - Full Live Fetch (OHLC + Cached Candles + Cached Option Chain OI)

    func fetchAll(timeframe: Timeframe, selectedSymbol: IndexSymbol, completion: @escaping ([IndexSymbol: IndexAnalysis], String?) -> Void) {
        let clientId = AppSettings.shared.dhanClientId
        let token = AppSettings.shared.dhanAccessToken
        guard !clientId.isEmpty, !token.isEmpty else {
            completion([:], "Dhan API credentials not set")
            return
        }

        lock.lock()
        if isFetching {
            lock.unlock()
            return
        }
        let nowCheck = Date()
        if nowCheck < backoffUntil {
            let waitSec = Int(ceil(backoffUntil.timeIntervalSince(nowCheck)))
            lock.unlock()
            completion([:], "Dhan rate limit cooldown (\(waitSec)s)…")
            return
        }
        if nowCheck.timeIntervalSince(lastOhlcAt) < 1.05 {
            lock.unlock()
            return
        }
        isFetching = true
        lastOhlcAt = nowCheck
        lock.unlock()

        // 1. Live spot + prev close for ALL 3 Indian indices in a single fast request
        let ohlcBody: [String: Any] = ["IDX_I": IndexSymbol.indianIndices.compactMap(\.dhanSecurityId)]
        post(path: "/marketfeed/ohlc", body: ohlcBody, clientId: clientId, accessToken: token) { [weak self] qRes in
            guard let self = self else { return }
            switch qRes {
            case .failure(let err):
                let ns = err as NSError
                self.lock.lock()
                self.isFetching = false
                if ns.code == 429 {
                    self.backoffUntil = Date().addingTimeInterval(15)
                }
                self.lock.unlock()
                DispatchQueue.main.async { completion([:], "Dhan: \(err.localizedDescription)") }
            case .success(let json):
                guard let data = json["data"] as? [String: Any],
                      let idxMap = data["IDX_I"] as? [String: Any] else {
                    let msg = Self.extractDhanError(from: json, httpCode: 200)
                    self.lock.lock(); self.isFetching = false; self.lock.unlock()
                    DispatchQueue.main.async { completion([:], msg) }
                    return
                }

                var quotes: [IndexSymbol: DhanLiveQuote] = [:]
                for sym in IndexSymbol.indianIndices {
                    if let key = sym.dhanSecurityIdString,
                       let entry = idxMap[key] as? [String: Any],
                       let ltp = Self.num(entry["last_price"]) {
                        let ohlc = entry["ohlc"] as? [String: Any]
                        let o = Self.num(ohlc?["open"]) ?? ltp
                        let h = Self.num(ohlc?["high"]) ?? ltp
                        let l = Self.num(ohlc?["low"]) ?? ltp
                        let c = Self.num(ohlc?["close"]) ?? ltp
                        quotes[sym] = DhanLiveQuote(lastPrice: ltp, open: o, high: h, low: l, prevClose: c)
                    }
                }

                let group = DispatchGroup()
                var candlesBySym: [IndexSymbol: [Candle]] = [:]
                var oiBySym: [IndexSymbol: OIProfileSummary] = [:]
                var firstErr: String?
                let outLock = NSLock()

                // 2. Candles (cached 20s; staggered slightly so we never burst Dhan endpoints simultaneously)
                var missingIdx = 0
                for sym in IndexSymbol.indianIndices {
                    let cacheKey = "\(sym.rawValue)_\(timeframe.rawValue)"
                    self.lock.lock()
                    let cached = self.candleCache[cacheKey]
                    self.lock.unlock()

                    if let c = cached, Date().timeIntervalSince(c.fetchedAt) < 20.0, !c.candles.isEmpty {
                        outLock.lock(); candlesBySym[sym] = c.candles; outLock.unlock()
                    } else {
                        let delay = Double(missingIdx) * 0.35
                        missingIdx += 1
                        group.enter()
                        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + delay) {
                            self.fetchCandles(symbol: sym, timeframe: timeframe, clientId: clientId, accessToken: token) { cRes in
                                outLock.lock()
                                switch cRes {
                                case .success(let list):
                                    candlesBySym[sym] = list
                                    self.lock.lock(); self.candleCache[cacheKey] = (Date(), list); self.lock.unlock()
                                case .failure(let e):
                                    if let old = cached?.candles, !old.isEmpty {
                                        candlesBySym[sym] = old
                                    } else if firstErr == nil {
                                        firstErr = e.localizedDescription
                                    }
                                }
                                outLock.unlock()
                                group.leave()
                            }
                        }
                    }
                }

                // 3. Real Option Chain OI Profile 20 for the SELECTED Indian symbol (skip Gold)
                let oiSym: IndexSymbol? = selectedSymbol.isGold ? nil : selectedSymbol
                if let oiSym = oiSym {
                    self.lock.lock()
                    let cachedOI = self.oiCache[oiSym]
                    let oiDue = Date().timeIntervalSince(self.lastOiAt) >= 4.0
                    self.lock.unlock()
                    if let oi = cachedOI, Date().timeIntervalSince(oi.fetchedAt) < 12.0 {
                        outLock.lock(); oiBySym[oiSym] = oi.profile; outLock.unlock()
                    } else if oiDue {
                        self.lock.lock(); self.lastOiAt = Date(); self.lock.unlock()
                        group.enter()
                        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.25) {
                            self.fetchOIProfile(symbol: oiSym, clientId: clientId, accessToken: token) { oiRes in
                                if case .success(let prof) = oiRes {
                                    outLock.lock(); oiBySym[oiSym] = prof; outLock.unlock()
                                    self.lock.lock(); self.oiCache[oiSym] = (Date(), prof); self.lock.unlock()
                                }
                                group.leave()
                            }
                        }
                    }
                }

                group.notify(queue: .main) {
                    self.lock.lock(); self.isFetching = false; self.lock.unlock()
                    var analyses: [IndexSymbol: IndexAnalysis] = [:]
                    let now = Date()
                    for sym in IndexSymbol.indianIndices {
                        guard let q = quotes[sym] else { continue }
                        var list = candlesBySym[sym] ?? []
                        if !list.isEmpty {
                            var last = list.removeLast()
                            last = Candle(
                                time: last.time,
                                open: last.open,
                                high: max(last.high, q.lastPrice),
                                low: min(last.low, q.lastPrice),
                                close: q.lastPrice,
                                volume: last.volume
                            )
                            list.append(last)
                        }
                        let analysis = SignalEngine.analyze(
                            symbol: sym,
                            timeframe: timeframe,
                            price: q.lastPrice,
                            previousClose: q.prevClose,
                            candles: list,
                            oiProfile: oiBySym[sym],
                            feedLabel: "DHAN LIVE",
                            isLiveFeed: true,
                            quoteTimestamp: now
                        )
                        analyses[sym] = analysis
                    }
                    completion(analyses, analyses.isEmpty ? firstErr : nil)
                }
            }
        }
    }

    // MARK: - Candles

    private func fetchCandles(symbol: IndexSymbol, timeframe: Timeframe, clientId: String, accessToken: String, completion: @escaping (Result<[Candle], Error>) -> Void) {
        guard let secIdStr = symbol.dhanSecurityIdString else {
            completion(.failure(NSError(domain: "Dhan", code: -4, userInfo: [NSLocalizedDescriptionKey: "Not a Dhan symbol"])))
            return
        }
        let df = DateFormatter()
        df.timeZone = TimeZone(identifier: "Asia/Kolkata")
        df.dateFormat = "yyyy-MM-dd"
        let today = Date()
        let toDate = df.string(from: today.addingTimeInterval(86400))

        let path: String
        var body: [String: Any] = [
            "securityId": secIdStr,
            "exchangeSegment": "IDX_I",
            "instrument": "INDEX",
            "oi": false
        ]

        if timeframe == .d1 {
            path = "/charts/historical"
            let fromDate = df.string(from: today.addingTimeInterval(-86400 * 180))
            body["fromDate"] = fromDate
            body["toDate"] = toDate
        } else {
            path = "/charts/intraday"
            let daysBack = timeframe == .m1 ? 3 : (timeframe == .h1 ? 25 : 7)
            body["interval"] = timeframe.dhanInterval
            body["fromDate"] = df.string(from: today.addingTimeInterval(-86400 * Double(daysBack)))
            body["toDate"] = toDate
        }

        post(path: path, body: body, clientId: clientId, accessToken: accessToken) { result in
            switch result {
            case .failure(let err):
                completion(.failure(err))
            case .success(let json):
                let opens = (json["open"] as? [Any]) ?? []
                let highs = (json["high"] as? [Any]) ?? []
                let lows = (json["low"] as? [Any]) ?? []
                let closes = (json["close"] as? [Any]) ?? []
                let vols = (json["volume"] as? [Any]) ?? []
                let ts = (json["timestamp"] as? [Any]) ?? []

                let n = min(opens.count, min(highs.count, min(lows.count, min(closes.count, ts.count))))
                var out: [Candle] = []
                out.reserveCapacity(n)
                for i in 0..<n {
                    guard let o = Self.num(opens[i]),
                          let h = Self.num(highs[i]),
                          let l = Self.num(lows[i]),
                          let c = Self.num(closes[i]),
                          let t = Self.num(ts[i]) else { continue }
                    let v = i < vols.count ? (Self.num(vols[i]) ?? 0) : 0
                    out.append(Candle(time: Date(timeIntervalSince1970: t), open: o, high: h, low: l, close: c, volume: v))
                }
                if out.isEmpty {
                    let msg = (json["errorMessage"] as? String) ?? (json["remarks"] as? String) ?? "No candle data from Dhan"
                    completion(.failure(NSError(domain: "Dhan", code: -4, userInfo: [NSLocalizedDescriptionKey: msg])))
                } else {
                    completion(.success(out))
                }
            }
        }
    }

    // MARK: - Option Chain OI Profile 20

    private func fetchOIProfile(symbol: IndexSymbol, clientId: String, accessToken: String, completion: @escaping (Result<OIProfileSummary, Error>) -> Void) {
        guard let secId = symbol.dhanSecurityId else {
            completion(.failure(NSError(domain: "Dhan", code: -7, userInfo: [NSLocalizedDescriptionKey: "No OI for symbol"])))
            return
        }
        let df = DateFormatter()
        df.timeZone = TimeZone(identifier: "Asia/Kolkata")
        df.dateFormat = "yyyy-MM-dd"
        let todayKey = df.string(from: Date())

        lock.lock()
        let cachedExp = expiryCache[symbol]
        lock.unlock()

        let loadChain: (String) -> Void = { [weak self] expiry in
            guard let self = self else { return }
            let body: [String: Any] = [
                "UnderlyingScrip": secId,
                "UnderlyingSeg": "IDX_I",
                "Expiry": expiry
            ]
            self.post(path: "/optionchain", body: body, clientId: clientId, accessToken: accessToken) { res in
                switch res {
                case .failure(let err):
                    completion(.failure(err))
                case .success(let json):
                    guard let data = json["data"] as? [String: Any],
                          let spot = Self.num(data["last_price"]),
                          let oc = data["oc"] as? [String: Any] else {
                        completion(.failure(NSError(domain: "Dhan", code: -5, userInfo: [NSLocalizedDescriptionKey: "No OI chain data"])))
                        return
                    }
                    var strikes: [(strike: Double, ceOI: Double, peOI: Double)] = []
                    for (k, v) in oc {
                        guard let strike = Double(k), let obj = v as? [String: Any] else { continue }
                        let ce = (obj["ce"] as? [String: Any]).flatMap { Self.num($0["oi"]) } ?? 0
                        let pe = (obj["pe"] as? [String: Any]).flatMap { Self.num($0["oi"]) } ?? 0
                        if ce > 0 || pe > 0 {
                            strikes.append((strike: strike, ceOI: ce, peOI: pe))
                        }
                    }
                    // Take 20 nearest strikes around ATM (matching "OI Profile 20")
                    strikes.sort { abs($0.strike - spot) < abs($1.strike - spot) }
                    let top20 = Array(strikes.prefix(20))
                    guard !top20.isEmpty else {
                        completion(.failure(NSError(domain: "Dhan", code: -6, userInfo: [NSLocalizedDescriptionKey: "Empty OI strikes"])))
                        return
                    }
                    let sumCE = top20.reduce(0.0) { $0 + $1.ceOI }
                    let sumPE = top20.reduce(0.0) { $0 + $1.peOI }
                    let pcr = sumCE > 0 ? (sumPE / sumCE) : 0
                    let maxCEStrike = top20.max(by: { $0.ceOI < $1.ceOI })?.strike ?? spot
                    let maxPEStrike = top20.max(by: { $0.peOI < $1.peOI })?.strike ?? spot
                    completion(.success(OIProfileSummary(
                        expiry: expiry,
                        callOI: sumCE,
                        putOI: sumPE,
                        pcr: pcr,
                        maxCallStrike: maxCEStrike,
                        maxPutStrike: maxPEStrike,
                        strikesSampled: top20.count
                    )))
                }
            }
        }

        if let ce = cachedExp, ce.dayKey == todayKey {
            loadChain(ce.expiry)
            return
        }

        let expBody: [String: Any] = [
            "UnderlyingScrip": secId,
            "UnderlyingSeg": "IDX_I"
        ]
        post(path: "/optionchain/expirylist", body: expBody, clientId: clientId, accessToken: accessToken) { [weak self] res in
            switch res {
            case .failure(let err):
                completion(.failure(err))
            case .success(let json):
                guard let expiries = json["data"] as? [String], let nearest = expiries.first else {
                    completion(.failure(NSError(domain: "Dhan", code: -7, userInfo: [NSLocalizedDescriptionKey: "No expiry list"])))
                    return
                }
                self?.lock.lock()
                self?.expiryCache[symbol] = (todayKey, nearest)
                self?.lock.unlock()
                loadChain(nearest)
            }
        }
    }

    // MARK: - HTTP Helper

    private func post(path: String, body: [String: Any], clientId: String, accessToken: String, completion: @escaping (Result<[String: Any], Error>) -> Void) {
        guard let url = URL(string: baseURL + path),
              let data = try? JSONSerialization.data(withJSONObject: body) else {
            completion(.failure(NSError(domain: "Dhan", code: -10, userInfo: [NSLocalizedDescriptionKey: "Invalid request"])))
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = data
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue(clientId, forHTTPHeaderField: "client-id")
        req.setValue(accessToken, forHTTPHeaderField: "access-token")

        session.dataTask(with: req) { respData, resp, error in
            if let error = error {
                completion(.failure(error))
                return
            }
            guard let respData = respData else {
                completion(.failure(NSError(domain: "Dhan", code: -11, userInfo: [NSLocalizedDescriptionKey: "Empty response"])))
                return
            }
            guard let json = (try? JSONSerialization.jsonObject(with: respData)) as? [String: Any] else {
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let txt = String(data: respData, encoding: .utf8)?.prefix(120) ?? ""
                completion(.failure(NSError(domain: "Dhan", code: code, userInfo: [NSLocalizedDescriptionKey: "HTTP \(code): \(txt)"])))
                return
            }
            if let code = (resp as? HTTPURLResponse)?.statusCode, code >= 400 {
                let msg = Self.extractDhanError(from: json, httpCode: code)
                completion(.failure(NSError(domain: "Dhan", code: code, userInfo: [NSLocalizedDescriptionKey: msg])))
                return
            }
            completion(.success(json))
        }.resume()
    }

    private static func extractDhanError(from json: [String: Any], httpCode: Int) -> String {
        // Dhan marketfeed returns errors nested inside json["data"] e.g. {"805": "...", "806": "..."}
        if let dataDict = json["data"] as? [String: Any] {
            if let m = dataDict["806"] as? String { return "Dhan 806: Data API not subscribed — enable Data API plan at web.dhan.co (\(m))" }
            if let m = dataDict["805"] as? String { return "Dhan 805 (HTTP 429): Rate limit hit — wait 15s and retry (\(m))" }
            if let m = dataDict["807"] as? String { return "Dhan 807: Access Token expired — generate a fresh token at web.dhan.co (\(m))" }
            if let m = dataDict["808"] as? String { return "Dhan 808: Auth failed — check Client ID & Token (\(m))" }
            if let m = dataDict["809"] as? String { return "Dhan 809: Invalid Access Token (\(m))" }
            for (k, v) in dataDict {
                if let s = v as? String, !s.isEmpty { return "Dhan \(k): \(s)" }
            }
        }
        if let msg = json["errorMessage"] as? String, !msg.isEmpty {
            let code = (json["errorCode"] as? String) ?? "HTTP \(httpCode)"
            return "\(code): \(msg)"
        }
        if let msg = json["remarks"] as? String, !msg.isEmpty {
            return msg
        }
        if httpCode == 429 {
            return "HTTP 429: Too many requests (wait 10–15s and try again; also ensure Data APIs are active in web.dhan.co)"
        }
        return "HTTP \(httpCode)"
    }

    private static func num(_ val: Any?) -> Double? {
        if let d = val as? Double { return d.isFinite ? d : nil }
        if let i = val as? Int { return Double(i) }
        if let n = val as? NSNumber { return n.doubleValue.isFinite ? n.doubleValue : nil }
        if let s = val as? String, let d = Double(s), d.isFinite { return d }
        return nil
    }
}
