import Foundation

// MARK: - 대장 코인

enum MajorCoin: String, CaseIterable, Identifiable {
    case btc = "BTC", eth = "ETH", sol = "SOL", xrp = "XRP"
    var id: String { rawValue }
    var instId: String { "\(rawValue)-USDT-SWAP" }
    var defaultLeverage: Int { (self == .btc || self == .eth) ? 25 : 20 }
    var maxLeverage: Int { (self == .btc || self == .eth) ? 150 : 100 }
    static func from(_ raw: String) -> MajorCoin? {
        let sym = raw.replacingOccurrences(of: "-USDT-SWAP", with: "")
            .replacingOccurrences(of: "USDT", with: "").uppercased()
        return MajorCoin(rawValue: sym)
    }
}

// MARK: - 설정 (앱 표시 기준, UserDefaults)

enum TradingSettings {
    static let seedKey = "seedAmountUSD"
    static let defaultSeed: Double = 1_400_000
    static func leverageKey(_ coin: MajorCoin) -> String { "leverage\(coin.rawValue)" }
    static var hasStoredSeed: Bool { UserDefaults.standard.object(forKey: seedKey) != nil }
    static var seed: Double {
        let v = UserDefaults.standard.double(forKey: seedKey)
        return v > 0 ? v : defaultSeed
    }
    static func leverage(_ coin: MajorCoin) -> Int {
        let v = UserDefaults.standard.integer(forKey: leverageKey(coin))
        guard v > 0 else { return coin.defaultLeverage }
        return min(max(v, 1), coin.maxLeverage)
    }
}

// MARK: - 계좌 / 포지션 (웹 엔진이 발행한 기록)

struct Position: Equatable {
    var coin: MajorCoin
    var isLong: Bool
    var leverage: Double = 0
    var quantity: Double = 0
    var avgPrice: Double = 0
    var markPrice: Double = 0
    var margin: Double = 0
    var notional: Double = 0
    var unrealizedPnl: Double = 0
    var roePct: Double = 0
    var stopPrice: Double = 0
    var breakevenPrice: Double = 0
    var liquidationPrice: Double = 0
    var openedAt: Double = 0
    var directionLabel: String { isLong ? "롱" : "숏" }
}

struct Fill: Identifiable, Equatable {
    var id: Int
    var ts: Double
    var coin: MajorCoin?
    var symbolRaw: String
    var isLong: Bool
    var isExit: Bool
    var positionId: Int
    var price: Double
    var quantity: Double
    var fee: Double
    var realizedPnl: Double
    var reason: String
    var dateKey: String { Fmt.dayKey(ts) }
}

/// 진입·청산을 한 건으로 묶은 매매 일지 기록
struct JournalEntry: Identifiable {
    var id: Int { positionId }
    var positionId: Int
    var coin: MajorCoin?
    var symbolRaw: String
    var isLong: Bool
    var leverage: Int
    var entry: Fill?
    var exit: Fill?
    var entryReason: String
    var isOpen: Bool { exit == nil }
    var pnl: Double { exit?.realizedPnl ?? 0 }
    var fees: Double { (entry?.fee ?? 0) + (exit?.fee ?? 0) }
    var dateKey: String { (exit ?? entry)?.dateKey ?? "" }
    var sortTs: Double { (exit ?? entry)?.ts ?? 0 }
    var directionLabel: String { isLong ? "롱" : "숏" }
}

struct DecisionRecord: Identifiable {
    var id: Int
    var coin: String
    var direction: String
    var score: Int
    var reason: String
    var ts: Double
}

struct AccountState: Equatable {
    var equity: Double = TradingSettings.seed
    var initialEquity: Double = TradingSettings.seed
    var available: Double = TradingSettings.seed
    var usedMargin: Double = 0
    var unrealizedPnl: Double = 0
    var realizedPnl: Double = 0
    var dailyPnl: Double = 0
    var feesPaid: Double = 0
    var fundingPnl: Double = 0
    var peakEquity: Double = TradingSettings.seed
    var closedCount: Int = 0
    var winRatePct: Double = 0
    var cumulativeReturnPct: Double = 0
    var currentDrawdownPct: Double = 0
    var maxDrawdownPct: Double = 0
    var nextEntryMargin: Double = TradingSettings.seed
    var leverageByAsset: [String: Int] = [:]
    var position: Position? = nil
    var fills: [Fill] = []
    var decisions: [DecisionRecord] = []
    var comments: [String] = []
    var serverNow: Double = 0
    var synced: Bool = false

    var isStale: Bool {
        !synced || serverNow <= 0 || Date().timeIntervalSince1970 - serverNow > 180
    }
    var syncAgeText: String {
        guard serverNow > 0 else { return "연동 기록 없음" }
        let age = max(0, Date().timeIntervalSince1970 - serverNow)
        if age < 90 { return "방금 연동" }
        if age < 3600 { return "\(Int(age / 60))분 전 숫자" }
        return "\(Int(age / 3600))시간 전 숫자"
    }

    /// 실시간 가격으로 미실현 PnL·자산·ROE만 다시 계산한 표시용 상태
    func applyingLivePrice(_ price: Double?) -> AccountState {
        guard var pos = position, pos.quantity > 0, pos.avgPrice > 0,
              let price, price > 0 else { return self }
        var st = self
        let gross = pos.isLong ? pos.quantity * (price - pos.avgPrice)
                               : pos.quantity * (pos.avgPrice - price)
        let delta = gross - unrealizedPnl
        pos.markPrice = price
        pos.unrealizedPnl = gross
        pos.notional = pos.quantity * price
        if pos.margin > 0 { pos.roePct = gross / pos.margin * 100 }
        st.position = pos
        st.unrealizedPnl = gross
        st.equity = equity + delta
        st.dailyPnl = dailyPnl + delta
        st.available = max(0, st.equity - usedMargin)
        if initialEquity > 0 {
            st.cumulativeReturnPct = (st.equity / initialEquity - 1) * 100
        }
        return st
    }

    var journal: [JournalEntry] {
        var reasonByPosition: [Int: String] = [:]
        for d in decisions where !d.reason.isEmpty && reasonByPosition[d.id] == nil {
            reasonByPosition[d.id] = d.reason
        }
        var grouped: [Int: [Fill]] = [:]
        for fill in fills { grouped[fill.positionId, default: []].append(fill) }
        var entries: [JournalEntry] = grouped.map { pid, rows in
            let sorted = rows.sorted { $0.ts < $1.ts }
            let entry = sorted.first { !$0.isExit }
            let exit = sorted.last { $0.isExit }
            let base = entry ?? exit ?? sorted[0]
            let lev = leverageByAsset[base.symbolRaw]
                ?? base.coin.map { TradingSettings.leverage($0) } ?? 0
            return JournalEntry(
                positionId: pid, coin: base.coin, symbolRaw: base.symbolRaw,
                isLong: base.isLong, leverage: lev, entry: entry, exit: exit,
                entryReason: reasonByPosition[pid] ?? entry?.reason ?? "")
        }
        // 열린 포지션이 체결 기록에 아직 없으면 일지 맨 위에 보여준다
        if let pos = position, !entries.contains(where: { $0.isOpen && $0.coin == pos.coin }) {
            entries.append(JournalEntry(
                positionId: -1, coin: pos.coin, symbolRaw: pos.coin.rawValue,
                isLong: pos.isLong, leverage: Int(pos.leverage),
                entry: Fill(id: -1, ts: pos.openedAt, coin: pos.coin,
                            symbolRaw: pos.coin.rawValue, isLong: pos.isLong,
                            isExit: false, positionId: -1, price: pos.avgPrice,
                            quantity: pos.quantity, fee: 0, realizedPnl: 0, reason: ""),
                exit: nil, entryReason: "보유 중"))
        }
        return entries.sorted { $0.sortTs > $1.sortTs }
    }

    /// 날짜별 실현 손익 (KST, 청산 기준)
    var dailyPnlByDay: [String: Double] {
        var out: [String: Double] = [:]
        for fill in fills where fill.isExit {
            out[fill.dateKey, default: 0] += fill.realizedPnl
        }
        return out
    }
}

// MARK: - 시세 / 차트 / 뉴스

struct CoinPrice: Equatable {
    var price: Double
    var change24hPct: Double
}

struct Candle: Identifiable, Equatable {
    var id: Int
    var ts: Double
    var open: Double
    var high: Double
    var low: Double
    var close: Double
    var volume: Double
}

struct NewsItem: Identifiable {
    let id = UUID()
    var title: String
    var source: String
    var category: String
    var link: String
    var date: String
    var sentiment: Int
}
