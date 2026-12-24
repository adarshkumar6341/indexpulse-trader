import Foundation

enum IndexSymbol: String, CaseIterable, Codable {
    case nifty = "^NSEI"
    case bankNifty = "^NSEBANK"
    case sensex = "^BSESN"
    case gold = "GC=F"

    static var indianIndices: [IndexSymbol] { [.nifty, .bankNifty, .sensex] }

    var isGold: Bool { self == .gold }
    var isUSD: Bool { self == .gold }

    var shortName: String {
        switch self {
        case .nifty: return "NIFTY 50"
        case .bankNifty: return "BANK NIFTY"
        case .sensex: return "SENSEX"
        case .gold: return "XAU/USD"
        }
    }

    var menuBarName: String {
        switch self {
        case .nifty: return "NIFTY"
        case .bankNifty: return "BNF"
        case .sensex: return "SENSEX"
        case .gold: return "GOLD"
        }
    }

    var exchange: String {
        switch self {
        case .sensex: return "BSE"
        case .gold: return "SPOT"
        default: return "NSE"
        }
    }

    var dhanSecurityId: Int? {
        switch self {
        case .nifty: return 13
        case .bankNifty: return 25
        case .sensex: return 51
        case .gold: return nil
        }
    }

    var dhanSecurityIdString: String? {
        dhanSecurityId.map(String.init)
    }

    var mcSymbol: String? {
        switch self {
        case .nifty: return "in%3BNSX"
        case .bankNifty: return "in%3Bnbx"
        case .sensex: return "in%3BSEN"
        case .gold: return nil
        }
    }

    var encodedSymbol: String {
        rawValue.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? rawValue
    }
}

enum Timeframe: String, CaseIterable, Codable {
    case m1 = "1m"
    case m5 = "5m"
    case m15 = "15m"
    case h1 = "60m"
    case d1 = "1d"

    var label: String {
        switch self {
        case .m1: return "1m"
        case .m5: return "5m"
        case .m15: return "15m"
        case .h1: return "1h"
        case .d1: return "1d"
        }
    }

    var yahooRange: String {
        switch self {
        case .m1: return "1d"
        case .m5: return "5d"
        case .m15: return "5d"
        case .h1: return "1mo"
        case .d1: return "6mo"
        }
    }

    var dhanInterval: String {
        switch self {
        case .m1: return "1"
        case .m5: return "5"
        case .m15: return "15"
        case .h1: return "60"
        case .d1: return "D"
        }
    }

    var mcResolution: String {
        switch self {
        case .m1: return "1"
        case .m5: return "5"
        case .m15: return "15"
        case .h1: return "60"
        case .d1: return "1D"
        }
    }

    var mcLookbackSeconds: TimeInterval {
        switch self {
        case .m1: return 86400 * 2
        case .m5: return 86400 * 5
        case .m15: return 86400 * 7
        case .h1: return 86400 * 25
        case .d1: return 86400 * 180
        }
    }
}

enum RefreshInterval: Int, CaseIterable {
    case ms500 = 500
    case ms750 = 750
    case s1 = 1000
    case s2 = 2000
    case s5 = 5000
    case s10 = 10000

    var seconds: TimeInterval { Double(rawValue) / 1000.0 }

    var label: String {
        switch self {
        case .ms500: return "0.5s"
        case .ms750: return "0.75s"
        case .s1: return "1s"
        case .s2: return "2s"
        case .s5: return "5s"
        case .s10: return "10s"
        }
    }
}

struct Candle {
    let time: Date
    let open: Double
    let high: Double
    let low: Double
    let close: Double
    let volume: Double
}

enum SignalVerdict: String, Equatable {
    case strongBuy = "STRONG BUY"
    case buy = "BUY"
    case neutral = "WAIT"
    case sell = "SELL"
    case strongSell = "STRONG SELL"

    var shortLabel: String {
        switch self {
        case .strongBuy: return "STRONG BUY"
        case .buy: return "BUY"
        case .neutral: return "WAIT"
        case .sell: return "SELL"
        case .strongSell: return "STRONG SELL"
        }
    }

    var isBullish: Bool { self == .buy || self == .strongBuy }
    var isBearish: Bool { self == .sell || self == .strongSell }
}

enum VoteDirection: Int, Equatable {
    case bear = -1
    case flat = 0
    case bull = 1

    var badgeText: String {
        switch self {
        case .bull: return "BULL"
        case .bear: return "BEAR"
        case .flat: return "FLAT"
        }
    }
}

struct IndicatorVote: Equatable {
    let name: String
    let valueText: String
    let detail: String
    let vote: VoteDirection
}

struct TradeLevels: Equatable {
    let entry: Double
    let stopLoss: Double
    let target1: Double
    let target2: Double
    let atr: Double
    let riskPoints: Double
    let reward1Points: Double
    let reward2Points: Double
    let rr1: Double
    let rr2: Double
}

struct PivotLevels: Equatable {
    let p: Double
    let r1: Double
    let r2: Double
    let r3: Double
    let s1: Double
    let s2: Double
    let s3: Double
}

struct OIProfileSummary: Equatable {
    let expiry: String
    let callOI: Double
    let putOI: Double
    let pcr: Double
    let maxCallStrike: Double // Resistance wall
    let maxPutStrike: Double  // Support wall
    let strikesSampled: Int
}

struct IndexAnalysis {
    let symbol: IndexSymbol
    let timeframe: Timeframe
    let price: Double
    let previousClose: Double
    let change: Double
    let changePercent: Double
    let candles: [Candle]
    let ema9: [Double?]
    let ema15: [Double?]
    let emaCrossIndices: [Int]
    let freshCrossBull: Bool? // true = fresh bull cross, false = fresh bear cross, nil = none in last 3 bars
    let vwapSeries: [Double?]
    let vwapUsesVolume: Bool
    let pivots: PivotLevels?
    let oiProfile: OIProfileSummary?
    let feedLabel: String
    let isLiveFeed: Bool
    let verdict: SignalVerdict
    let actionHeadline: String
    let actionGuidance: String
    let score: Int // -6 ... +6
    let bullishCount: Int
    let bearishCount: Int
    let votes: [IndicatorVote]
    let levels: TradeLevels?
    let quoteTimestamp: Date?
    let updatedAt: Date
}

enum MarketHoursHelper {
    static func isIndianMarketOpen(date: Date = Date()) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Kolkata") ?? .current
        let weekday = cal.component(.weekday, from: date)
        if weekday == 1 || weekday == 7 { return false } // Sun or Sat
        let hour = cal.component(.hour, from: date)
        let minute = cal.component(.minute, from: date)
        let total = hour * 60 + minute
        return total >= (9 * 60 + 15) && total <= (15 * 60 + 30)
    }

    static func isGoldMarketOpen(date: Date = Date()) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC") ?? .current
        let weekday = cal.component(.weekday, from: date)
        let hour = cal.component(.hour, from: date)
        if weekday == 7 { return false } // Saturday closed
        if weekday == 1 && hour < 22 { return false } // Sunday opens ~22:00 UTC
        if weekday == 6 && hour >= 22 { return false } // Friday closes ~22:00 UTC
        return true
    }

    static func istClockString(date: Date = Date()) -> String {
        let df = DateFormatter()
        df.timeZone = TimeZone(identifier: "Asia/Kolkata")
        df.dateFormat = "HH:mm 'IST'"
        return df.string(from: date)
    }
}

final class AppSettings {
    static let shared = AppSettings()
    private let d = UserDefaults.standard

    var selectedSymbol: IndexSymbol {
        get { IndexSymbol(rawValue: d.string(forKey: "ip_symbol") ?? "") ?? .nifty }
        set { d.set(newValue.rawValue, forKey: "ip_symbol") }
    }

    var timeframe: Timeframe {
        get { Timeframe(rawValue: d.string(forKey: "ip_tf") ?? "") ?? .m5 }
        set { d.set(newValue.rawValue, forKey: "ip_tf") }
    }

    var refreshInterval: RefreshInterval {
        get { RefreshInterval(rawValue: d.integer(forKey: "ip_refresh_ms")) ?? .ms500 }
        set { d.set(newValue.rawValue, forKey: "ip_refresh_ms") }
    }

    var alertsEnabled: Bool {
        get { d.object(forKey: "ip_alerts") as? Bool ?? true }
        set { d.set(newValue, forKey: "ip_alerts") }
    }

    var dhanClientId: String {
        get { d.string(forKey: "ip_dhan_client_id") ?? "" }
        set { d.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "ip_dhan_client_id") }
    }

    var dhanAccessToken: String {
        get { d.string(forKey: "ip_dhan_access_token") ?? "" }
        set { d.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "ip_dhan_access_token") }
    }

    var hasDhanCredentials: Bool {
        !dhanClientId.isEmpty && !dhanAccessToken.isEmpty
    }
}

enum PriceFormatter {
    static func format(_ value: Double, isUSD: Bool = false) -> String {
        if isUSD {
            return String(format: "$%,.2f", value).replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "$", with: "")
                .isEmpty ? String(format: "$%.2f", value) : formatUSD(value)
        }
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        nf.minimumFractionDigits = 2
        nf.maximumFractionDigits = 2
        nf.locale = Locale(identifier: "en_IN")
        return nf.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value)
    }

    static func formatUSD(_ value: Double) -> String {
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        nf.minimumFractionDigits = 2
        nf.maximumFractionDigits = 2
        nf.locale = Locale(identifier: "en_US")
        return "$" + (nf.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value))
    }

    static func formatCompact(_ value: Double, isUSD: Bool = false) -> String {
        if isUSD {
            let nf = NumberFormatter()
            nf.numberStyle = .decimal
            nf.minimumFractionDigits = 1
            nf.maximumFractionDigits = 1
            nf.locale = Locale(identifier: "en_US")
            return "$" + (nf.string(from: NSNumber(value: value)) ?? String(format: "%.1f", value))
        }
        let nf = NumberFormatter()
        nf.numberStyle = .decimal
        nf.minimumFractionDigits = 0
        nf.maximumFractionDigits = 0
        nf.locale = Locale(identifier: "en_IN")
        return nf.string(from: NSNumber(value: value)) ?? String(format: "%.0f", value)
    }

    static func formatSignedPercent(_ value: Double) -> String {
        let sign = value > 0 ? "+" : ""
        return "\(sign)\(String(format: "%.2f", value))%"
    }
}
