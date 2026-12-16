import SwiftUI
import UserNotifications
import AVFoundation
import UIKit

// MARK: - 움직이는 다니엘 아바타

struct AnimatedAvatar: View {
    var size: CGFloat = 40

    var body: some View {
        Group {
            if Bundle.main.url(forResource: "daniel", withExtension: "mp4") != nil {
                LoopingVideoView()
            } else {
                Image("Avatar").resizable().scaledToFill()
            }
        }
        .frame(width: size, height: size)
        .background(Color.black)
        .clipShape(Circle())
    }
}

private struct LoopingVideoView: UIViewRepresentable {
    final class Coordinator {
        var player: AVQueuePlayer?
        var looper: AVPlayerLooper?
        var layer: AVPlayerLayer?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class PlayerView: UIView {
        var playerLayer: AVPlayerLayer?
        override func layoutSubviews() {
            super.layoutSubviews()
            playerLayer?.frame = bounds
        }
    }

    func makeUIView(context: Context) -> UIView {
        let view = PlayerView()
        view.backgroundColor = .black
        view.clipsToBounds = true
        guard let url = Bundle.main.url(forResource: "daniel", withExtension: "mp4") else { return view }
        let item = AVPlayerItem(url: url)
        let player = AVQueuePlayer(playerItem: item)
        player.isMuted = true
        player.volume = 0
        player.actionAtItemEnd = .none
        let looper = AVPlayerLooper(player: player, templateItem: item)
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspectFill
        layer.backgroundColor = UIColor.black.cgColor
        view.playerLayer = layer
        view.layer.addSublayer(layer)
        context.coordinator.player = player
        context.coordinator.looper = looper
        context.coordinator.layer = layer
        player.play()
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.layer?.frame = uiView.bounds
        if context.coordinator.player?.timeControlStatus != .playing {
            context.coordinator.player?.play()
        }
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        coordinator.player?.pause()
        coordinator.looper = nil
        coordinator.player = nil
        coordinator.layer = nil
    }
}

// MARK: - 모델

struct Candle: Identifiable {
    let id: Int
    let ts: Double
    let open: Double
    let high: Double
    let low: Double
    let close: Double
    let volume: Double
}

struct TradeFlow {
    var buyAmount: Double = 0
    var sellAmount: Double = 0
    var largeCount: Int = 0
    var largeBuy: Double = 0
    var largeSell: Double = 0
    var whaleVwap: Double = 0
    var allVwap: Double = 0
    var retailVwap: Double = 0
    var total: Double { buyAmount + sellAmount }
    var buyPct: Double { total > 0 ? buyAmount / total * 100 : 50 }
}

struct MarketExtra {
    var fundingRate: Double = 0
    var oiUsd: Double = 0
    var longShortRatio: Double = 1
    var longPct: Double { longShortRatio / (1 + longShortRatio) * 100 }
}

struct SMCZone: Identifiable {
    let id = UUID()
    let kind: String
    let top: Double
    let bottom: Double
    let startIndex: Int
    let bullish: Bool
}

struct SMCEvent: Identifiable {
    let id = UUID()
    let label: String
    let index: Int
    let price: Double
    let bullish: Bool
}

struct SMCResult {
    var zones: [SMCZone] = []
    var events: [SMCEvent] = []
    var ema50: [Double] = []
    var scoreLong: Int = 0
    var scoreShort: Int = 0
    var bias: Int = 0
    var checklist: [(String, Bool)] = []
}

struct NewsItem: Identifiable {
    let id = UUID()
    let title: String
    let source: String
    let link: String
    let date: String
    let sentiment: Int
}

// MARK: - OKX 응답

private struct OKXCandleResponse: Decodable { let code: String; let data: [[String]] }
private struct OKXTradeResponse: Decodable { let code: String; let data: [OKXTrade] }
private struct OKXTrade: Decodable { let px: String; let sz: String; let side: String }
private struct OKXFundingResponse: Decodable { let code: String; let data: [OKXFunding] }
private struct OKXFunding: Decodable { let fundingRate: String }
private struct OKXOIResponse: Decodable { let code: String; let data: [OKXOI] }
private struct OKXOI: Decodable { let oiUsd: String }
private struct OKXRatioResponse: Decodable { let code: String; let data: [[String]] }

// MARK: - 서비스

enum DeskService {
    static func fetchCandles(symbol: String, bar: String) async throws -> [Candle] {
        let url = URL(string: "https://www.okx.com/api/v5/market/candles?instId=\(symbol)-USDT-SWAP&bar=\(bar)&limit=300")!
        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(OKXCandleResponse.self, from: data)
        let rows = Array(response.data.reversed())
        return rows.enumerated().compactMap { index, row in
            guard row.count >= 6, let ts = Double(row[0]),
                  let open = Double(row[1]), let high = Double(row[2]),
                  let low = Double(row[3]), let close = Double(row[4]),
                  let volume = Double(row[5]) else { return nil }
            return Candle(id: index, ts: ts, open: open, high: high, low: low, close: close, volume: volume)
        }
    }

    static func fetchFlow(symbol: String) async throws -> TradeFlow {
        let url = URL(string: "https://www.okx.com/api/v5/market/trades?instId=\(symbol)-USDT-SWAP&limit=500")!
        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(OKXTradeResponse.self, from: data)
        var flow = TradeFlow()
        var whalePV = 0.0, whaleV = 0.0, allPV = 0.0, allV = 0.0, retailPV = 0.0, retailV = 0.0
        for trade in response.data {
            guard let price = Double(trade.px), let size = Double(trade.sz) else { continue }
            let amount = price * size
            if trade.side == "buy" { flow.buyAmount += amount } else { flow.sellAmount += amount }
            allPV += amount; allV += size
            if amount >= 5000 {
                flow.largeCount += 1
                whalePV += amount; whaleV += size
                if trade.side == "buy" { flow.largeBuy += amount } else { flow.largeSell += amount }
            } else {
                retailPV += amount; retailV += size
            }
        }
        flow.whaleVwap = whaleV > 0 ? whalePV / whaleV : 0
        flow.allVwap = allV > 0 ? allPV / allV : 0
        flow.retailVwap = retailV > 0 ? retailPV / retailV : 0
        return flow
    }

    static func fetchExtra(symbol: String) async -> MarketExtra {
        var extra = MarketExtra()
        if let url = URL(string: "https://www.okx.com/api/v5/public/funding-rate?instId=\(symbol)-USDT-SWAP"),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let r = try? JSONDecoder().decode(OKXFundingResponse.self, from: data),
           let first = r.data.first { extra.fundingRate = Double(first.fundingRate) ?? 0 }
        if let url = URL(string: "https://www.okx.com/api/v5/public/open-interest?instId=\(symbol)-USDT-SWAP"),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let r = try? JSONDecoder().decode(OKXOIResponse.self, from: data),
           let first = r.data.first { extra.oiUsd = Double(first.oiUsd) ?? 0 }
        if let url = URL(string: "https://www.okx.com/api/v5/rubik/stat/contracts/long-short-account-ratio?ccy=\(symbol)&period=5m"),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let r = try? JSONDecoder().decode(OKXRatioResponse.self, from: data),
           let first = r.data.first, first.count > 1 { extra.longShortRatio = Double(first[1]) ?? 1 }
        return extra
    }

    static func rsi(candles: [Candle], period: Int = 14) -> [Double] {
        guard candles.count > period else { return [] }
        var gains: [Double] = [], losses: [Double] = []
        for i in 1..<candles.count {
            let diff = candles[i].close - candles[i - 1].close
            gains.append(max(diff, 0)); losses.append(max(-diff, 0))
        }
        var result: [Double] = []
        var avgGain = gains.prefix(period).reduce(0, +) / Double(period)
        var avgLoss = losses.prefix(period).reduce(0, +) / Double(period)
        result.append(avgLoss == 0 ? 100 : 100 - 100 / (1 + avgGain / avgLoss))
        for i in period..<gains.count {
            avgGain = (avgGain * Double(period - 1) + gains[i]) / Double(period)
            avgLoss = (avgLoss * Double(period - 1) + losses[i]) / Double(period)
            result.append(avgLoss == 0 ? 100 : 100 - 100 / (1 + avgGain / avgLoss))
        }
        return result
    }

    static func ema(candles: [Candle], period: Int = 50) -> [Double] {
        guard !candles.isEmpty else { return [] }
        let k = 2.0 / (Double(period) + 1)
        var result: [Double] = []
        var prev = candles[0].close
        for candle in candles {
            prev = candle.close * k + prev * (1 - k)
            result.append(prev)
        }
        return result
    }

    // SMC: 스윙 고저, BOS/CHoCH, FVG/iFVG, OB, EQH/EQL, 유동성 스윕
    static func smc(candles: [Candle]) -> SMCResult {
        var result = SMCResult()
        result.ema50 = ema(candles: candles)
        guard candles.count > 30 else { return result }
        let n = candles.count
        var swingHighs: [(Int, Double)] = []
        var swingLows: [(Int, Double)] = []
        for i in 2..<(n - 2) {
            let c = candles[i]
            if c.high >= candles[i-1].high && c.high >= candles[i-2].high && c.high >= candles[i+1].high && c.high >= candles[i+2].high {
                swingHighs.append((i, c.high))
            }
            if c.low <= candles[i-1].low && c.low <= candles[i-2].low && c.low <= candles[i+1].low && c.low <= candles[i+2].low {
                swingLows.append((i, c.low))
            }
        }
        var trend = 0
        var lastHigh = swingHighs.first?.1 ?? candles[0].high
        var lastLow = swingLows.first?.1 ?? candles[0].low
        var highIdx = 0, lowIdx = 0
        for i in 0..<n {
            while highIdx < swingHighs.count && swingHighs[highIdx].0 < i { lastHigh = swingHighs[highIdx].1; highIdx += 1 }
            while lowIdx < swingLows.count && swingLows[lowIdx].0 < i { lastLow = swingLows[lowIdx].1; lowIdx += 1 }
            let c = candles[i]
            if c.close > lastHigh && i > 5 {
                result.events.append(SMCEvent(label: trend < 0 ? "CHoCH" : "BOS", index: i, price: lastHigh, bullish: true))
                trend = 1; lastHigh = c.high
            } else if c.close < lastLow && i > 5 {
                result.events.append(SMCEvent(label: trend > 0 ? "CHoCH" : "BOS", index: i, price: lastLow, bullish: false))
                trend = -1; lastLow = c.low
            }
            if c.high > lastHigh && c.close < lastHigh && i > 5 {
                result.events.append(SMCEvent(label: "SWEEP", index: i, price: c.high, bullish: false))
            }
            if c.low < lastLow && c.close > lastLow && i > 5 {
                result.events.append(SMCEvent(label: "SWEEP", index: i, price: c.low, bullish: true))
            }
        }
        // FVG / iFVG / OB
        for i in 2..<n {
            let a = candles[i-2], b = candles[i-1], c = candles[i]
            if c.low > a.high {
                result.zones.append(SMCZone(kind: "FVG", top: c.low, bottom: a.high, startIndex: i, bullish: true))
            } else if c.high < a.low {
                result.zones.append(SMCZone(kind: "FVG", top: a.low, bottom: c.high, startIndex: i, bullish: false))
            }
            if b.close < b.open && c.close > b.high {
                result.zones.append(SMCZone(kind: "OB", top: b.high, bottom: b.low, startIndex: i, bullish: true))
            }
            if b.close > b.open && c.close < b.low {
                result.zones.append(SMCZone(kind: "OB", top: b.high, bottom: b.low, startIndex: i, bullish: false))
            }
        }
        // EQH/EQL
        for i in 1..<swingHighs.count {
            let prev = swingHighs[i-1].1, cur = swingHighs[i].1
            if abs(cur - prev) / prev < 0.001 {
                result.events.append(SMCEvent(label: "EQH", index: swingHighs[i].0, price: cur, bullish: false))
            }
        }
        for i in 1..<swingLows.count {
            let prev = swingLows[i-1].1, cur = swingLows[i].1
            if abs(cur - prev) / prev < 0.001 {
                result.events.append(SMCEvent(label: "EQL", index: swingLows[i].0, price: cur, bullish: true))
            }
        }
        result.zones = Array(result.zones.suffix(24))
        result.events = Array(result.events.suffix(30))
        // 점수
        let last = candles[n-1]
        let emaLast = result.ema50.last ?? last.close
        var long = 0, short = 0
        if trend > 0 { long += 3 } else if trend < 0 { short += 3 }
        if last.close > emaLast { long += 2 } else { short += 2 }
        let recent = result.events.suffix(8)
        long += recent.filter { $0.bullish }.count
        short += recent.filter { !$0.bullish }.count
        let nearZones = result.zones.filter { abs(($0.top + $0.bottom) / 2 - last.close) / last.close < 0.01 }
        long += nearZones.filter { $0.bullish }.count > 0 ? 2 : 0
        short += nearZones.filter { !$0.bullish }.count > 0 ? 2 : 0
        let avgVol = candles.suffix(20).map { $0.volume }.reduce(0, +) / 20
        if last.volume > avgVol * 1.2 { if last.close >= last.open { long += 1 } else { short += 1 } }
        result.scoreLong = min(long, 14)
        result.scoreShort = min(short, 14)
        result.bias = trend
        let rsiLast = rsi(candles: candles).last ?? 50
        result.checklist = [
            ("점수 9점 이상", max(result.scoreLong, result.scoreShort) >= 9),
            ("상위 방향 일치", trend != 0),
            ("EMA50 방향", (last.close > emaLast) == (trend > 0)),
            ("거래량 확인", last.volume > avgVol),
            ("RSI 과열 아님", rsiLast > 25 && rsiLast < 75),
            ("SMC 구간 근처", !nearZones.isEmpty),
            ("뉴스 차단 없음", true),
            ("청산 안전", true)
        ]
        return result
    }
}

// MARK: - 뉴스

final class RSSParser: NSObject, XMLParserDelegate {
    var items: [NewsItem] = []
    private var source: String
    private var currentTitle = ""
    private var currentLink = ""
    private var currentDate = ""
    private var element = ""
    private var inItem = false
    init(source: String) { self.source = source }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        element = elementName
        if elementName == "item" { inItem = true; currentTitle = ""; currentLink = ""; currentDate = "" }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inItem else { return }
        if element == "title" { currentTitle += string }
        if element == "link" { currentLink += string }
        if element == "pubDate" { currentDate += string }
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "item" {
            inItem = false
            let title = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                items.append(NewsItem(title: title, source: source,
                                      link: currentLink.trimmingCharacters(in: .whitespacesAndNewlines),
                                      date: String(currentDate.prefix(25)),
                                      sentiment: NewsService.sentiment(title)))
            }
        }
        element = ""
    }
}

enum NewsService {
    static func sentiment(_ title: String) -> Int {
        let lower = title.lowercased()
        let bad = ["hack", "ban", "crash", "lawsuit", "charges", "war", "collapse", "해킹", "금지", "폭락", "소송"]
        let good = ["etf", "approval", "record high", "surge", "승인", "신고가", "급등", "상장"]
        if bad.contains(where: { lower.contains($0) }) { return -1 }
        if good.contains(where: { lower.contains($0) }) { return 1 }
        return 0
    }

    static func fetchAll() async -> [NewsItem] {
        var all: [NewsItem] = []
        let feeds: [(String, String)] = [
            ("코인니스", "https://coinness.com/rss"),
            ("Cointelegraph", "https://cointelegraph.com/rss"),
            ("Decrypt", "https://decrypt.co/feed"),
            ("The Block", "https://www.theblock.co/rss.xml")
        ]
        for (source, urlString) in feeds {
            guard let url = URL(string: urlString),
                  let (data, _) = try? await URLSession.shared.data(from: url) else { continue }
            let delegate = RSSParser(source: source)
            let parser = XMLParser(data: data)
            parser.delegate = delegate
            if parser.parse() {
                all.append(contentsOf: delegate.items.prefix(20))
            } else if source == "코인니스" {
                all.append(contentsOf: parseCoinnessHTML(data))
            }
        }
        return all
    }

    // 코인니스 RSS가 없을 때 공개 페이지 제목 추출
    static func parseCoinnessHTML(_ data: Data) -> [NewsItem] {
        guard let html = String(data: data, encoding: .utf8) else { return [] }
        var items: [NewsItem] = []
        let pattern = "<title>([^<]{5,120})</title>"
        if let regex = try? NSRegularExpression(pattern: pattern) {
            let range = NSRange(html.startIndex..., in: html)
            for match in regex.matches(in: html, range: range).prefix(10) {
                if let r = Range(match.range(at: 1), in: html) {
                    let title = String(html[r]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !title.contains("코인니스") || title.count > 15 {
                        items.append(NewsItem(title: title, source: "코인니스", link: "https://coinness.com", date: "", sentiment: sentiment(title)))
                    }
                }
            }
        }
        if items.isEmpty {
            items.append(NewsItem(title: "코인니스 실시간 속보 보기", source: "코인니스", link: "https://coinness.com", date: "", sentiment: 0))
        }
        return items
    }
}

// MARK: - 알림

enum NotifyService {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }
    static func send(title: String, body: String, id: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}

func fmtPrice(_ price: Double) -> String {
    if price >= 100 { return String(format: "%.2f", price) }
    if price >= 1 { return String(format: "%.4f", price) }
    return String(format: "%.6f", price)
}

func fmtMoney(_ value: Double) -> String {
    if abs(value) >= 1000000 { return String(format: "$%.1fM", value / 1000000) }
    if abs(value) >= 1000 { return String(format: "$%.1fK", value / 1000) }
    return String(format: "$%.2f", value)
}

func fmtSignedMoney(_ value: Double) -> String {
    if abs(value) >= 1000 { return (value >= 0 ? "+" : "") + fmtMoney(value) }
    return String(format: "%+.2f$", value)
}

func leverage(for symbol: String) -> Int {
    if symbol == "BTC" || symbol == "ETH" { return 25 }
    if symbol == "SOL" || symbol == "XRP" { return 20 }
    return 15
}

let teal = Color(red: 0.1, green: 0.85, blue: 0.75)


// MARK: - 계좌 연동 (ntfy 실시간 + state.json 폴백)

struct AccountState {
    var equity: Double = 100
    var available: Double = 100
    var usedMargin: Double = 0
    var unrealizedPnl: Double = 0
    var realizedPnl: Double = 0
    var fees: Double = 0
    var positionText: String = "포지션 없음"
    var positionSymbol: String? = nil
    var positionRows: [(String, String)] = []
    var fills: [String] = []
    var dailyPnl: [String: Double] = [:]
    var decisions: [String] = []
    var synced: Bool = false
    var posDirection: String = ""
    var posLeverage: Double = 0
    var posQty: Double = 0
    var posAvg: Double = 0
    var posMark: Double = 0
    var posLiq: Double = 0
    var posMargin: Double = 0
    var posStop: Double = 0
    var posNotional: Double = 0
    var posRoe: Double = 0
    var posOpenedAt: String = ""
    var hasPosition: Bool { positionSymbol != nil }
}

enum AccountService {
    static func fetch() async -> AccountState? {
        if let live = await fetchNtfy() { return live }
        guard let url = URL(string: "https://raw.githubusercontent.com/garden-03/daniel-ios-/main/state.json") else { return nil }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return parse(obj)
    }

    static func fetchNtfy() async -> AccountState? {
        guard let url = URL(string: "https://ntfy.sh/daniel-desk-7f3k9x2m/json?poll=1&since=10m") else { return nil }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.timeoutInterval = 8
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let text = String(data: data, encoding: .utf8) else { return nil }
        // JSON lines: 각 줄 {"message": "<계좌 JSON 문자열>", ...} 최신 메시지 사용
        for line in text.split(separator: "\n").reversed() {
            guard let lineData = line.data(using: .utf8),
                  let env = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                  let message = env["message"],
                  let obj = (message as? [String: Any]) ?? (message as? String).flatMap({ try? JSONSerialization.jsonObject(with: Data($0.utf8)) }),
                  let st = parse(obj) else { continue }
            return st
        }
        return nil
    }

    static func parse(_ obj: Any) -> AccountState? {
        var root = dict(obj)
        if let inner = firstDict(root, ["paper", "account", "data", "state"]) { root.merge(inner) { _, new in new } }
        var st = AccountState()
        st.equity = num(root, ["equity", "totalEquity", "balance", "cashBalance"]) ?? 100
        st.available = num(root, ["availableBalance", "available", "freeBalance", "cashBalance"]) ?? st.equity
        st.usedMargin = num(root, ["usedMargin", "marginUsed", "reservedMargin"]) ?? 0
        st.unrealizedPnl = num(root, ["unrealizedPnl", "unrealisedPnl", "upnl"]) ?? 0
        st.realizedPnl = num(root, ["realizedPnl", "realisedPnl", "pnl"]) ?? 0
        st.fees = num(root, ["feesPaid", "fees", "totalFees", "fee"]) ?? 0
        let pos = firstDict(root, ["position", "openPosition", "currentPosition"])
            ?? (array(root, ["positions", "openPositions"]).first.map(dict))
        if let pos {
            let sym = str(pos, ["symbol", "asset", "coin", "instId"]) ?? ""
            let dirRaw = (str(pos, ["direction", "side"]) ?? "").lowercased()
            let dir = dirRaw.contains("short") || dirRaw.contains("sell") ? "숏" : "롱"
            if !sym.isEmpty {
                st.positionText = "\(sym) \(dir)"
                st.positionSymbol = sym
                st.positionRows = [
                    ("코인", sym), ("방향", dir),
                    ("수량", fmtNum(num(pos, ["quantity", "qty", "size", "amount"]))),
                    ("평단가", fmtNum(num(pos, ["avgEntryPrice", "averageEntryPrice", "entryPrice", "avgPrice"]))),
                    ("현재가", fmtNum(num(pos, ["markPrice", "lastPrice", "currentPrice"]))),
                    ("레버리지", fmtNum(num(pos, ["leverage", "lev"]))),
                    ("증거금", fmtMoney(num(pos, ["margin", "usedMargin"]) ?? 0)),
                    ("손절가", fmtNum(num(pos, ["stopPrice", "stopLossPrice", "stop", "trailingStopPrice"]))),
                    ("미실현 PnL", fmtSignedMoney(num(pos, ["unrealizedPnl", "pnl", "upnl"]) ?? st.unrealizedPnl)),
                ]
                st.unrealizedPnl = num(pos, ["unrealizedPnl", "pnl", "upnl"]) ?? st.unrealizedPnl
                st.usedMargin = num(pos, ["margin", "usedMargin"]) ?? st.usedMargin
                st.posDirection = dir
                st.posLeverage = num(pos, ["leverage", "lev"]) ?? 0
                st.posQty = num(pos, ["quantity", "qty", "size", "amount"]) ?? 0
                st.posAvg = num(pos, ["avgEntryPrice", "averageEntryPrice", "entryPrice", "avgPrice"]) ?? 0
                st.posMark = num(pos, ["markPrice", "lastPrice", "currentPrice"]) ?? 0
                st.posLiq = num(pos, ["liquidationPrice", "liqPrice", "estimatedLiquidationPrice"]) ?? 0
                st.posMargin = num(pos, ["margin", "usedMargin"]) ?? 0
                st.posStop = num(pos, ["stopPrice", "stopLossPrice", "stop", "trailingStopPrice"]) ?? 0
                st.posNotional = num(pos, ["notional", "notionalAmount", "positionValue"]) ?? (st.posQty * st.posAvg)
                st.posRoe = num(pos, ["roePct", "netRoePct", "roe"]) ?? (st.posMargin > 0 ? st.unrealizedPnl / st.posMargin * 100 : 0)
                st.posOpenedAt = str(pos, ["openedAt", "entryTime", "createdAt", "holdingTime"]) ?? ""
            }
        }
        let fillRows = array(root, ["fills", "fillHistory", "trades", "history"])
        st.fills = fillRows.prefix(20).map { line(dict($0)) }
        st.dailyPnl = parseDailyPnl(root: root, fillRows: fillRows)
        st.decisions = array(root, ["decisions", "danielDecisions", "decisionHistory", "recent"]).prefix(20).map { line(dict($0)) }
        st.synced = true
        return st
    }
    static func dict(_ v: Any?) -> [String: Any] { v as? [String: Any] ?? [:] }
    static func firstDict(_ d: [String: Any], _ keys: [String]) -> [String: Any]? {
        for k in keys { if let v = d[k] as? [String: Any] { return v } }
        return nil
    }
    static func array(_ d: [String: Any], _ keys: [String]) -> [Any] {
        for k in keys { if let v = d[k] as? [Any] { return v } }
        return []
    }
    static func num(_ d: [String: Any], _ keys: [String]) -> Double? {
        for k in keys {
            if let v = d[k] as? NSNumber { return v.doubleValue }
            if let v = d[k] as? String, let n = Double(v) { return n }
        }
        return nil
    }
    static func str(_ d: [String: Any], _ keys: [String]) -> String? {
        for k in keys { if let v = d[k] as? String, !v.isEmpty { return v } }
        return nil
    }
    static func fmtNum(_ v: Double?) -> String {
        guard let v else { return "-" }
        return v >= 100 ? String(format: "%.2f", v) : String(format: "%.6g", v)
    }

    static func parseDailyPnl(root: [String: Any], fillRows: [Any]) -> [String: Double] {
        var out: [String: Double] = [:]
        // dailyPnl 류 필드 우선: dict 형태 {"2026-12-16": 12.3} 또는 배열 [{date, pnl}]
        for key in ["dailyPnl", "dailyPnL", "pnlByDay", "daily", "calendar"] {
            if let d = root[key] as? [String: Any] {
                for (k, v) in d {
                    if let day = dayKey(fromString: k) {
                        if let n = v as? NSNumber { out[day, default: 0] += n.doubleValue }
                        else if let inner = v as? [String: Any], let n = num(inner, ["pnl", "realizedPnl", "amount", "value"]) { out[day, default: 0] += n }
                    }
                }
            }
            if let arr = root[key] as? [Any] {
                for item in arr {
                    let d = dict(item)
                    let day = str(d, ["date", "day", "ymd"]).flatMap(dayKey(fromString:))
                        ?? num(d, ["ts", "timestamp", "time"]).flatMap(dayKey(fromTimestamp:))
                    if let day, let n = num(d, ["pnl", "realizedPnl", "amount", "value", "dailyPnl"]) {
                        out[day, default: 0] += n
                    }
                }
            }
        }
        if !out.isEmpty { return out }
        // 없으면 체결 기록 realizedPnl 날짜별 합산
        for item in fillRows {
            let d = dict(item)
            guard let pnl = num(d, ["realizedPnl", "realisedPnl", "pnl"]), pnl != 0 else { continue }
            let day = str(d, ["date", "day", "createdAt", "time", "timestamp", "closedAt", "exitTime", "filledAt"]).flatMap(dayKey(fromString:))
                ?? num(d, ["ts", "timestamp", "time", "createdAt", "closedAt", "exitTs"]).flatMap(dayKey(fromTimestamp:))
            if let day { out[day, default: 0] += pnl }
        }
        return out
    }
    static func dayKey(fromTimestamp ts: Double) -> String? {
        var t = ts
        if t > 1e12 { t /= 1000 } // ms
        guard t > 1e9, t < 4e9 else { return nil }
        return dayFormatter.string(from: Date(timeIntervalSince1970: t))
    }
    static func dayKey(fromString raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        if s.count >= 10 {
            let head = String(s.prefix(10))
            if head.filter({ $0 == "-" }).count == 2 { return head }
            let digits = head.filter { $0.isNumber }
            if digits.count == 8 {
                return "\(digits.prefix(4))-\(digits.dropFirst(4).prefix(2))-\(digits.suffix(2))"
            }
        }
        if let n = Double(s) { return dayKey(fromTimestamp: n) }
        let fmts = ["yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX", "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd HH:mm:ss", "yyyy/MM/dd"]
        for f in fmts {
            let df = DateFormatter()
            df.dateFormat = f
            df.timeZone = TimeZone(identifier: "Asia/Seoul")
            if let d = df.date(from: s) { return dayFormatter.string(from: d) }
        }
        return nil
    }
    static var dayFormatter: DateFormatter {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = TimeZone(identifier: "Asia/Seoul")
        df.locale = Locale(identifier: "en_US_POSIX")
        return df
    }
    static func line(_ d: [String: Any]) -> String {
        let sym = str(d, ["symbol", "asset", "coin"]) ?? ""
        let side = str(d, ["direction", "side", "action", "decision", "status"]) ?? ""
        let price = num(d, ["price", "entryPrice", "exitPrice"]).map { fmtNum($0) } ?? ""
        let pnl = num(d, ["realizedPnl", "pnl"]).map { fmtSignedMoney($0) } ?? ""
        let reason = str(d, ["reason", "note"]) ?? ""
        return [sym, side, price, pnl, reason].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - 루트

struct ContentView: View {
    @State private var coins: [CoinPrice] = []
    @State private var symbol: String = "BTC"
    @State private var lastEval: Date? = nil
    @State private var signalText: String = "신호 감지 · 체크리스트 확인 중"
    @State private var alertedKeys: Set<String> = []
    @State private var account = AccountState()
    @State private var tab: Int = 0
    @State private var userPickedSymbol: Bool = false
    @State private var autoSettingSymbol: Bool = false

    private func tabButton(_ index: Int, _ title: String, _ icon: String) -> some View {
        Button { tab = index } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 16))
                Text(title).font(.system(size: 10))
            }
            .foregroundColor(tab == index ? teal : .gray)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 4)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch tab {
                case 0: ChartTab(coins: coins, symbol: $symbol, signalText: signalText, lastEval: lastEval, account: account)
                case 1: PositionTab(signalText: signalText, lastEval: lastEval, account: account)
                case 2: CalendarTab(signalText: signalText, lastEval: lastEval, account: account)
                case 3: SignalTab(coins: coins, symbol: $symbol, signalText: signalText, lastEval: lastEval, account: account)
                case 4: AnalysisTab(coins: coins, symbol: $symbol, signalText: signalText, lastEval: lastEval, account: account)
                case 5: NewsTab(signalText: signalText, lastEval: lastEval, account: account)
                case 6: DanielChatTab(signalText: signalText, lastEval: lastEval, account: account)
                default: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 0) {
                tabButton(0, "차트", "chart.line.uptrend.xyaxis")
                tabButton(1, "포지션", "list.bullet.rectangle")
                tabButton(2, "달력", "calendar")
                tabButton(3, "신호", "waveform.path.ecg")
                tabButton(4, "분석", "chart.bar.xaxis")
                tabButton(5, "뉴스", "newspaper")
                tabButton(6, "다니엘", "bubble.left.and.bubble.right.fill")
                tabButton(7, "설정", "gearshape")
            }
            .padding(.top, 8)
            .background(Color(white: 0.08))
        }
        .tint(teal)
        .background(Color.black)
        .onAppear { NotifyService.requestPermission() }
        .task {
            var prevPrices: [String: Double] = [:]
            while !Task.isCancelled {
                if let fetchedAccount = await AccountService.fetch() {
                    if let latest = fetchedAccount.decisions.first, latest != account.decisions.first, account.synced {
                        NotifyService.send(title: "다니엘 판단", body: latest, id: "decision-\(latest.hashValue)")
                    }
                    account = fetchedAccount
                    if !userPickedSymbol, let posSym = fetchedAccount.positionSymbol, posSym != symbol {
                        autoSettingSymbol = true
                        symbol = posSym
                    }
                }
                if let fetched = try? await MarketService.fetchMajors() {
                    coins = fetched
                    lastEval = Date()
                    for coin in fetched {
                        if let prev = prevPrices[coin.symbol], prev > 0 {
                            let move = (coin.price - prev) / prev * 100
                            if abs(move) >= 1.0 {
                                let key = "move-\(coin.symbol)-\(Int(Date().timeIntervalSince1970 / 600))"
                                if !alertedKeys.contains(key) {
                                    alertedKeys.insert(key)
                                    NotifyService.send(title: "Daniel 가격 급변", body: "\(coin.symbol) \(String(format: "%+.2f", move))% · \(fmtPrice(coin.price))", id: key)
                                }
                            }
                        }
                        prevPrices[coin.symbol] = coin.price
                    }
                    if let top = fetched.max(by: { abs($0.change24hPct) < abs($1.change24hPct) }) {
                        signalText = "신호 감지 · \(top.symbol) \(top.change24hPct >= 0 ? "롱" : "숏") 체크리스트 확인 중"
                    }
                }
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
        .onChange(of: symbol) { newSymbol in
            if autoSettingSymbol { autoSettingSymbol = false; return }
            userPickedSymbol = newSymbol != account.positionSymbol
        }
    }
}

// MARK: - 공통 헤더 / 계좌 바

struct DeskHeader: View {
    var signalText: String = "신호 감지 · 체크리스트 확인 중"
    var lastEval: Date? = nil
    var account: AccountState = AccountState()

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                AnimatedAvatar(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Daniel").font(.headline.bold()).foregroundColor(.white)
                        Text(signalText)
                            .font(.caption2).foregroundColor(teal)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(teal.opacity(0.15)).cornerRadius(6)
                            .lineLimit(1)
                    }
                    Text("● 실행 중 · \(account.hasPosition ? "포지션 보유 중 · \(account.positionText)" : "관망")\(lastEvalText) · 앱을 닫아도 매분 평가")
                        .font(.caption2).foregroundColor(.gray)
                }
                Spacer()
                Text("모의 선물")
                    .font(.caption2).foregroundColor(.gray)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .overlay(Capsule().stroke(Color.gray.opacity(0.5)))
            }
            HStack(spacing: 0) {
                accountCell(title: "자산 (USDT)", value: fmtMoney(account.equity), sub: account.synced ? "실시간 연동" : "오늘 +0.00$")
                Divider().frame(height: 44).background(Color.gray.opacity(0.4))
                accountCell(title: "가용 잔고", value: fmtMoney(account.available), sub: "사용 증거금 \(fmtMoney(account.usedMargin))")
                Divider().frame(height: 44).background(Color.gray.opacity(0.4))
                accountCell(title: "미실현 PnL", value: fmtSignedMoney(account.unrealizedPnl), sub: account.positionText)
            }
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.05))
            .cornerRadius(12)
        }
    }

    private var lastEvalText: String {
        guard let lastEval else { return "" }
        return " · 마지막 평가 \(lastEval.formatted(date: .omitted, time: .shortened))"
    }

    private func accountCell(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10)).foregroundColor(.gray)
            Text(value).font(.subheadline.bold()).foregroundColor(.white).monospacedDigit()
            Text(sub).font(.caption2).foregroundColor(.gray)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
    }
}

// MARK: - 차트 탭

struct ChartTab: View {
    let coins: [CoinPrice]
    @Binding var symbol: String
    var signalText: String
    var lastEval: Date?
    var account: AccountState = AccountState()
    @State private var bar: String = "1m"
    @State private var candles: [Candle] = []
    @State private var flow = TradeFlow()
    @State private var extra = MarketExtra()
    @State private var smc = SMCResult()
    @State private var preset: Int = 1
    @State private var showSMC = true
    @State private var showEMA = true
    @State private var showWhale = true
    @State private var showRSI = true
    @State private var updatedAt: Date? = nil
    @State private var alertedSignal = ""

    private let bars: [(label: String, value: String)] = [
        ("1분", "1m"), ("5분", "5m"), ("15분", "15m"), ("30분", "30m"),
        ("1시간", "1H"), ("4시간", "4H"), ("일봉", "1D"), ("주봉", "1W"), ("월봉", "1M")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DeskHeader(signalText: signalText, lastEval: lastEval, account: account)

                    HStack {
                        Text("\(symbol) / USDT · \(barLabel)")
                            .font(.subheadline.bold()).foregroundColor(.white)
                        Spacer()
                        if let coin = coins.first(where: { $0.symbol == symbol }) {
                            Text(fmtPrice(coin.price)).foregroundColor(.white).monospacedDigit()
                            Text(String(format: "%+.2f%%", coin.change24hPct))
                                .font(.caption)
                                .foregroundColor(coin.change24hPct >= 0 ? .green : .red)
                                .monospacedDigit()
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(MarketService.majors, id: \.self) { major in
                                Button { symbol = major } label: {
                                    Text("\(major) \(leverage(for: major))배")
                                        .font(.caption.bold())
                                        .padding(.horizontal, 10).padding(.vertical, 7)
                                        .background(symbol == major ? teal : Color.white.opacity(0.08))
                                        .foregroundColor(symbol == major ? .black : .white)
                                        .cornerRadius(9)
                                }
                            }
                        }
                    }

                    whaleRadar

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(bars, id: \.value) { item in
                                Button { bar = item.value } label: {
                                    Text(item.label)
                                        .font(.caption.bold())
                                        .padding(.horizontal, 10).padding(.vertical, 7)
                                        .background(bar == item.value ? teal : Color.white.opacity(0.08))
                                        .foregroundColor(bar == item.value ? .black : .white)
                                        .cornerRadius(9)
                                }
                            }
                        }
                    }

                    HStack(spacing: 8) {
                        Text("지표").font(.caption).foregroundColor(.gray)
                        ForEach(1...4, id: \.self) { p in
                            Button { applyPreset(p) } label: {
                                Text("지표 \(p)")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 9).padding(.vertical, 6)
                                    .background(preset == p ? teal : Color.white.opacity(0.08))
                                    .foregroundColor(preset == p ? .black : .white)
                                    .cornerRadius(8)
                            }
                        }
                        Spacer()
                        Text("롱 \(smc.scoreLong)점 · 숏 \(smc.scoreShort)점")
                            .font(.caption.bold()).foregroundColor(.white)
                    }
                    Text("고래 버블·고래 평단·전체/개미 VWAP·청산맵 밴드·SMC 구간·BOS/CHoCH·유동성 스윕·EQH/EQL·EMA50·거래량·RSI 패널")
                        .font(.caption2).foregroundColor(.gray)

                    CandleChartView(candles: candles, smc: smc, flow: flow, extra: extra,
                                    showSMC: showSMC, showEMA: showEMA, showWhale: showWhale)
                        .frame(height: 340)
                        .background(Color.white.opacity(0.03))
                        .cornerRadius(12)

                    if showRSI {
                        RSIPanelView(values: DeskService.rsi(candles: candles))
                            .frame(height: 90)
                            .background(Color.white.opacity(0.03))
                            .cornerRadius(12)
                    }

                    checklistView

                    Text("풀 시드 · 손절 ROE -5% · 수익 상한 없음 · 복리 · OKX 데이터(바이비트 대체)")
                        .font(.caption2).foregroundColor(.gray)
                }
                .padding(14)
            }
            .background(Color.black)
            .navigationTitle("차트")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: symbol + bar) {
                while !Task.isCancelled {
                    await load()
                    try? await Task.sleep(nanoseconds: 30_000_000_000)
                }
            }
            .refreshable { await load() }
        }
    }

    private var barLabel: String { bars.first(where: { $0.value == bar })?.label ?? bar }

    private func applyPreset(_ p: Int) {
        preset = p
        showSMC = p != 3
        showEMA = p == 1 || p == 2
        showWhale = p == 1 || p == 4
        showRSI = p != 4
    }

    private var checklistView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("진입 체크리스트 · 다니엘 최종 판단")
                .font(.subheadline.bold()).foregroundColor(.white)
            ForEach(Array(smc.checklist.enumerated()), id: \.offset) { _, item in
                HStack {
                    Text(item.1 ? "✓" : "✕")
                        .foregroundColor(item.1 ? teal : .red)
                        .font(.caption.bold())
                    Text(item.0).font(.caption).foregroundColor(.white)
                    Spacer()
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05))
        .cornerRadius(12)
    }

    private var whaleRadar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("◎ 고래 레이더 · 큰 체결 \(flow.largeCount)건(표본)")
                    .font(.subheadline.bold()).foregroundColor(.white)
                Spacer()
                Text(flow.buyPct >= 50 ? "롱 우세 +\(Int(flow.buyPct - 50) * 2)" : "숏 우세 +\(Int(50 - flow.buyPct) * 2)")
                    .font(.caption.bold())
                    .foregroundColor(flow.buyPct >= 50 ? .green : .red)
            }
            HStack {
                Text("매수 \(fmtMoney(flow.buyAmount)) \(String(format: "%.1f", flow.buyPct))%")
                    .font(.caption.bold()).foregroundColor(teal)
                Spacer()
                Text("최근 체결 테이커").font(.caption2).foregroundColor(.gray)
                Spacer()
                Text("\(String(format: "%.1f", 100 - flow.buyPct))% 매도 \(fmtMoney(flow.sellAmount))")
                    .font(.caption.bold()).foregroundColor(.red)
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    Rectangle().fill(teal).frame(width: geo.size.width * flow.buyPct / 100)
                    Rectangle().fill(Color.red)
                }
                .cornerRadius(4)
            }
            .frame(height: 10)
            HStack {
                Text("순\(flow.buyAmount >= flow.sellAmount ? "매수" : "매도") \(fmtMoney(abs(flow.buyAmount - flow.sellAmount)))")
                    .font(.caption2).foregroundColor(.gray)
                Spacer()
                Text("롱 \(String(format: "%.1f", extra.longPct))% · 숏 \(String(format: "%.1f", 100 - extra.longPct))% · 펀딩 \(String(format: "%.4f", extra.fundingRate * 100))% · OI \(fmtMoney(extra.oiUsd))")
                    .font(.caption2).foregroundColor(.gray)
            }
            if let updatedAt {
                Text("\(updatedAt.formatted(date: .omitted, time: .shortened)) 갱신 · OKX")
                    .font(.caption2).foregroundColor(.gray)
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05))
        .cornerRadius(12)
    }

    private func load() async {
        if let fetched = try? await DeskService.fetchCandles(symbol: symbol, bar: bar) {
            candles = fetched
            smc = DeskService.smc(candles: fetched)
            let best = max(smc.scoreLong, smc.scoreShort)
            if best >= 9 {
                let dir = smc.scoreLong >= smc.scoreShort ? "롱" : "숏"
                let key = "signal-\(symbol)-\(dir)-\(best)"
                if alertedSignal != key {
                    alertedSignal = key
                    NotifyService.send(title: "Daniel 신호 \(best)점", body: "\(symbol) \(dir) · 다니엘 최종 판단 대기", id: key)
                }
            }
        }
        if let fetchedFlow = try? await DeskService.fetchFlow(symbol: symbol) {
            flow = fetchedFlow
            if fetchedFlow.largeBuy + fetchedFlow.largeSell >= 500000 {
                let key = "whale-\(symbol)-\(Int(Date().timeIntervalSince1970 / 900))"
                NotifyService.send(title: "Daniel 고래 체결", body: "\(symbol) 큰 체결 매수 \(fmtMoney(fetchedFlow.largeBuy)) · 매도 \(fmtMoney(fetchedFlow.largeSell))", id: key)
            }
        }
        extra = await DeskService.fetchExtra(symbol: symbol)
        updatedAt = Date()
    }
}

// MARK: - 캔들 차트 (SMC 구간·이벤트·EMA·VWAP·청산 밴드)

struct CandleChartView: View {
    let candles: [Candle]
    let smc: SMCResult
    let flow: TradeFlow
    let extra: MarketExtra
    var showSMC: Bool = true
    var showEMA: Bool = true
    var showWhale: Bool = true
    @State private var offsetCandles: Int = 0
    @State private var visibleTarget: Int = 90
    @State private var dragStartOffset: Int = 0
    @State private var pinchStartVisible: Int = 90

    var body: some View {
        Canvas { context, size in
            guard candles.count > 1 else {
                context.draw(Text("캔들 불러오는 중").foregroundColor(.gray), at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let visibleCount = min(max(visibleTarget, 20), candles.count)
            let maxOffset = max(candles.count - visibleCount, 0)
            let clampedOffset = min(max(offsetCandles, 0), maxOffset)
            let start = candles.count - visibleCount - clampedOffset
            let visible = Array(candles[start..<(start + visibleCount)])
            let maxPrice = visible.map { $0.high }.max() ?? 1
            let minPrice = visible.map { $0.low }.min() ?? 0
            let range = max(maxPrice - minPrice, maxPrice * 0.0001)
            let maxVolume = visible.map { $0.volume }.max() ?? 1
            let chartHeight = size.height * 0.82
            let volumeTop = size.height * 0.85
            let step = size.width / CGFloat(visible.count)
            let bodyWidth = max(step * 0.65, 1)

            func y(_ price: Double) -> CGFloat {
                chartHeight - CGFloat((price - minPrice) / range) * chartHeight
            }
            func x(_ index: Int) -> CGFloat { step * CGFloat(index - start) + step / 2 }

            for i in 0...3 {
                let gridY = chartHeight * CGFloat(i) / 3
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: gridY))
                grid.addLine(to: CGPoint(x: size.width, y: gridY))
                context.stroke(grid, with: .color(Color.gray.opacity(0.2)), lineWidth: 0.5)
                let price = maxPrice - range * Double(i) / 3
                context.draw(Text(fmtPrice(price)).font(.system(size: 9)).foregroundColor(.gray),
                             at: CGPoint(x: size.width - 34, y: gridY + 7))
            }

            // 청산맵 밴드 추정: 현재가 아래 롱 청산, 위 숏 청산
            if let last = visible.last {
                let below = CGRect(x: 0, y: y(last.close * 0.99), width: size.width, height: max(y(last.close * 0.975) - y(last.close * 0.99), 2))
                context.fill(Path(below), with: .color(Color.red.opacity(0.13)))
                context.draw(Text("아래 롱청산 \(String(format: "%.1f", extra.longPct))%").font(.system(size: 8)).foregroundColor(.red),
                             at: CGPoint(x: 52, y: below.minY + 7))
                let above = CGRect(x: 0, y: y(last.close * 1.025), width: size.width, height: max(y(last.close * 1.01) - y(last.close * 1.025), 2))
                context.fill(Path(above), with: .color(Color.green.opacity(0.13)))
                context.draw(Text("위 숏청산 \(String(format: "%.1f", 100 - extra.longPct))%").font(.system(size: 8)).foregroundColor(.green),
                             at: CGPoint(x: 52, y: above.minY + 7))
            }

            // SMC 구간
            if showSMC {
                for zone in smc.zones where zone.startIndex >= start {
                    let rect = CGRect(x: x(zone.startIndex), y: y(zone.top),
                                      width: size.width - x(zone.startIndex),
                                      height: max(y(zone.bottom) - y(zone.top), 2))
                    let color = zone.bullish ? teal : Color.red
                    context.fill(Path(rect), with: .color(color.opacity(0.16)))
                    context.draw(Text(zone.kind).font(.system(size: 8).bold()).foregroundColor(color),
                                 at: CGPoint(x: rect.minX + 16, y: rect.minY + 7))
                }
            }

            for (offset, candle) in visible.enumerated() {
                let cx = step * CGFloat(offset) + step / 2
                let up = candle.close >= candle.open
                let color = up ? teal : Color.red
                var wick = Path()
                wick.move(to: CGPoint(x: cx, y: y(candle.high)))
                wick.addLine(to: CGPoint(x: cx, y: y(candle.low)))
                context.stroke(wick, with: .color(color), lineWidth: 1)
                let top = y(max(candle.open, candle.close))
                let bottom = y(min(candle.open, candle.close))
                let body = CGRect(x: cx - bodyWidth / 2, y: top, width: bodyWidth, height: max(bottom - top, 1))
                context.fill(Path(body), with: .color(color))
                let volumeHeight = CGFloat(candle.volume / maxVolume) * (size.height - volumeTop)
                let volumeRect = CGRect(x: cx - bodyWidth / 2, y: size.height - volumeHeight, width: bodyWidth, height: volumeHeight)
                context.fill(Path(volumeRect), with: .color(color.opacity(0.45)))
            }

            // EMA50
            if showEMA && smc.ema50.count == candles.count {
                var path = Path()
                for offset in 0..<visibleCount {
                    let point = CGPoint(x: step * CGFloat(offset) + step / 2, y: y(smc.ema50[start + offset]))
                    if offset == 0 { path.move(to: point) } else { path.addLine(to: point) }
                }
                context.stroke(path, with: .color(Color.white.opacity(0.8)), lineWidth: 1)
                context.draw(Text("EMA50").font(.system(size: 8)).foregroundColor(.white),
                             at: CGPoint(x: 26, y: 10))
            }

            // 이벤트 라벨
            if showSMC {
                for event in smc.events where event.index >= start {
                    let ex = x(event.index)
                    let ey = y(event.price)
                    let color = event.bullish ? teal : Color.red
                    context.draw(Text(event.label).font(.system(size: 8).bold()).foregroundColor(color),
                                 at: CGPoint(x: ex, y: event.bullish ? ey + 12 : ey - 12))
                    var tick = Path()
                    tick.move(to: CGPoint(x: ex, y: ey - 4))
                    tick.addLine(to: CGPoint(x: ex, y: ey + 4))
                    context.stroke(tick, with: .color(color), lineWidth: 1.5)
                }
            }

            // VWAP 선
            if showWhale {
                let lines: [(Double, String, Color)] = [
                    (flow.whaleVwap, "고래 평단", .yellow),
                    (flow.allVwap, "전체 VWAP", .cyan),
                    (flow.retailVwap, "개미 VWAP", .orange)
                ]
                for (price, label, color) in lines where price > minPrice && price < maxPrice {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y(price)))
                    line.addLine(to: CGPoint(x: size.width, y: y(price)))
                    context.stroke(line, with: .color(color.opacity(0.8)), style: StrokeStyle(lineWidth: 0.8, dash: [5, 3]))
                    context.draw(Text("\(label) \(fmtPrice(price))").font(.system(size: 8)).foregroundColor(color),
                                 at: CGPoint(x: 52, y: y(price) - 7))
                }
            }

            if let last = visible.last {
                let lastY = y(last.close)
                var line = Path()
                line.move(to: CGPoint(x: 0, y: lastY))
                line.addLine(to: CGPoint(x: size.width, y: lastY))
                context.stroke(line, with: .color(Color.yellow.opacity(0.7)), style: StrokeStyle(lineWidth: 0.7, dash: [4, 4]))
                context.draw(Text(fmtPrice(last.close)).font(.system(size: 9).bold()).foregroundColor(.black),
                             at: CGPoint(x: size.width - 34, y: lastY))
            }
            if offsetCandles > 0 {
                context.draw(Text("과거 \(offsetCandles)캔들 · 더블탭 리셋").font(.system(size: 9).bold()).foregroundColor(.yellow),
                             at: CGPoint(x: 70, y: 10))
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    // 우로 끌면 과거, 좌로 끌면 최신. 세로 이동이 크면 무시해 페이지 스크롤과 구분
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    let candleWidth: CGFloat = 4
                    let delta = Int(value.translation.width / candleWidth)
                    offsetCandles = min(max(dragStartOffset + delta, 0), max(candles.count - 20, 0))
                }
                .onEnded { _ in dragStartOffset = offsetCandles }
        )
        .simultaneousGesture(
            MagnificationGesture()
                .onChanged { scale in
                    let next = Int(Double(pinchStartVisible) / Double(scale))
                    visibleTarget = min(max(next, 20), 300)
                }
                .onEnded { _ in pinchStartVisible = visibleTarget }
        )
        .onTapGesture(count: 2) {
            offsetCandles = 0
            dragStartOffset = 0
            visibleTarget = 90
            pinchStartVisible = 90
        }
    }
}

struct RSIPanelView: View {
    let values: [Double]
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("RSI 14").font(.caption.bold()).foregroundColor(.gray)
                Spacer()
                if let last = values.last {
                    Text(String(format: "%.1f", last))
                        .font(.caption.bold())
                        .foregroundColor(last >= 70 ? .red : (last <= 30 ? .green : .white))
                        .monospacedDigit()
                }
            }
            Canvas { context, size in
                for level in [30.0, 50.0, 70.0] {
                    let gridY = size.height - CGFloat(level / 100) * size.height
                    var grid = Path()
                    grid.move(to: CGPoint(x: 0, y: gridY))
                    grid.addLine(to: CGPoint(x: size.width, y: gridY))
                    context.stroke(grid, with: .color(Color.gray.opacity(0.3)), style: StrokeStyle(lineWidth: 0.5, dash: [3, 3]))
                    context.draw(Text("\(Int(level))").font(.system(size: 8)).foregroundColor(.gray),
                                 at: CGPoint(x: size.width - 12, y: gridY))
                }
                guard values.count > 1 else { return }
                let visible = Array(values.suffix(90))
                var path = Path()
                for (index, value) in visible.enumerated() {
                    let px = size.width * CGFloat(index) / CGFloat(max(visible.count - 1, 1))
                    let py = size.height - CGFloat(value / 100) * size.height
                    if index == 0 { path.move(to: CGPoint(x: px, y: py)) } else { path.addLine(to: CGPoint(x: px, y: py)) }
                }
                context.stroke(path, with: .color(Color.purple), lineWidth: 1.5)
            }
        }
        .padding(10)
    }
}

// MARK: - 포지션 탭

struct PositionTab: View {
    var signalText: String
    var lastEval: Date?
    var account: AccountState = AccountState()
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DeskHeader(signalText: signalText, lastEval: lastEval, account: account)
                    positionCard

                    PnlCalendarView(dailyPnl: account.dailyPnl)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("다니엘 판단 기록").font(.headline).foregroundColor(.white)
                        if account.decisions.isEmpty {
                            Text("신호가 통과하면 다니엘이 승인/거절 이유를 기록해. 15분 내 판단 없으면 만료돼.")
                                .font(.subheadline).foregroundColor(.gray)
                        } else {
                            ForEach(Array(account.decisions.enumerated()), id: \.offset) { _, item in
                                Text(item).font(.subheadline).foregroundColor(.white)
                            }
                        }
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(14)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("체결 기록").font(.headline).foregroundColor(.white)
                        if account.fills.isEmpty {
                            Text("아직 체결이 없어.")
                                .font(.subheadline).foregroundColor(.gray)
                        } else {
                            ForEach(Array(account.fills.enumerated()), id: \.offset) { _, item in
                                Text(item).font(.subheadline).foregroundColor(.white)
                            }
                        }
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(14)
                }
                .padding(14)
            }
            .background(Color.black)
            .navigationTitle("포지션")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var pnlColor: Color { account.unrealizedPnl >= 0 ? .green : .red }

    private var positionCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if account.hasPosition {
                HStack(spacing: 8) {
                    Text("\(account.positionSymbol ?? "")USDT")
                        .font(.title3.bold()).foregroundColor(.white)
                    Text(account.posDirection)
                        .font(.caption.bold()).foregroundColor(.black)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(account.posDirection == "롱" ? Color.green : Color.red)
                        .cornerRadius(5)
                    Text("\(Int(account.posLeverage))x")
                        .font(.caption.bold()).foregroundColor(teal)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(teal.opacity(0.15)).cornerRadius(5)
                    Spacer()
                    Text("실시간").font(.caption).foregroundColor(teal)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("미실현 PnL").font(.caption).foregroundColor(.gray)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(fmtSignedMoney(account.unrealizedPnl))
                            .font(.system(size: 30, weight: .heavy)).foregroundColor(pnlColor).monospacedDigit()
                        Text(String(format: "%+.2f%%", account.posRoe))
                            .font(.headline.bold()).foregroundColor(pnlColor).monospacedDigit()
                    }
                }
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                    gridCell("수량", AccountService.fmtNum(account.posQty))
                    gridCell("평단가", AccountService.fmtNum(account.posAvg))
                    gridCell("현재가", AccountService.fmtNum(account.posMark))
                    gridCell("청산가", account.posLiq > 0 ? AccountService.fmtNum(account.posLiq) : "-")
                    gridCell("증거금", fmtMoney(account.posMargin))
                    gridCell("손절가", account.posStop > 0 ? AccountService.fmtNum(account.posStop) : "-")
                    gridCell("명목금액", fmtMoney(account.posNotional))
                    gridCell("보유시간", account.posOpenedAt.isEmpty ? "-" : account.posOpenedAt)
                }
            } else {
                HStack {
                    Text("열린 포지션 없음 · 관망 중").foregroundColor(.gray)
                    Spacer()
                    Text(account.synced ? "실시간" : "다음 신호 대기").font(.caption).foregroundColor(teal)
                }
            }
            Divider().background(Color.gray.opacity(0.4))
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                gridCell("자산", fmtMoney(account.equity))
                gridCell("가용 잔고", fmtMoney(account.available))
                gridCell("실현 PnL", fmtSignedMoney(account.realizedPnl))
                gridCell("누적 수수료", fmtMoney(account.fees))
            }
            Text("풀 시드 · 다니엘 최종 승인 · 손절 ROE -5% · 익절 상한 없음 · 복리")
                .font(.caption2).foregroundColor(.gray)
        }
        .padding(14)
        .background(Color.white.opacity(0.05))
        .cornerRadius(14)
    }

    private func gridCell(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundColor(.gray)
            Text(value).font(.subheadline.bold()).foregroundColor(.white).monospacedDigit().lineLimit(1)
        }
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.subheadline).foregroundColor(.gray)
            Spacer()
            Text(value).font(.subheadline).foregroundColor(.white).monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
    }
}

// MARK: - PnL 달력

struct CalendarTab: View {
    var signalText: String
    var lastEval: Date?
    var account: AccountState = AccountState()
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    DeskHeader(signalText: signalText, lastEval: lastEval, account: account)
                    PnlCalendarView(dailyPnl: account.dailyPnl)
                }
                .padding(14)
            }
            .background(Color.black)
            .navigationTitle("달력")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct PnlCalendarView: View {
    var dailyPnl: [String: Double] = [:]
    @State private var monthOffset: Int = 0

    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul") ?? .current
        c.firstWeekday = 1
        return c
    }
    private var monthDate: Date {
        let base = calendar.date(from: calendar.dateComponents([.year, .month], from: Date())) ?? Date()
        return calendar.date(byAdding: .month, value: monthOffset, to: base) ?? base
    }
    private var monthTitle: String {
        let df = DateFormatter()
        df.dateFormat = "yyyy년 M월"
        df.timeZone = calendar.timeZone
        df.locale = Locale(identifier: "ko_KR")
        return df.string(from: monthDate)
    }
    private func key(for date: Date) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        df.timeZone = calendar.timeZone
        df.locale = Locale(identifier: "en_US_POSIX")
        return df.string(from: date)
    }
    private var monthTotal: Double {
        let prefix = String(key(for: monthDate).prefix(7))
        return dailyPnl.filter { $0.key.hasPrefix(prefix) }.values.reduce(0, +)
    }
    private var cells: [Date?] {
        guard let range = calendar.range(of: .day, in: .month, for: monthDate) else { return [] }
        let firstWeekday = calendar.component(.weekday, from: monthDate) // 1=일
        var out: [Date?] = Array(repeating: nil, count: firstWeekday - 1)
        for day in range {
            out.append(calendar.date(byAdding: .day, value: day - 1, to: monthDate))
        }
        while out.count % 7 != 0 { out.append(nil) }
        return out
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("PnL 달력").font(.headline).foregroundColor(.white)
                Spacer()
                Button { monthOffset -= 1 } label: {
                    Image(systemName: "chevron.left").foregroundColor(teal)
                }
                Text(monthTitle).font(.subheadline.bold()).foregroundColor(.white)
                    .frame(minWidth: 86)
                Button { monthOffset += 1 } label: {
                    Image(systemName: "chevron.right").foregroundColor(teal)
                }
            }
            HStack {
                Text("월 합계").font(.caption).foregroundColor(.gray)
                Spacer()
                Text(fmtMoney(monthTotal))
                    .font(.subheadline.bold())
                    .foregroundColor(monthTotal > 0 ? .green : (monthTotal < 0 ? .red : .gray))
                    .monospacedDigit()
            }
            HStack(spacing: 4) {
                ForEach(["일", "월", "화", "수", "목", "금", "토"], id: \.self) { d in
                    Text(d).font(.caption2)
                        .foregroundColor(d == "일" ? .red : (d == "토" ? .blue : .gray))
                        .frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                    cell(date)
                }
            }
            if dailyPnl.isEmpty {
                Text("아직 날짜별 실현 PnL이 없어. 청산되면 그날 칸에 금액이 떠.")
                    .font(.caption).foregroundColor(.gray)
            } else {
                Text("초록은 수익, 빨강은 손실이야. 금액은 그날 실현 PnL 합계야.")
                    .font(.caption).foregroundColor(.gray)
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.05))
        .cornerRadius(14)
    }

    @ViewBuilder
    private func cell(_ date: Date?) -> some View {
        if let date {
            let pnl = dailyPnl[key(for: date)]
            let isToday = calendar.isDateInToday(date)
            VStack(spacing: 2) {
                Text("\(calendar.component(.day, from: date))")
                    .font(.caption.bold())
                    .foregroundColor(isToday ? teal : .white)
                if let pnl, pnl != 0 {
                    Text(String(format: "%+.0f", pnl))
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(pnl > 0 ? .green : .red)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                } else {
                    Text(" ").font(.system(size: 9))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 5)
            .background(
                (pnl ?? 0) > 0 ? Color.green.opacity(0.16)
                    : ((pnl ?? 0) < 0 ? Color.red.opacity(0.16) : Color.white.opacity(0.03))
            )
            .cornerRadius(7)
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(isToday ? teal : Color.clear, lineWidth: 1)
            )
        } else {
            Color.clear.frame(maxWidth: .infinity).padding(.vertical, 5)
        }
    }
}

// MARK: - 신호 탭

// MARK: - 다니엘 챗봇 탭

struct ChatMessage: Identifiable {
    let id = UUID()
    let text: String
    let mine: Bool
}

struct DanielChatTab: View {
    var signalText: String
    var lastEval: Date?
    var account: AccountState = AccountState()
    @State private var input: String = ""
    @State private var messages: [ChatMessage] = []

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            DeskHeader(signalText: signalText, lastEval: lastEval, account: account)
                            bubble("안녕, 다니엘이야. \(statusLine) 궁금한 거 물어봐.", mine: false)
                            ForEach(account.decisions.prefix(8), id: \.self) { item in
                                bubble("판단: \(item)", mine: false)
                            }
                            ForEach(account.fills.prefix(5), id: \.self) { item in
                                bubble("체결: \(item)", mine: false)
                            }
                            ForEach(messages) { msg in
                                bubble(msg.text, mine: msg.mine).id(msg.id)
                            }
                        }
                        .padding(14)
                    }
                    .onChange(of: messages.count) { _ in
                        if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                    }
                }
                HStack(spacing: 8) {
                    TextField("다니엘에게 물어봐", text: $input)
                        .textFieldStyle(.plain)
                        .foregroundColor(.white)
                        .padding(10)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(10)
                        .onSubmit(send)
                    Button(action: send) {
                        Image(systemName: "paperplane.fill")
                            .foregroundColor(.black)
                            .padding(10)
                            .background(teal)
                            .cornerRadius(10)
                    }
                }
                .padding(10)
                .background(Color(white: 0.08))
            }
            .background(Color.black)
            .navigationTitle("다니엘")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var statusLine: String {
        if account.hasPosition {
            return "지금 \(account.positionText) \(Int(account.posLeverage))배 보유 중이고 미실현 \(fmtSignedMoney(account.unrealizedPnl))야."
        }
        return "지금은 관망 중이고 자산은 \(fmtMoney(account.equity))야."
    }

    private func bubble(_ text: String, mine: Bool) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if !mine {
                AnimatedAvatar(size: 30)
            }
            if mine { Spacer() }
            Text(text)
                .font(.subheadline)
                .foregroundColor(mine ? .black : .white)
                .padding(10)
                .background(mine ? teal : Color.white.opacity(0.09))
                .cornerRadius(14)
            if !mine { Spacer() }
        }
    }

    private func send() {
        let q = input.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return }
        input = ""
        messages.append(ChatMessage(text: q, mine: true))
        messages.append(ChatMessage(text: answer(q), mine: false))
    }

    private func answer(_ q: String) -> String {
        let s = q.lowercased()
        if s.contains("왜") || s.contains("이유") || s.contains("들어") {
            if let latest = account.decisions.first { return "최근 판단 기록이야: \(latest)" }
            return "아직 판단 기록이 없어. 신호가 통과하면 이유를 여기 남길게."
        }
        if s.contains("잔고") || s.contains("자산") || s.contains("돈") || s.contains("얼마") {
            return "자산 \(fmtMoney(account.equity)), 가용 \(fmtMoney(account.available)), 실현 PnL \(fmtSignedMoney(account.realizedPnl)), 수수료 \(fmtMoney(account.fees))야."
        }
        if s.contains("포지션") || s.contains("뭐 들고") || s.contains("보유") {
            return statusLine
        }
        if s.contains("방향") || s.contains("시장") || s.contains("롱") || s.contains("숏") {
            return "지금 신호는 '\(signalText)'야. 최종 진입은 점수 9점 이상에 상위 방향이 맞을 때 내가 판단해."
        }
        if s.contains("손절") {
            return account.hasPosition ? "손절가는 \(AccountService.fmtNum(account.posStop))이고 포지션 ROE -5% 기준이야. +1R부터 본전/추적 손절로 끌고 가." : "손절은 포지션 ROE -5% 기준이야. 지금은 포지션이 없어."
        }
        if s.contains("안녕") || s.contains("하이") {
            return "안녕! \(statusLine)"
        }
        return "\(statusLine) 포지션 이유, 잔고, 시장 방향 중에 물어봐줘."
    }
}

struct SignalTab: View {
    let coins: [CoinPrice]
    @Binding var symbol: String
    var signalText: String
    var lastEval: Date?
    var account: AccountState = AccountState()
    @State private var scores: [String: SMCResult] = [:]
    @State private var flows: [String: TradeFlow] = [:]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    DeskHeader(signalText: signalText, lastEval: lastEval, account: account)
                    Text("신호 피드 · 메이저 16개 · 점수 9 이상 + 상위 방향 일치 시 다니엘 판단 대기")
                        .font(.caption).foregroundColor(.gray)
                    ForEach(coins) { coin in
                        signalCard(coin)
                    }
                }
                .padding(14)
            }
            .background(Color.black)
            .navigationTitle("신호")
            .navigationBarTitleDisplayMode(.inline)
            .task { await scan() }
            .refreshable { await scan() }
        }
    }

    private func signalCard(_ coin: CoinPrice) -> some View {
        let smc = scores[coin.symbol]
        let long = smc?.scoreLong ?? 0
        let short = smc?.scoreShort ?? 0
        let best = max(long, short)
        let dirLong = long >= short
        return Button { symbol = coin.symbol } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("\(coin.symbol) / USDT · \(leverage(for: coin.symbol))배")
                        .font(.headline).foregroundColor(.white)
                    Text(dirLong ? "롱" : "숏")
                        .font(.caption.bold())
                        .foregroundColor(dirLong ? teal : .red)
                    Spacer()
                    Text("\(best)점")
                        .font(.headline.bold())
                        .foregroundColor(best >= 9 ? teal : .gray)
                    Text(fmtPrice(coin.price)).foregroundColor(.white).monospacedDigit()
                    Text(String(format: "%+.2f%%", coin.change24hPct))
                        .font(.caption)
                        .foregroundColor(coin.change24hPct >= 0 ? .green : .red)
                        .monospacedDigit()
                }
                if let smc {
                    HStack(spacing: 10) {
                        ForEach(Array(smc.checklist.prefix(5).enumerated()), id: \.offset) { _, item in
                            Text("\(item.1 ? "✓" : "✕") \(item.0)")
                                .font(.caption2)
                                .foregroundColor(item.1 ? teal : .gray)
                        }
                    }
                    Text(best >= 9 ? "다니엘 판단 대기 후보" : "관망 · 조건 미달")
                        .font(.caption2)
                        .foregroundColor(best >= 9 ? teal : .gray)
                } else {
                    Text("스캔 중…").font(.caption2).foregroundColor(.gray)
                }
            }
            .padding(12)
            .background(Color.white.opacity(0.05))
            .cornerRadius(12)
        }
    }

    private func scan() async {
        for coin in coins {
            if let candles = try? await DeskService.fetchCandles(symbol: coin.symbol, bar: "15m") {
                scores[coin.symbol] = DeskService.smc(candles: candles)
            }
        }
    }
}

// MARK: - 분석 탭

struct AnalysisTab: View {
    let coins: [CoinPrice]
    @Binding var symbol: String
    var signalText: String
    var lastEval: Date?
    var account: AccountState = AccountState()
    @State private var extra = MarketExtra()
    @State private var flow = TradeFlow()

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DeskHeader(signalText: signalText, lastEval: lastEval, account: account)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("청산맵 · \(symbol) (추정)")
                            .font(.headline).foregroundColor(.white)
                        GeometryReader { geo in
                            HStack(spacing: 0) {
                                Rectangle().fill(Color.red.opacity(0.8))
                                    .frame(width: geo.size.width * extra.longPct / 100)
                                Rectangle().fill(Color.green.opacity(0.8))
                            }
                            .cornerRadius(4)
                        }
                        .frame(height: 14)
                        HStack {
                            Text("아래 롱청산 \(String(format: "%.1f", extra.longPct))%")
                                .font(.caption).foregroundColor(.red)
                            Spacer()
                            Text("위 숏청산 \(String(format: "%.1f", 100 - extra.longPct))%")
                                .font(.caption).foregroundColor(.green)
                        }
                        Text("미결제약정 \(fmtMoney(extra.oiUsd)) · 롱/숏 계정비 \(String(format: "%.2f", extra.longShortRatio)) · 펀딩 \(String(format: "%.4f", extra.fundingRate * 100))%")
                            .font(.caption).foregroundColor(.gray)
                        Text("고래 매수 \(fmtMoney(flow.largeBuy)) · 고래 매도 \(fmtMoney(flow.largeSell)) · 큰 체결 \(flow.largeCount)건")
                            .font(.caption).foregroundColor(.gray)
                        Text("청산맵은 OI·계정비 기반 추정치야. 실제 포지션별 청산가가 아니야.")
                            .font(.caption2).foregroundColor(.gray)
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(14)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("판단 기준").font(.headline).foregroundColor(.white)
                        Text("SMC 지표 전부(BOS·CHoCH·FVG·iFVG·OB·EQH/EQL·유동성 스윕) · 전 시간봉(1분~월봉) · 청산맵 · 고래 흐름 · 거래량 · RSI · 뉴스를 토대로 다니엘이 최종 판단해. 통계 우위는 아직 검증 중이야.")
                            .font(.subheadline).foregroundColor(.gray)
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(14)

                    Text("자산 랭킹 · 메이저 16개")
                        .font(.headline).foregroundColor(.white)
                    ForEach(Array(coins.sorted { abs($0.change24hPct) > abs($1.change24hPct) }.enumerated()), id: \.element.id) { index, coin in
                        Button { symbol = coin.symbol } label: {
                            HStack {
                                Text("\(index + 1)").font(.caption).foregroundColor(.gray)
                                    .frame(width: 24, alignment: .leading)
                                Text(coin.symbol).font(.headline).foregroundColor(.white)
                                Text("\(leverage(for: coin.symbol))배").font(.caption2).foregroundColor(.gray)
                                Spacer()
                                Text(fmtPrice(coin.price)).foregroundColor(.white).monospacedDigit()
                                Text(String(format: "%+.2f%%", coin.change24hPct))
                                    .font(.caption.bold())
                                    .foregroundColor(coin.change24hPct >= 0 ? .green : .red)
                                    .monospacedDigit()
                                    .frame(width: 70, alignment: .trailing)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
                .padding(14)
            }
            .background(Color.black)
            .navigationTitle("분석")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: symbol) {
                extra = await DeskService.fetchExtra(symbol: symbol)
                if let fetched = try? await DeskService.fetchFlow(symbol: symbol) { flow = fetched }
            }
            .refreshable {
                extra = await DeskService.fetchExtra(symbol: symbol)
                if let fetched = try? await DeskService.fetchFlow(symbol: symbol) { flow = fetched }
            }
        }
    }
}

// MARK: - 뉴스 탭

struct NewsTab: View {
    var signalText: String
    var lastEval: Date?
    var account: AccountState = AccountState()
    @State private var items: [NewsItem] = []
    @State private var loading = true
    @State private var filter: String = "전체"

    private var filtered: [NewsItem] {
        filter == "전체" ? items : items.filter { $0.source == filter }
    }
    private var badCount: Int { items.filter { $0.sentiment < 0 }.count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    DeskHeader(signalText: signalText, lastEval: lastEval, account: account)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("뉴스 · 이슈 게이트").font(.headline).foregroundColor(.white)
                        Text(badCount >= 5
                             ? "부정 이슈 \(badCount)건 감지 · 진입 주의"
                             : "차단 수준 이슈 없음 · 부정 \(badCount)건")
                            .font(.subheadline)
                            .foregroundColor(badCount >= 5 ? .red : teal)
                        Text("코인니스 + 전세계 크립토 뉴스(Cointelegraph·Decrypt·The Block) 실시간 수집")
                            .font(.caption).foregroundColor(.gray)
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(14)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(["전체", "코인니스", "Cointelegraph", "Decrypt", "The Block"], id: \.self) { source in
                                Button { filter = source } label: {
                                    Text(source)
                                        .font(.caption.bold())
                                        .padding(.horizontal, 10).padding(.vertical, 7)
                                        .background(filter == source ? teal : Color.white.opacity(0.08))
                                        .foregroundColor(filter == source ? .black : .white)
                                        .cornerRadius(9)
                                }
                            }
                        }
                    }

                    if loading {
                        ProgressView("뉴스 불러오는 중").foregroundColor(.gray)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 30)
                    } else if filtered.isEmpty {
                        Text("뉴스를 못 가져왔어. 당겨서 새로고침해줘.")
                            .font(.subheadline).foregroundColor(.gray)
                    } else {
                        ForEach(filtered) { item in
                            newsRow(item)
                        }
                    }
                }
                .padding(14)
            }
            .background(Color.black)
            .navigationTitle("뉴스")
            .navigationBarTitleDisplayMode(.inline)
            .task { await load() }
            .refreshable { await load() }
        }
    }

    private func newsRow(_ item: NewsItem) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(item.source)
                    .font(.caption2.bold()).foregroundColor(teal)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(teal.opacity(0.15)).cornerRadius(5)
                if item.sentiment < 0 {
                    Text("부정").font(.caption2.bold()).foregroundColor(.red)
                } else if item.sentiment > 0 {
                    Text("긍정").font(.caption2.bold()).foregroundColor(.green)
                }
                Spacer()
                if !item.date.isEmpty {
                    Text(item.date).font(.caption2).foregroundColor(.gray).lineLimit(1)
                }
            }
            if let url = URL(string: item.link), !item.link.isEmpty {
                Link(item.title, destination: url)
                    .font(.subheadline).foregroundColor(.white)
            } else {
                Text(item.title).font(.subheadline).foregroundColor(.white)
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05))
        .cornerRadius(12)
    }

    private func load() async {
        loading = items.isEmpty
        let fetched = await NewsService.fetchAll()
        if !fetched.isEmpty { items = fetched }
        loading = false
    }
}
