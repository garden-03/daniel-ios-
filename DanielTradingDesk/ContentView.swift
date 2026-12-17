import SwiftUI
import UserNotifications
import AVFoundation
import UIKit
import WidgetKit

// MARK: - 움직이는 다니엘 아바타

struct AnimatedAvatar: View {
    var size: CGFloat = 40
    // 번들 조회는 한 번만 한다 (가격 틱마다 다시 찾지 않는다)
    private static let hasVideo = Bundle.main.url(forResource: "daniel", withExtension: "mp4") != nil

    var body: some View {
        Group {
            if Self.hasVideo {
                LoopingVideoView()
            } else {
                Image("Avatar").resizable().scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .background(Color.black)
        .clipShape(Circle())
    }
}

// 아바타 영상은 앱 전체에서 플레이어 1개만 공유한다.
// 화면 곳곳(헤더·코멘트·채팅 말풍선)에 아바타가 있어도 디코딩은 한 번만 일어나고,
// 각 뷰는 같은 플레이어를 가리키는 레이어만 얹는다.
@MainActor
private final class AvatarPlayerStore {
    static let shared = AvatarPlayerStore()
    let player: AVQueuePlayer?
    private let looper: AVPlayerLooper?

    private init() {
        guard let url = Bundle.main.url(forResource: "daniel", withExtension: "mp4") else {
            player = nil
            looper = nil
            return
        }
        let item = AVPlayerItem(url: url)
        let queuePlayer = AVQueuePlayer(playerItem: item)
        queuePlayer.isMuted = true
        queuePlayer.volume = 0
        queuePlayer.actionAtItemEnd = .none
        looper = AVPlayerLooper(player: queuePlayer, templateItem: item)
        player = queuePlayer
        queuePlayer.play()
    }

    func ensurePlaying() {
        if let player, player.timeControlStatus != .playing {
            player.play()
        }
    }
}

private struct LoopingVideoView: UIViewRepresentable {
    final class Coordinator {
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
        guard let player = AvatarPlayerStore.shared.player else { return view }
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = UIColor.black.cgColor
        view.playerLayer = layer
        view.layer.addSublayer(layer)
        context.coordinator.layer = layer
        AvatarPlayerStore.shared.ensurePlaying()
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        // 공유 플레이어는 건드리지 않는다. 레이어 크기만 맞춘다.
        if context.coordinator.layer?.frame != uiView.bounds {
            context.coordinator.layer?.frame = uiView.bounds
        }
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        // 공유 플레이어는 계속 재생한다. 이 뷰의 레이어만 떼어낸다.
        coordinator.layer?.removeFromSuperlayer()
        coordinator.layer = nil
    }
}

// MARK: - 모델

struct Candle: Identifiable {
    let id: Int
    let ts: Double
    let open: Double
    var high: Double
    var low: Double
    var close: Double
    let volume: Double
}

struct WhaleBubble: Identifiable {
    let id = UUID()
    let price: Double
    let amount: Double
    let buy: Bool
}

struct TradeFlow {
    var bubbles: [WhaleBubble] = []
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
    var category: String = "글로벌"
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
    static func safeSymbol(_ symbol: String) -> String {
        MarketService.majors.contains(symbol) ? symbol : "BTC"
    }
    private static var ctValCache: [String: Double] = [:]
    // OKX 계약승수(ctVal): 체결 sz는 계약 수량이라 금액 = 가격 × sz × ctVal
    static func ctVal(symbol: String) async -> Double {
        let sym = safeSymbol(symbol)
        if let cached = ctValCache[sym] { return cached }
        guard let url = URL(string: "https://www.okx.com/api/v5/public/instruments?instType=SWAP&instId=\(sym)-USDT-SWAP"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = obj["data"] as? [[String: Any]], let first = rows.first,
              let v = Double(first["ctVal"] as? String ?? ""), v > 0 else { return 1 }
        ctValCache[sym] = v
        return v
    }
    static func fetchCandles(symbol: String, bar: String) async throws -> [Candle] {
        let symbol = safeSymbol(symbol)
        guard let url = URL(string: "https://www.okx.com/api/v5/market/candles?instId=\(symbol)-USDT-SWAP&bar=\(bar)&limit=300") else { return [] }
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
        let symbol = safeSymbol(symbol)
        let ct = await ctVal(symbol: symbol)
        guard let url = URL(string: "https://www.okx.com/api/v5/market/trades?instId=\(symbol)-USDT-SWAP&limit=500") else { return TradeFlow() }
        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(OKXTradeResponse.self, from: data)
        var flow = TradeFlow()
        var whalePV = 0.0, whaleV = 0.0, allPV = 0.0, allV = 0.0, retailPV = 0.0, retailV = 0.0
        for trade in response.data {
            guard let price = Double(trade.px), let size = Double(trade.sz) else { continue }
            let amount = price * size * ct
            if trade.side == "buy" { flow.buyAmount += amount } else { flow.sellAmount += amount }
            allPV += amount; allV += size * ct
            if amount >= 5000 {
                flow.largeCount += 1
                flow.bubbles.append(WhaleBubble(price: price, amount: amount, buy: trade.side == "buy"))
                whalePV += amount; whaleV += size * ct
                if trade.side == "buy" { flow.largeBuy += amount } else { flow.largeSell += amount }
            } else {
                retailPV += amount; retailV += size * ct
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

    // 1h/6h 테이커 매수·매도 거래대금 (OKX rubik 5분 버킷 합산)
    static func fetchTakerVolumes(symbol: String) async -> (buy1h: Double, sell1h: Double, buy6h: Double, sell6h: Double)? {
        guard let url = URL(string: "https://www.okx.com/api/v5/rubik/stat/taker-volume?ccy=\(symbol)&instType=CONTRACTS&period=5m"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let r = try? JSONDecoder().decode(OKXRatioResponse.self, from: data), !r.data.isEmpty else { return nil }
        var buy1h = 0.0, sell1h = 0.0, buy6h = 0.0, sell6h = 0.0
        for (i, row) in r.data.enumerated() where row.count >= 3 {
            let sell = Double(row[1]) ?? 0
            let buy = Double(row[2]) ?? 0
            if i < 12 { buy1h += buy; sell1h += sell }
            if i < 72 { buy6h += buy; sell6h += sell }
        }
        return (buy1h, sell1h, buy6h, sell6h)
    }

    // 실제 청산 금액 (최근 체결된 청산 주문 합산)
    static func fetchLiquidations(symbol: String) async -> (longLiq: Double, shortLiq: Double)? {
        let symbol = safeSymbol(symbol)
        let ct = await ctVal(symbol: symbol)
        guard let url = URL(string: "https://www.okx.com/api/v5/public/liquidation-orders?instType=SWAP&instId=\(symbol)-USDT-SWAP&state=filled&limit=100"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = obj["data"] as? [[String: Any]] else { return nil }
        var longLiq = 0.0, shortLiq = 0.0
        for row in rows {
            let details = row["details"] as? [[String: Any]] ?? [row]
            for d in details {
                let sz = Double(d["sz"] as? String ?? "") ?? 0
                let px = Double(d["bkPx"] as? String ?? "") ?? Double(d["px"] as? String ?? "") ?? 0
                let side = (d["side"] as? String ?? "").lowercased()
                let posSide = (d["posSide"] as? String ?? "").lowercased()
                if posSide == "long" || side == "sell" { longLiq += sz * px * ct } else { shortLiq += sz * px * ct }
            }
        }
        return (longLiq, shortLiq)
    }

    // 대장 4개 24h 거래대금 (USDT)
    static func fetchVolumes24h() async -> [String: Double] {
        guard let url = URL(string: "https://www.okx.com/api/v5/market/tickers?instType=SWAP"),
              let (data, _) = try? await URLSession.shared.data(from: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = obj["data"] as? [[String: Any]] else { return [:] }
        var out: [String: Double] = [:]
        for row in rows {
            guard let instId = row["instId"] as? String else { continue }
            let parts = instId.split(separator: "-")
            guard parts.count == 3, parts[1] == "USDT", parts[2] == "SWAP" else { continue }
            let sym = String(parts[0])
            guard MarketService.majors.contains(sym) else { continue }
            out[sym] = Double(row["volUsd24h"] as? String ?? "") ?? ((Double(row["volCcy24h"] as? String ?? "") ?? 0) * (Double(row["last"] as? String ?? "") ?? 0))
        }
        return out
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
            ("점수 11점 이상", max(result.scoreLong, result.scoreShort) >= 11),
            ("구조 추세 있음 (상위 방향은 웹 엔진 판단)", trend != 0),
            ("EMA50 방향", (last.close > emaLast) == (trend > 0)),
            ("거래량 확인", last.volume > avgVol),
            ("RSI 과열 아님", rsiLast > 25 && rsiLast < 75),
            ("SMC 구간 근처", !nearZones.isEmpty),
            ("뉴스는 차단 아님 (웹 엔진 판단 반영)", true)
        ]
        return result
    }
}

// MARK: - 뉴스

final class RSSParser: NSObject, XMLParserDelegate {
    var items: [NewsItem] = []
    private var source: String
    private var category: String
    private var currentTitle = ""
    private var currentLink = ""
    private var currentDate = ""
    private var element = ""
    private var inItem = false
    init(source: String, category: String = "글로벌") { self.source = source; self.category = category }
    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        element = elementName
        if elementName == "item" || elementName == "entry" { inItem = true; currentTitle = ""; currentLink = ""; currentDate = "" }
        if inItem && elementName == "link", let href = attributeDict["href"], currentLink.isEmpty { currentLink = href }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inItem else { return }
        if element == "title" { currentTitle += string }
        if element == "link" { currentLink += string }
        if element == "pubDate" || element == "updated" || element == "published" { currentDate += string }
    }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let string = String(data: CDATABlock, encoding: .utf8) { self.parser(parser, foundCharacters: string) }
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "item" || elementName == "entry" {
            inItem = false
            let title = currentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                items.append(NewsItem(title: title, source: source, category: category,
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
        let feeds: [(String, String, String)] = [
            ("코인니스", "https://coinness.com/rss", "코인니스"),
            ("Cointelegraph", "https://cointelegraph.com/rss", "글로벌"),
            ("Decrypt", "https://decrypt.co/feed", "글로벌"),
            ("The Block", "https://www.theblock.co/rss.xml", "글로벌"),
            ("CNBC", "https://www.cnbc.com/id/100003114/device/rss/rss.html", "매크로"),
            ("Bloomberg", "https://feeds.bloomberg.com/markets/news.rss", "매크로"),
            ("Federal Reserve", "https://www.federalreserve.gov/feeds/press_all.xml", "매크로")
        ]
        await withTaskGroup(of: [NewsItem].self) { group in
            for (source, urlString, category) in feeds {
                group.addTask {
                    guard let url = URL(string: urlString) else { return [] }
                    var req = URLRequest(url: url)
                    req.timeoutInterval = 10
                    req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
                    guard let (data, _) = try? await URLSession.shared.data(for: req) else { return [] }
                    let delegate = RSSParser(source: source, category: category)
                    let parser = XMLParser(data: data)
                    parser.delegate = delegate
                    if parser.parse() && !delegate.items.isEmpty {
                        return Array(delegate.items.prefix(20))
                    } else if source == "코인니스" {
                        return parseCoinnessHTML(data)
                    }
                    return []
                }
            }
            for await items in group { all.append(contentsOf: items) }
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
                        items.append(NewsItem(title: title, source: "코인니스", category: "코인니스", link: "https://coinness.com", date: "", sentiment: sentiment(title)))
                    }
                }
            }
        }
        if items.isEmpty {
            items.append(NewsItem(title: "코인니스 실시간 속보 보기", source: "코인니스", category: "코인니스", link: "https://coinness.com", date: "", sentiment: 0))
        }
        return items
    }
}

// MARK: - 알림

enum NotifyService {
    static func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }
    static func send(title: String, body: String, id: String, categoryKey: String? = nil) {
        if UserDefaults.standard.object(forKey: "alertsEnabled") != nil,
           !UserDefaults.standard.bool(forKey: "alertsEnabled") { return }
        if let categoryKey, UserDefaults.standard.object(forKey: categoryKey) != nil,
           !UserDefaults.standard.bool(forKey: categoryKey) { return }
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

func fmtMoneyFull(_ value: Double) -> String {
    let f = NumberFormatter()
    f.numberStyle = .decimal
    f.minimumFractionDigits = 2
    f.maximumFractionDigits = 2
    return "$" + (f.string(from: NSNumber(value: value)) ?? String(format: "%.2f", value))
}

func fmtSignedMoney(_ value: Double) -> String {
    if abs(value) >= 1000 { return (value >= 0 ? "+" : "") + fmtMoney(value) }
    return String(format: "%+.2f$", value)
}

// MARK: - 시드 · 레버리지 설정 (앱 로컬 저장)
//
// 설정 탭에서 바꾼 값은 UserDefaults(@AppStorage)에 저장되고,
// 레버리지 라벨·명목금액·초기 시드/누적수익률 계산이 이 값을 읽는다.
// 서버 엔진 반영은 웹 쪽에서 별도로 처리한다.
enum TradingSettings {
    static let seedKey = "seedAmountUSD"
    static let defaultSeed: Double = 1_400_000

    static func leverageKey(for symbol: String) -> String { "leverage\(symbol)" }

    static func defaultLeverage(for symbol: String) -> Int {
        if symbol == "BTC" || symbol == "ETH" { return 25 }
        if symbol == "SOL" || symbol == "XRP" { return 20 }
        return 15
    }

    // 바이비트 최대 레버리지 구간 (BTC·ETH 150배, SOL·XRP 100배)
    static func maxLeverage(for symbol: String) -> Int {
        if symbol == "BTC" || symbol == "ETH" { return 150 }
        if symbol == "SOL" || symbol == "XRP" { return 100 }
        return 75
    }

    // 사용자가 설정에서 직접 저장한 시드가 있는지
    static var hasStoredSeed: Bool {
        UserDefaults.standard.object(forKey: seedKey) != nil
    }

    static var seed: Double {
        let stored = UserDefaults.standard.double(forKey: seedKey)
        return stored > 0 ? stored : defaultSeed
    }

    static func leverage(for symbol: String) -> Int {
        let stored = UserDefaults.standard.integer(forKey: leverageKey(for: symbol))
        guard stored > 0 else { return defaultLeverage(for: symbol) }
        return min(max(stored, 1), maxLeverage(for: symbol))
    }

}

func leverage(for symbol: String) -> Int {
    TradingSettings.leverage(for: symbol)
}

let teal = Color(red: 0.1, green: 0.85, blue: 0.75)


// MARK: - 계좌 연동 (ntfy 실시간 + state.json 폴백)

struct FillRow: Identifiable {
    let id = UUID()
    var time: String = ""
    var dateKey: String = ""
    var ts: Double = 0
    var symbol: String = ""
    var side: String = ""
    var kind: String = ""
    var positionId: Int = 0
    var leverage: Int = 0
    var price: String = "-"
    var priceValue: Double = 0
    var qty: String = "-"
    var qtyValue: Double = 0
    var fee: String = "-"
    var feeValue: Double = 0
    var pnl: String = "-"
    var pnlValue: Double = 0
    var hasPnl: Bool = false
    var reason: String = ""
    var kindLabel: String { kind == "exit" ? "청산" : "진입" }
}

struct AccountState {
    var equity: Double = TradingSettings.seed
    var available: Double = TradingSettings.seed
    var usedMargin: Double = 0
    var unrealizedPnl: Double = 0
    var realizedPnl: Double = 0
    var fees: Double = 0
    var positionText: String = "포지션 없음"
    var positionSymbol: String? = nil
    var positionRows: [(String, String)] = []
    var fills: [String] = []
    var fillRows: [FillRow] = []
    var pendingText: String = ""
    var comments: [String] = []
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
    var initialEquity: Double = TradingSettings.seed
    var peakEquity: Double = TradingSettings.seed
    var cumulativeReturnPct: Double = 0
    var dailyPnlValue: Double = 0
    var closedCount: Int = 0
    var winRatePct: Double? = nil
    var currentDrawdownPct: Double = 0
    var maxDrawdownPct: Double = 0
    var fundingPnl: Double = 0
    var nextEntryMargin: Double = TradingSettings.seed
    var serverNow: Double = 0
    var cashBalance: Double = 0
    var reservedMargin: Double = 0
    var livePrice: Double = 0
    var posBreakeven: Double = 0
    var posActivation: Double = 0
    var posHoldingSeconds: Double = 0
    var posNetRoe: Double = 0
    var posLiqDistancePct: Double = 0
    var hasPosition: Bool { positionSymbol != nil }
    var syncAgeSeconds: Double { serverNow > 0 ? max(0, Date().timeIntervalSince1970 - serverNow) : 0 }
    var isStale: Bool { synced && serverNow > 0 && syncAgeSeconds > 180 }

    // OKX 실시간 가격으로 미실현 PnL·자산·ROE를 앱에서 즉시 다시 계산한다.
    // 서버 숫자는 체결/자산 기준점, 가격 변동분(delta)만 실시간으로 얹는다.
    func applyingLivePrice(_ price: Double?) -> AccountState {
        guard hasPosition, posQty > 0, posAvg > 0, let price, price > 0 else { return self }
        var st = self
        let gross = posDirection == "롱" ? posQty * (price - posAvg) : posQty * (posAvg - price)
        let delta = gross - unrealizedPnl
        st.livePrice = price
        st.posMark = price
        st.unrealizedPnl = gross
        st.equity = equity + delta
        st.dailyPnlValue = dailyPnlValue + delta
        st.available = max(0, st.equity - usedMargin - reservedMargin)
        st.nextEntryMargin = st.equity
        st.posNotional = posQty * price
        if posMargin > 0 {
            st.posRoe = gross / posMargin * 100
            st.posNetRoe = posNetRoe + delta / posMargin * 100
        }
        if initialEquity > 0 { st.cumulativeReturnPct = (st.equity / initialEquity - 1) * 100 }
        st.peakEquity = max(peakEquity, st.equity)
        if st.peakEquity > 0 { st.currentDrawdownPct = max(0, (1 - st.equity / st.peakEquity) * 100) }
        if posLiq > 0 { st.posLiqDistancePct = abs(price - posLiq) / price * 100 }
        if st.positionRows.count > 8 {
            st.positionRows[4] = ("현재가", AccountService.fmtNum(price))
            st.positionRows[8] = ("미실현 PnL", fmtSignedMoney(gross))
        }
        return st
    }
}

enum AccountService {
    // 승인 없이 엔진이 매분 덮어쓰는 상태 저장소 (1차/2차 이중화) + 옛 경로 폴백.
    // 전부 읽어서 serverNow가 가장 최신인 것을 쓴다. 캐시로 옛 숫자를 붙잡지 않는다.
    static let stateURLs: [String] = [
        "https://jsonblob.com/api/jsonBlob/JSONBLOB_ID_PLACEHOLDER",
        "https://superjsonblob.com/api/jsonBlob/3dacdec1-4e8f-43d5-8707-9fb61d9636e3",
        "https://raw.githubusercontent.com/garden-03/daniel-ios-/main/state.json",
    ]

    static func fetch() async -> AccountState? {
        var candidates: [AccountState] = []
        if let live = await fetchNtfy() { candidates.append(live) }
        for urlString in stateURLs where !urlString.contains("PLACEHOLDER") {
            guard let url = URL(string: urlString) else { continue }
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            req.timeoutInterval = 8
            req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            guard let (data, response) = try? await URLSession.shared.data(for: req),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let obj = try? JSONSerialization.jsonObject(with: data),
                  let st = parse(obj) else { continue }
            candidates.append(st)
        }
        return candidates.max(by: { $0.serverNow < $1.serverNow })
    }

    // 체결 즉시 반영용: 엔진이 체결 직후 덮어쓰는 blob만 1초 간격으로 읽는다.
    static func fetchFast() async -> AccountState? {
        guard let url = URL(string: "https://superjsonblob.com/api/jsonBlob/3dacdec1-4e8f-43d5-8707-9fb61d9636e3") else { return nil }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.timeoutInterval = 4
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return parse(obj)
    }

    static func fetchNtfy() async -> AccountState? {
        guard let url = URL(string: "https://ntfy.sh/daniel-desk-7f3k9x2m/json?poll=1&since=10m") else { return nil }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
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
        st.equity = num(root, ["equity", "totalEquity", "balance", "cashBalance"]) ?? TradingSettings.seed
        st.available = num(root, ["availableBalance", "available", "freeBalance", "cashBalance"]) ?? st.equity
        st.usedMargin = num(root, ["usedMargin", "marginUsed", "reservedMargin"]) ?? 0
        st.unrealizedPnl = num(root, ["unrealizedPnl", "unrealisedPnl", "upnl"]) ?? 0
        st.realizedPnl = num(root, ["realizedPnl", "realisedPnl", "pnl"]) ?? 0
        st.fees = num(root, ["feesPaid", "fees", "totalFees", "fee"]) ?? 0
        // 설정에서 시드를 직접 저장했으면 초기 시드·누적수익률은 그 값 기준으로 다시 계산한다.
        // 저장한 적 없으면 서버가 보낸 초기 자산을 그대로 쓴다.
        if TradingSettings.hasStoredSeed {
            st.initialEquity = TradingSettings.seed
            st.cumulativeReturnPct = st.initialEquity > 0 ? (st.equity / st.initialEquity - 1) * 100 : 0
        } else {
            st.initialEquity = num(root, ["initialEquity"]) ?? TradingSettings.seed
            st.cumulativeReturnPct = num(root, ["cumulativeReturnPct"]) ?? (st.initialEquity > 0 ? (st.equity / st.initialEquity - 1) * 100 : 0)
        }
        st.peakEquity = num(root, ["peakEquity"]) ?? max(st.equity, st.initialEquity)
        if let d = root["dailyPnl"] as? NSNumber { st.dailyPnlValue = d.doubleValue }
        st.closedCount = Int(num(root, ["closedCount"]) ?? 0)
        st.winRatePct = num(root, ["winRatePct"])
        st.currentDrawdownPct = num(root, ["currentDrawdownPct"]) ?? (st.peakEquity > 0 ? max(0, (1 - st.equity / st.peakEquity) * 100) : 0)
        st.maxDrawdownPct = num(root, ["maxDrawdownPct"]) ?? st.currentDrawdownPct
        st.fundingPnl = num(root, ["fundingPnl"]) ?? 0
        st.nextEntryMargin = num(root, ["nextEntryMarginUsd"]) ?? st.equity
        st.serverNow = num(root, ["serverNow"]) ?? 0
        st.cashBalance = num(root, ["cashBalance"]) ?? 0
        st.reservedMargin = num(root, ["reservedMargin"]) ?? 0
        let pos = firstDict(root, ["position", "openPosition", "currentPosition"])
            ?? (array(root, ["positions", "openPositions"]).first.map(dict))
        if let pos {
            // 서버 symbol은 "AVAXUSDT" 형태라 코인명만 남긴다 (실시간 가격 조회 키)
            var sym = str(pos, ["asset", "coin", "symbol", "instId"]) ?? ""
            sym = sym.replacingOccurrences(of: "-USDT-SWAP", with: "")
                     .replacingOccurrences(of: "USDT", with: "")
                     .uppercased()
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
                if st.posOpenedAt.isEmpty, let opened = num(pos, ["openedAt", "entryTs", "createdAt"]) {
                    let df = DateFormatter(); df.dateFormat = "HH:mm:ss"; df.timeZone = TimeZone(identifier: "Asia/Seoul")
                    st.posOpenedAt = df.string(from: Date(timeIntervalSince1970: opened > 1e12 ? opened / 1000 : opened))
                }
                st.posBreakeven = num(pos, ["breakevenPrice"]) ?? 0
                st.posHoldingSeconds = num(pos, ["holdingSeconds"]) ?? 0
                st.posNetRoe = num(pos, ["netRoePct", "roePct"]) ?? st.posRoe
                st.posLiqDistancePct = num(pos, ["liquidationDistanceFromMarkPct", "liquidationBufferPct"]) ?? 0
                if let plan = pos["exitPlan"] as? [[String: Any]] {
                    for item in plan where (item["key"] as? String) == "activation" {
                        st.posActivation = num(item, ["price"]) ?? 0
                    }
                }
            }
        }
        let fillRows = array(root, ["fills", "fillHistory", "trades", "history"])
            .filter { (dict($0)["voided"] as? Bool) != true }
        // 진입 사유는 판단 기록의 상세 이유를 포지션 번호로 이어 붙인다 (매매 일지용)
        var reasonByPosition: [Int: String] = [:]
        var leverageByPosition: [Int: Int] = [:]
        var decisionRows = array(root, ["decisions", "danielDecisions", "decisionHistory"])
        if let dd = firstDict(root, ["danielDecision"]) {
            decisionRows += array(dd, ["recent"])
        }
        for item in decisionRows {
            let d = dict(item)
            guard let pid = num(d, ["positionId"]).map(Int.init), pid > 0 else { continue }
            if let r = str(d, ["decisionReason", "reason"]), reasonByPosition[pid] == nil {
                reasonByPosition[pid] = r
            }
            if let lev = num(d, ["leverage"]).map(Int.init), lev > 0 {
                leverageByPosition[pid] = lev
            }
        }
        st.fills = fillRows.prefix(20).map { line(dict($0)) }
        st.fillRows = fillRows.prefix(100).map { item in
            let d = dict(item)
            var row = FillRow()
            row.ts = num(d, ["ts", "timestamp", "time", "createdAt", "filledAt"]) ?? 0
            if row.ts > 1e12 { row.ts /= 1000 }
            if row.ts > 0 {
                row.time = fmtTs(row.ts)
                row.dateKey = String(row.time.prefix(10))
            } else {
                row.time = str(d, ["time", "createdAt", "filledAt", "date", "timestamp"]) ?? ""
                row.dateKey = dayKey(fromString: row.time) ?? ""
            }
            var sym = str(d, ["symbol", "asset", "coin"]) ?? ""
            sym = sym.replacingOccurrences(of: "-USDT-SWAP", with: "")
                     .replacingOccurrences(of: "USDT", with: "")
                     .uppercased()
            row.symbol = sym
            let dirRaw = (str(d, ["direction", "side", "action"]) ?? "").lowercased()
            row.side = dirRaw.contains("short") || dirRaw.contains("sell") || dirRaw.contains("숏") ? "숏" : "롱"
            row.kind = (str(d, ["kind", "type"]) ?? "").lowercased()
            row.positionId = num(d, ["positionId"]).map(Int.init) ?? 0
            row.leverage = leverageByPosition[row.positionId] ?? 0
            row.priceValue = num(d, ["price", "entryPrice", "exitPrice", "fillPrice"]) ?? 0
            row.price = fmtNum(row.priceValue > 0 ? row.priceValue : nil)
            row.qtyValue = num(d, ["quantity", "qty", "size", "amount"]) ?? 0
            row.qty = fmtNum(row.qtyValue > 0 ? row.qtyValue : nil)
            row.feeValue = num(d, ["fee", "fees"]) ?? 0
            row.fee = fmtMoneyFull(row.feeValue)
            if let pnl = num(d, ["realizedPnl", "pnl"]) {
                row.hasPnl = true
                row.pnlValue = pnl
                row.pnl = (pnl >= 0 ? "+" : "-") + fmtMoneyFull(abs(pnl))
            }
            let rawReason = str(d, ["reason", "note"]) ?? ""
            if row.kind == "exit" {
                row.reason = reasonLabel(rawReason)
            } else if let detailed = reasonByPosition[row.positionId], !detailed.isEmpty {
                row.reason = detailed
            } else {
                row.reason = reasonLabel(rawReason)
            }
            return row
        }
        if let pending = firstDict(root, ["pending", "pendingDecision", "candidate"]) {
            st.pendingText = line(pending)
        } else {
            st.pendingText = str(root, ["pendingText", "pending"]) ?? ""
        }
        st.comments = array(root, ["comments", "commentary", "feed"]).prefix(10).map {
            str(dict($0), ["text", "comment", "message"]) ?? line(dict($0))
        }.filter { !$0.isEmpty }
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

    static func fmtTs(_ ts: Double) -> String {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm:ss"
        df.timeZone = TimeZone(identifier: "Asia/Seoul")
        df.locale = Locale(identifier: "en_US_POSIX")
        return df.string(from: Date(timeIntervalSince1970: ts))
    }
    static func reasonLabel(_ raw: String) -> String {
        switch raw.lowercased() {
        case "sl", "stop", "stop_loss", "stoploss": return "손절 (포지션 ROE -5%)"
        case "trailing", "trailing_stop", "ts": return "추적 손절 청산"
        case "tp", "take_profit": return "익절 청산"
        case "signal", "signal_test", "auto", "signal_auto": return "신호 자동 진입"
        case "switch": return "갈아타기 청산"
        case "liquidation": return "청산"
        case "manual": return "수동 청산"
        case "": return ""
        default: return raw
        }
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
            if (d["voided"] as? Bool) == true { continue }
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
        var sym = str(d, ["symbol", "asset", "coin"]) ?? ""
        sym = sym.replacingOccurrences(of: "USDT", with: "").uppercased()
        let dirRaw = (str(d, ["direction", "side", "action"]) ?? "").lowercased()
        let side = dirRaw.isEmpty ? "" : (dirRaw.contains("short") || dirRaw.contains("sell") ? "숏" : "롱")
        let kindRaw = (str(d, ["kind", "type", "status"]) ?? "").lowercased()
        let kind = kindRaw == "exit" ? "청산" : (kindRaw == "entry" ? "진입" : "")
        let price = num(d, ["price", "entryPrice", "exitPrice", "executedEntryPrice"]).map { fmtNum($0) } ?? ""
        let score = num(d, ["score"]).map { "\(Int($0))점" } ?? ""
        let pnl = num(d, ["realizedPnl", "pnl"]).map { ($0 >= 0 ? "+" : "-") + fmtMoneyFull(abs($0)) } ?? ""
        let reason = str(d, ["decisionReason", "reason", "note"]) ?? ""
        return [sym, side, kind, score, price, pnl, reason].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

func stableHash(_ text: String) -> String {
    var h: UInt64 = 5381
    for b in text.utf8 { h = h &* 33 &+ UInt64(b) }
    return String(h, radix: 16)
}


// MARK: - OKX 실시간 가격 (웹소켓)
//
// 대장 4개 tickers 채널을 구독해 가격을 실시간으로 받는다.
// 화면 갱신 과부하를 막기 위해 0.25초 단위로 모아 반영한다.
@MainActor
final class LiveTickerService: ObservableObject {
    @Published var prices: [String: CoinPrice] = [:]
    @Published var connected: Bool = false
    private var task: URLSessionWebSocketTask?
    private var started = false
    private var pending: [String: CoinPrice] = [:]
    private var lastMessageAt: Date = .distantPast
    // 웹소켓이 끊기면 이 코인들(보유+선택)만 REST로 1초 폴링한다
    var focusSymbols: Set<String> = ["BTC"]

    func start() {
        guard !started else { return }
        started = true
        Task { await flushLoop() }
        Task { await connectLoop() }
        Task { await restFallbackLoop() }
    }

    private func flushLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !pending.isEmpty else { continue }
            // 실제로 바뀐 가격만 골라 딕셔너리를 한 번에 교체한다.
            // 키마다 대입하면 @Published가 그만큼 화면 갱신을 쏜다.
            var next = prices
            var changed = false
            for (k, v) in pending {
                if let old = next[k], old.price == v.price, old.change24hPct == v.change24hPct { continue }
                next[k] = v
                changed = true
            }
            pending.removeAll()
            if changed { prices = next }
        }
    }

    private func connectLoop() async {
        var backoff: UInt64 = 1
        while !Task.isCancelled {
            guard let url = URL(string: "wss://ws.okx.com:8443/ws/v5/public") else { return }
            let ws = URLSession.shared.webSocketTask(with: url)
            task = ws
            ws.resume()
            let args = MarketService.majors.map { "{\"channel\":\"tickers\",\"instId\":\"\($0)-USDT-SWAP\"}" }.joined(separator: ",")
            try? await ws.send(.string("{\"op\":\"subscribe\",\"args\":[\(args)]}"))
            let pingTask = Task {
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 20_000_000_000)
                    try? await ws.send(.string("ping"))
                }
            }
            do {
                while !Task.isCancelled {
                    let message = try await ws.receive()
                    // @Published는 같은 값을 넣어도 화면 갱신을 쏜다.
                    // 메시지마다 connected를 넣으면 초당 수십 번 전체가 다시 그려진다.
                    if !connected { connected = true }
                    lastMessageAt = Date()
                    backoff = 1
                    switch message {
                    case .string(let text): handle(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) { handle(text) }
                    @unknown default: break
                    }
                }
            } catch {
                if connected { connected = false }
            }
            pingTask.cancel()
            ws.cancel(with: .goingAway, reason: nil)
            try? await Task.sleep(nanoseconds: backoff * 1_000_000_000)
            backoff = min(backoff * 2, 10)
        }
    }

    private func restFallbackLoop() async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard Date().timeIntervalSince(lastMessageAt) > 3 else { continue }
            for sym in focusSymbols where MarketService.majors.contains(sym) {
                guard let url = URL(string: "https://www.okx.com/api/v5/market/ticker?instId=\(sym)-USDT-SWAP") else { continue }
                var req = URLRequest(url: url)
                req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
                req.timeoutInterval = 4
                guard let (data, _) = try? await URLSession.shared.data(for: req),
                      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let row = (obj["data"] as? [[String: Any]])?.first,
                      let last = Double(row["last"] as? String ?? ""), last > 0 else { continue }
                let open = Double(row["open24h"] as? String ?? "") ?? 0
                let change = open > 0 ? (last - open) / open * 100 : (prices[sym]?.change24hPct ?? 0)
                pending[sym] = CoinPrice(symbol: sym, price: last, change24hPct: change)
            }
        }
    }

    private func handle(_ text: String) {
        guard text != "pong",
              let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = obj["data"] as? [[String: Any]] else { return }
        for row in rows {
            guard let instId = row["instId"] as? String,
                  let last = Double(row["last"] as? String ?? ""), last > 0 else { continue }
            let parts = instId.split(separator: "-")
            guard parts.count == 3 else { continue }
            let sym = String(parts[0])
            guard MarketService.majors.contains(sym) else { continue }
            let open = Double(row["open24h"] as? String ?? "") ?? 0
            let change = open > 0 ? (last - open) / open * 100 : (prices[sym]?.change24hPct ?? 0)
            pending[sym] = CoinPrice(symbol: sym, price: last, change24hPct: change)
        }
    }
}

// MARK: - 루트

struct ContentView: View {
    @State private var coins: [CoinPrice] = []
    @State private var symbol: String = "BTC"
    @State private var lastEval: Date? = nil
    @State private var signalText: String = "웹 엔진 자동매매 중 · 앱은 기록용"
    @State private var alertedKeys: Set<String> = []
    @State private var account = AccountState()
    @State private var tab: Int = 0
    @State private var userPickedSymbol: Bool = false
    @State private var autoSettingSymbol: Bool = false
    // 탭을 오가도 유지해야 하는 상태는 루트에 둔다 (선택된 탭만 그리기 때문)
    @State private var chartBar: String = "1m"
    @State private var chatMessages: [ChatMessage] = []
    @StateObject private var live = LiveTickerService()
    @AppStorage(TradingSettings.seedKey) private var seedAmountUSD: Double = TradingSettings.defaultSeed

    // 웹소켓 실시간 가격이 있으면 REST 가격 위에 덮어쓴다
    private var displayCoins: [CoinPrice] {
        if live.prices.isEmpty { return coins }
        var bySymbol: [String: CoinPrice] = [:]
        for c in coins { bySymbol[c.symbol] = c }
        for (k, v) in live.prices { bySymbol[k] = v }
        return MarketService.majors.compactMap { bySymbol[$0] }
    }
    // 포지션 코인의 실시간 가격으로 PnL·자산을 즉시 다시 계산한 계좌
    private var displayAccount: AccountState {
        var base = account
        // 서버 연동 전에는 설정 시드가 곧 자산이다. 시드를 바꾸면 바로 반영된다.
        if !base.synced {
            base.equity = seedAmountUSD
            base.available = seedAmountUSD
            base.initialEquity = seedAmountUSD
            base.peakEquity = max(base.peakEquity, seedAmountUSD)
            base.nextEntryMargin = seedAmountUSD
        }
        return base.applyingLivePrice(base.positionSymbol.flatMap { live.prices[$0]?.price })
    }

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
            // 선택된 탭 하나만 그린다. 예전에는 탭을 투명하게 겹쳐 둬서
            // 실시간 가격 갱신마다 안 보이는 탭까지 전부 다시 그려졌다.
            // 자동매매는 웹 엔진이 하고, 앱은 차트·금액·PnL·달력·매매 일지 기록용이다.
            Group {
                if tab == 1 {
                    PositionTab(signalText: signalText, lastEval: lastEval, account: displayAccount)
                } else if tab == 2 {
                    CalendarTab(signalText: signalText, lastEval: lastEval, account: displayAccount)
                } else if tab == 3 {
                    JournalTab(signalText: signalText, lastEval: lastEval, account: displayAccount)
                } else if tab == 4 {
                    NewsTab(signalText: signalText, lastEval: lastEval, account: displayAccount)
                } else if tab == 5 {
                    DanielChatTab(signalText: signalText, lastEval: lastEval, account: displayAccount, messages: $chatMessages)
                } else if tab == 6 {
                    SettingsTab(signalText: signalText, lastEval: lastEval, account: displayAccount)
                } else {
                    ChartTab(coins: displayCoins, symbol: $symbol, bar: $chartBar, signalText: signalText, lastEval: lastEval, account: displayAccount)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 0) {
                tabButton(0, "차트", "chart.line.uptrend.xyaxis")
                tabButton(1, "포지션", "list.bullet.rectangle")
                tabButton(2, "PnL 달력", "calendar")
                tabButton(3, "매매 일지", "book.closed")
                tabButton(4, "뉴스", "newspaper")
                tabButton(5, "다니엘", "bubble.left.and.bubble.right.fill")
                tabButton(6, "설정", "gearshape")
            }
            .padding(.top, 8)
            .background(Color(white: 0.08))
        }
        .tint(teal)
        .background(Color.black)
        .onAppear {
            NotifyService.requestPermission()
            live.start()
        }
        .task {
            // 계좌·포지션: 체결 즉시 발행되는 blob을 1초 간격으로 읽는다.
            // 15초마다/실패 시에만 옛 경로까지 확인한다.
            var tick = 0
            while !Task.isCancelled {
                let cycleStart = Date()
                tick += 1
                var fetchedAccount = await AccountService.fetchFast()
                if fetchedAccount == nil || tick % 15 == 0 {
                    if let fallback = await AccountService.fetch(),
                       fallback.serverNow > (fetchedAccount?.serverNow ?? 0) {
                        fetchedAccount = fallback
                    }
                }
                if let fetchedAccount, fetchedAccount.serverNow >= account.serverNow {
                    if let latest = fetchedAccount.decisions.first, latest != account.decisions.first, account.synced {
                        NotifyService.send(title: "자동 진입 기록", body: latest, id: "decision-\(stableHash(latest))", categoryKey: "signalAlerts")
                    }
                    // 서버 숫자가 그대로면 대입하지 않는다. 같은 값을 넣어도
                    // @State가 화면 전체를 다시 그리기 때문이다. (체결 시 serverNow가 바뀐다)
                    let changed = fetchedAccount.serverNow != account.serverNow || !account.synced
                    if changed {
                        account = fetchedAccount
                        WidgetCenter.shared.reloadAllTimelines()
                    }
                    if !userPickedSymbol, let posSym = fetchedAccount.positionSymbol, posSym != symbol {
                        autoSettingSymbol = true
                        symbol = posSym
                    }
                }
                let elapsed = Date().timeIntervalSince(cycleStart)
                let remain = max(0.2, 1.0 - elapsed)
                try? await Task.sleep(nanoseconds: UInt64(remain * 1_000_000_000))
            }
        }
        .task {
            // REST 시세는 웹소켓 끊김 대비 폴백 + 급변 알림용으로 30초 간격
            var prevPrices: [String: Double] = [:]
            while !Task.isCancelled {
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
                                    NotifyService.send(title: "Daniel 가격 급변", body: "\(coin.symbol) \(String(format: "%+.2f", move))% · \(fmtPrice(coin.price))", id: key, categoryKey: "priceAlerts")
                                }
                            }
                        }
                        prevPrices[coin.symbol] = coin.price
                    }
                    signalText = "웹 엔진 자동매매 중 · 앱은 기록용"
                }
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
        .onChange(of: symbol) { newSymbol in
            live.focusSymbols = Set([newSymbol, account.positionSymbol].compactMap { $0 })
            if autoSettingSymbol { autoSettingSymbol = false; return }
            userPickedSymbol = newSymbol != account.positionSymbol
        }
        .onChange(of: account.positionSymbol) { posSym in
            live.focusSymbols = Set([symbol, posSym].compactMap { $0 })
        }
    }
}

// MARK: - 공통 헤더 / 계좌 바

struct DeskHeader: View {
    var signalText: String = "웹 엔진 자동매매 중 · 앱은 기록용"
    var lastEval: Date? = nil
    var account: AccountState = AccountState()

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                AnimatedAvatar(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Daniel").font(.headline.bold()).foregroundColor(.white)
                        Text(account.isStale ? "연동 지연 · 마지막 숫자" : (account.hasPosition ? "포지션 보유 중 · 차트 보는 중" : signalText))
                            .font(.caption2).foregroundColor(account.isStale ? .orange : teal)
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background((account.isStale ? Color.orange : teal).opacity(0.15)).cornerRadius(6)
                            .lineLimit(1)
                    }
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        Text(account.isStale ? "● 연동 지연 · 마지막 숫자 표시 중\(lastEvalText)" : (account.synced ? "● 웹 엔진 실행 중 · \(account.hasPosition ? "보유 중" : "관망")\(lastEvalText)\(nextEvalText)" : "● 연동 대기 중"))
                            .font(.caption2).foregroundColor(.gray)
                    }
                }
                Spacer()
                Text("선물")
                    .font(.caption2).foregroundColor(.gray)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .overlay(Capsule().stroke(Color.gray.opacity(0.5)))
            }
            HStack(spacing: 0) {
                accountCell(title: "자산 (USDT)", value: fmtMoneyFull(account.equity),
                            sub: "오늘 \(fmtSignedMoney(account.dailyPnlValue))",
                            valueColor: .white, subColor: account.dailyPnlValue >= 0 ? .green : .red)
                Divider().frame(height: 52).background(Color.gray.opacity(0.4))
                accountCell(title: "가용 잔고", value: fmtMoneyFull(account.available),
                            sub: "사용 증거금 \(fmtMoneyFull(account.usedMargin))",
                            valueColor: .white, subColor: .gray)
                Divider().frame(height: 52).background(Color.gray.opacity(0.4))
                accountCell(title: account.hasPosition ? "미실현 PnL · \(account.positionText) \(Int(account.posLeverage))배" : "미실현 PnL",
                            value: fmtSignedMoney(account.unrealizedPnl),
                            sub: account.isStale ? "연동 지연 · 마지막 숫자" : (account.hasPosition ? String(format: "ROE %+.2f%% (수수료 포함)", account.posNetRoe) : (account.synced ? "웹 엔진 관망 중" : "연동 대기 중")),
                            valueColor: account.unrealizedPnl >= 0 ? teal : .red, subColor: .gray)
            }
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.05))
            .cornerRadius(12)
        }
    }

    private var lastEvalText: String {
        guard let lastEval else { return " · 최근 평가 데이터 없음" }
        return " · 최근 평가 \(lastEval.formatted(date: .omitted, time: .shortened))"
    }

    private var nextEvalText: String {
        guard let lastEval else { return "" }
        let remain = max(0, Int(lastEval.addingTimeInterval(60).timeIntervalSinceNow))
        return " · 다음 평가 \(remain)초"
    }

    private func accountCell(title: String, value: String, sub: String, valueColor: Color = .white, subColor: Color = .gray) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10)).foregroundColor(.gray).lineLimit(1).minimumScaleFactor(0.7)
            Text(value).font(.subheadline.bold()).foregroundColor(valueColor).monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
            Text(sub).font(.caption2).foregroundColor(subColor).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 7)
    }
}

// MARK: - 차트 탭

struct ChartTab: View {
    let coins: [CoinPrice]
    @Binding var symbol: String
    @Binding var bar: String
    var signalText: String
    var lastEval: Date?
    var account: AccountState = AccountState()
    @State private var candles: [Candle] = []
    @State private var flow = TradeFlow()
    @State private var extra = MarketExtra()
    @State private var smc = SMCResult()
    @State private var rsiValues: [Double] = []
    @State private var preset: Int = 1
    @State private var showSMC = true
    @State private var showEMA = true
    @State private var showWhale = true
    @State private var showRSI = true
    @State private var showBubbles = true
    @State private var showWhaleAvg = true
    @State private var showVWAP = true
    @State private var showLiqMap = true
    @State private var showBOS = true
    @State private var showVolume = true
    @State private var showIndicatorSheet = false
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
                        Button { showIndicatorSheet = true } label: {
                            Label("지표 설정", systemImage: "slider.horizontal.3")
                                .font(.caption.bold()).foregroundColor(teal)
                        }
                        Text("롱 \(smc.scoreLong)점 · 숏 \(smc.scoreShort)점")
                            .font(.caption.bold()).foregroundColor(.white)
                    }
                    .sheet(isPresented: $showIndicatorSheet) { indicatorSheet }
                    Text("고래 버블·고래 평단·전체/개미 VWAP·청산맵 밴드·SMC 구간·BOS/CHoCH·유동성 스윕·EQH/EQL·EMA50·거래량·RSI 패널")
                        .font(.caption2).foregroundColor(.gray)

                    // 실시간 가격 갱신(0.25초)이 이미 차트를 다시 그리므로
                    // 1초 TimelineView로 또 강제 갱신하지 않는다.
                    CandleChartView(candles: candles, smc: smc, flow: flow, extra: extra, account: account, symbol: symbol, barSeconds: barSeconds,
                                    showSMC: showSMC, showEMA: showEMA, showWhale: showWhale,
                                    showBubbles: showBubbles, showWhaleAvg: showWhaleAvg, showVWAP: showVWAP,
                                    showLiqMap: showLiqMap, showBOS: showBOS, showVolume: showVolume)
                        .frame(height: 340)
                        .background(Color.white.opacity(0.03))
                        .cornerRadius(12)

                    if showRSI {
                        RSIPanelView(values: rsiValues)
                            .frame(height: 90)
                            .background(Color.white.opacity(0.03))
                            .cornerRadius(12)
                    }

                    checklistView

                    commentFeed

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
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                }
            }
            .onChange(of: coins.first(where: { $0.symbol == symbol })?.price ?? 0) { price in
                guard price > 0, !candles.isEmpty else { return }
                candles[candles.count - 1].close = price
                candles[candles.count - 1].high = max(candles[candles.count - 1].high, price)
                candles[candles.count - 1].low = min(candles[candles.count - 1].low, price)
            }
            .refreshable { await load() }
        }
    }

    private var barLabel: String { bars.first(where: { $0.value == bar })?.label ?? bar }

    private var barSeconds: Double {
        switch bar {
        case "1m": return 60
        case "5m": return 300
        case "15m": return 900
        case "30m": return 1800
        case "1H": return 3600
        case "4H": return 14400
        case "1D": return 86400
        case "1W": return 604800
        default: return 2592000
        }
    }

    private var indicatorSheet: some View {
        NavigationStack {
            Form {
                Toggle("고래 버블", isOn: $showBubbles)
                Toggle("고래 평단선", isOn: $showWhaleAvg)
                Toggle("VWAP 선 (전체/개미)", isOn: $showVWAP)
                Toggle("청산맵 밴드", isOn: $showLiqMap)
                Toggle("SMC 구간 (FVG/OB)", isOn: $showSMC)
                Toggle("BOS · CHoCH · SWEEP · EQH/EQL 라벨", isOn: $showBOS)
                Toggle("EMA50", isOn: $showEMA)
                Toggle("RSI 패널", isOn: $showRSI)
                Toggle("거래량", isOn: $showVolume)
            }
            .navigationTitle("지표 설정")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("닫기") { showIndicatorSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var commentFeed: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("다니엘 코멘트").font(.subheadline.bold()).foregroundColor(.white)
            if !account.pendingText.isEmpty {
                Text("자동 진입 후보: \(account.pendingText)").font(.caption).foregroundColor(.yellow)
            }
            let lines = account.comments + account.decisions.prefix(3).map { "판단: \($0)" } + account.fills.prefix(2).map { "체결: \($0)" }
            if lines.isEmpty {
                Text("아직 코멘트 데이터 없음 · 신호가 통과하면 자동 진입 이유가 여기 뜹니다.")
                    .font(.caption).foregroundColor(.gray)
            } else {
                ForEach(Array(lines.prefix(6).enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .top, spacing: 8) {
                        AnimatedAvatar(size: 24)
                        Text(line).font(.caption).foregroundColor(.white)
                        Spacer()
                    }
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05))
        .cornerRadius(12)
    }

    private func applyPreset(_ p: Int) {
        preset = p
        showSMC = p != 3
        showBOS = p != 3
        showEMA = p == 1 || p == 2
        showWhale = p == 1 || p == 4
        showBubbles = p == 1 || p == 4
        showWhaleAvg = p == 1 || p == 4
        showVWAP = p != 2
        showLiqMap = p == 1 || p == 2
        showVolume = p != 3
        showRSI = p != 4
    }

    private var checklistView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("진입 체크리스트 · 웹 엔진 자동 진입 기준")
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
            // RSI는 캔들을 새로 받을 때(10초)만 계산한다. 가격 틱마다 다시 계산하지 않는다.
            rsiValues = DeskService.rsi(candles: fetched)
            let best = max(smc.scoreLong, smc.scoreShort)
            if best >= 11 {
                let dir = smc.scoreLong >= smc.scoreShort ? "롱" : "숏"
                let key = "signal-\(symbol)-\(dir)-\(best)"
                if alertedSignal != key {
                    alertedSignal = key
                    NotifyService.send(title: "Daniel 신호 \(best)점", body: "\(symbol) \(dir) · 웹 엔진 자동 진입 기준 확인 중", id: key, categoryKey: "signalAlerts")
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
    var account: AccountState = AccountState()
    var symbol: String = ""
    var barSeconds: Double = 60
    var showSMC: Bool = true
    var showEMA: Bool = true
    var showWhale: Bool = true
    var showBubbles: Bool = true
    var showWhaleAvg: Bool = true
    var showVWAP: Bool = true
    var showLiqMap: Bool = true
    var showBOS: Bool = true
    var showVolume: Bool = true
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
            if showLiqMap, let last = visible.last {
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
                if showVolume {
                    let volumeHeight = CGFloat(candle.volume / maxVolume) * (size.height - volumeTop)
                    let volumeRect = CGRect(x: cx - bodyWidth / 2, y: size.height - volumeHeight, width: bodyWidth, height: volumeHeight)
                    context.fill(Path(volumeRect), with: .color(color.opacity(0.45)))
                }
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
            if showBOS {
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
                var lines: [(Double, String, Color)] = []
                if showWhaleAvg { lines.append((flow.whaleVwap, "고래 평단", .yellow)) }
                if showVWAP {
                    lines.append((flow.allVwap, "전체 VWAP", .cyan))
                    lines.append((flow.retailVwap, "개미 VWAP", .orange))
                }
                for (price, label, color) in lines where price > minPrice && price < maxPrice {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y(price)))
                    line.addLine(to: CGPoint(x: size.width, y: y(price)))
                    context.stroke(line, with: .color(color.opacity(0.8)), style: StrokeStyle(lineWidth: 0.8, dash: [5, 3]))
                    context.draw(Text("\(label) \(fmtPrice(price))").font(.system(size: 8)).foregroundColor(color),
                                 at: CGPoint(x: 52, y: y(price) - 7))
                }
            }

            // 고래 버블: 큰 체결 가격 위치에 금액 비례 원
            if showBubbles {
                let maxAmount = flow.bubbles.map { $0.amount }.max() ?? 1
                for (i, bubble) in flow.bubbles.suffix(40).enumerated() where bubble.price > minPrice && bubble.price < maxPrice {
                    let bx = size.width * CGFloat(i + 1) / CGFloat(min(flow.bubbles.count, 40) + 1)
                    let radius = 3 + CGFloat(bubble.amount / maxAmount) * 11
                    let rect = CGRect(x: bx - radius, y: y(bubble.price) - radius, width: radius * 2, height: radius * 2)
                    let color = bubble.buy ? teal : Color.red
                    context.fill(Path(ellipseIn: rect), with: .color(color.opacity(0.35)))
                    context.stroke(Path(ellipseIn: rect), with: .color(color.opacity(0.8)), lineWidth: 1)
                    if bubble.amount >= 50000 {
                        context.draw(Text(fmtMoney(bubble.amount)).font(.system(size: 7).bold()).foregroundColor(color),
                                     at: CGPoint(x: bx, y: y(bubble.price) - radius - 6))
                    }
                }
            }

            // 포지션 선: 평단/손절/본전/+1R/청산가
            if account.hasPosition, account.positionSymbol == symbol, account.posAvg > 0 {
                let isLong = account.posDirection == "롱"
                let stopDist = account.posStop > 0 ? abs(account.posAvg - account.posStop) : account.posAvg * 0.003
                let oneR = isLong ? account.posAvg + stopDist : account.posAvg - stopDist
                let posLines: [(Double, String, Color)] = [
                    (account.posAvg, "평단", .white),
                    (account.posStop, "손절", .red),
                    (account.posAvg, "본전", .gray),
                    (oneR, "+1R", .green),
                    (account.posLiq, "청산가", .orange)
                ]
                for (price, label, color) in posLines where price > minPrice && price < maxPrice && price > 0 {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y(price)))
                    line.addLine(to: CGPoint(x: size.width, y: y(price)))
                    context.stroke(line, with: .color(color.opacity(0.85)), style: StrokeStyle(lineWidth: 0.9, dash: label == "평단" ? [CGFloat]() : [6, 3]))
                    context.draw(Text("\(label) \(fmtPrice(price))").font(.system(size: 8).bold()).foregroundColor(color),
                                 at: CGPoint(x: size.width - 64, y: y(price) - 7))
                }
            }

            if let last = visible.last {
                let lastY = y(last.close)
                var line = Path()
                line.move(to: CGPoint(x: 0, y: lastY))
                line.addLine(to: CGPoint(x: size.width, y: lastY))
                context.stroke(line, with: .color(Color.yellow.opacity(0.7)), style: StrokeStyle(lineWidth: 0.7, dash: [4, 4]))
                // 현재가 박스 + 다음 캔들 카운트다운
                let remain = max(0, Int(barSeconds - Date().timeIntervalSince1970.truncatingRemainder(dividingBy: barSeconds)))
                let boxText = "\(fmtPrice(last.close)) · \(remain / 60):\(String(format: "%02d", remain % 60))"
                let box = CGRect(x: size.width - 96, y: lastY - 10, width: 94, height: 20)
                context.fill(Path(roundedRect: box, cornerRadius: 4), with: .color(Color.yellow))
                context.draw(Text(boxText).font(.system(size: 9).bold()).foregroundColor(.black),
                             at: CGPoint(x: box.midX, y: box.midY))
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
                    accountGridCard

                    VStack(alignment: .leading, spacing: 8) {
                        Text("자동 진입 기록").font(.headline).foregroundColor(.white)
                        if account.decisions.isEmpty {
                            Text("점수 11점 이상 신호가 통과하면 웹 엔진이 바로 진입하고 이유를 여기 기록합니다.")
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
                        if account.fillRows.isEmpty {
                            Text("체결 데이터 없음 · 아직 체결이 없습니다.")
                                .font(.subheadline).foregroundColor(.gray)
                        } else {
                            HStack(spacing: 4) {
                                Text("시간").frame(width: 52, alignment: .leading)
                                Text("코인/방향").frame(width: 74, alignment: .leading)
                                Text("가격").frame(maxWidth: .infinity, alignment: .trailing)
                                Text("수량").frame(width: 56, alignment: .trailing)
                                Text("수수료").frame(width: 52, alignment: .trailing)
                                Text("실현PnL").frame(width: 62, alignment: .trailing)
                            }
                            .font(.caption2.bold()).foregroundColor(.gray)
                            ForEach(account.fillRows) { fill in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 4) {
                                        Text(String(fill.time.suffix(8))).frame(width: 52, alignment: .leading)
                                        Text("\(fill.symbol) \(fill.side) \(fill.kindLabel)").frame(width: 74, alignment: .leading)
                                        Text(fill.price).frame(maxWidth: .infinity, alignment: .trailing)
                                        Text(fill.qty).frame(width: 56, alignment: .trailing)
                                        Text(fmtMoney(fill.feeValue)).frame(width: 52, alignment: .trailing)
                                        Text(fill.hasPnl ? fmtSignedMoney(fill.pnlValue) : "-").frame(width: 62, alignment: .trailing)
                                            .foregroundColor(fill.pnlValue < 0 ? .red : .green)
                                    }
                                    .font(.caption).foregroundColor(.white).monospacedDigit().lineLimit(1)
                                    if !fill.reason.isEmpty {
                                        Text(fill.reason).font(.caption2).foregroundColor(.gray)
                                    }
                                }
                                Divider().background(Color.gray.opacity(0.25))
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

    private var holdingText: String {
        let sec = Int(account.posHoldingSeconds)
        if sec <= 0 { return "-" }
        if sec < 3600 { return "\(sec / 60)분" }
        return "\(sec / 3600)시간 \((sec % 3600) / 60)분"
    }

    // 웹 포지션 탭과 같은 계좌 그리드
    private var accountGridCard: some View {
        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 14) {
            webCell("자산 (Equity)", fmtMoneyFull(account.equity), "초기 \(fmtMoneyFull(account.initialEquity))",
                    account.equity >= account.initialEquity ? .green : .red)
            webCell("가용 잔고", fmtMoneyFull(account.available), "자산-사용·예약 (최소 $0)", .white)
            webCell("사용 증거금", fmtMoneyFull(account.usedMargin),
                    account.hasPosition ? "\(account.positionSymbol ?? "") \(Int(account.posLeverage))배 격리" : "포지션 없음", .white)
            webCell("미실현 PnL (가격 기준)", fmtSignedMoney(account.unrealizedPnl),
                    String(format: "순ROE %+.2f%% (수수료 포함)", account.posNetRoe), pnlColor)
            webCell("실현 PnL", fmtSignedMoney(account.realizedPnl), "종료 포지션 \(account.closedCount)건",
                    account.realizedPnl >= 0 ? .green : .red)
            webCell("누적 수수료", fmtMoney(account.fees), "편도 0.055% 가정", .white)
            webCell("다음 진입 증거금", fmtMoneyFull(account.nextEntryMargin),
                    "전액 진입 · 명목 BTC \(fmtMoney(account.nextEntryMargin * Double(leverage(for: "BTC")))) · SOL \(fmtMoney(account.nextEntryMargin * Double(leverage(for: "SOL")))) · 손절 ROE -5%", .yellow)
            webCell("일일 PnL", fmtSignedMoney(account.dailyPnlValue), "오늘 자정 자산 대비",
                    account.dailyPnlValue >= 0 ? .green : .red)
            webCell("누적 수익률", String(format: "%+.2f%%", account.cumulativeReturnPct),
                    "최고 자산 \(fmtMoneyFull(account.peakEquity))",
                    account.cumulativeReturnPct >= 0 ? .green : .red)
            webCell("펀딩비 누적 (추정)", fmtSignedMoney(account.fundingPnl), "양수면 받은 펀딩비",
                    account.fundingPnl >= 0 ? .green : .red)
            webCell("최대 낙폭", String(format: "%.2f%%", account.maxDrawdownPct),
                    String(format: "현재 낙폭 %.2f%% · 고점 대비", account.currentDrawdownPct), .red)
            webCell("승률", account.winRatePct.map { String(format: "%.1f%%", $0) } ?? "-",
                    "종료 \(account.closedCount)건 기준", .white)
        }
        .padding(14)
        .background(Color.white.opacity(0.05))
        .cornerRadius(14)
    }

    private func webCell(_ title: String, _ value: String, _ sub: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundColor(.gray).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.title3.bold()).foregroundColor(color).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(sub).font(.caption2).foregroundColor(.gray).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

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
                    Text(account.isStale ? "연동 지연" : "실시간").font(.caption).foregroundColor(account.isStale ? .orange : teal)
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
                    gridCell("증거금", fmtMoneyFull(account.posMargin))
                    gridCell("손절가", account.posStop > 0 ? AccountService.fmtNum(account.posStop) : "-")
                    gridCell("명목금액", fmtMoneyFull(account.posNotional))
                    gridCell("보유시간", holdingText)
                    gridCell("본전가", account.posBreakeven > 0 ? AccountService.fmtNum(account.posBreakeven) : "-")
                    gridCell("+1R 추적 시작", account.posActivation > 0 ? AccountService.fmtNum(account.posActivation) : "-")
                    gridCell("청산 거리", account.posLiqDistancePct > 0 ? String(format: "%.2f%%", account.posLiqDistancePct) : "-")
                    gridCell("진입 시각", account.posOpenedAt.isEmpty ? "-" : account.posOpenedAt)
                }
            } else {
                HStack {
                    Text(account.isStale ? "연동 지연 · 마지막 숫자 (포지션 여부 확인 불가)" : "열린 포지션 없음 · 웹 엔진 관망 중").foregroundColor(account.isStale ? .orange : .gray)
                    Spacer()
                    Text(account.isStale ? "연동 지연" : (account.synced ? "실시간" : "연동 대기")).font(.caption).foregroundColor(account.isStale ? .orange : teal)
                }
            }
            Text("웹 엔진 자동 진입 · 풀 시드 · 손절 ROE -5% · 익절 상한 없음 · 복리 · 앱은 기록용(주문 없음)")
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
                    PnlCalendarView(dailyPnl: account.dailyPnl, fillRows: account.fillRows, equity: account.equity)
                }
                .padding(14)
            }
            .background(Color.black)
            .navigationTitle("PnL 달력")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

struct PnlCalendarView: View {
    var dailyPnl: [String: Double] = [:]
    var fillRows: [FillRow] = []
    var equity: Double = 0
    @State private var monthOffset: Int = 0
    @State private var selectedKey: String? = nil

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
    private var monthValues: [Double] {
        let prefix = String(key(for: monthDate).prefix(7))
        return dailyPnl.filter { $0.key.hasPrefix(prefix) }.values.filter { $0 != 0 }
    }
    private var winDays: Int { monthValues.filter { $0 > 0 }.count }
    private var loseDays: Int { monthValues.filter { $0 < 0 }.count }
    private var bestDay: Double? { monthValues.max() }
    private var worstDay: Double? { monthValues.min() }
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
                Text(fmtSignedMoney(monthTotal))
                    .font(.subheadline.bold())
                    .foregroundColor(monthTotal > 0 ? .green : (monthTotal < 0 ? .red : .gray))
                    .monospacedDigit()
            }
            HStack(spacing: 12) {
                Text("수익일 \(winDays)일").font(.caption2).foregroundColor(.green)
                Text("손실일 \(loseDays)일").font(.caption2).foregroundColor(.red)
                Text("최고 \(bestDay.map { fmtSignedMoney($0) } ?? "데이터 없음")").font(.caption2).foregroundColor(.gray)
                Text("최악 \(worstDay.map { fmtSignedMoney($0) } ?? "데이터 없음")").font(.caption2).foregroundColor(.gray)
                Spacer()
                Button("오늘") { monthOffset = 0; selectedKey = key(for: Date()) }
                    .font(.caption2.bold()).foregroundColor(teal)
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
                Text("날짜별 PnL 데이터 없음 · 청산되면 그날 칸에 금액이 뜹니다.")
                    .font(.caption).foregroundColor(.gray)
            } else {
                Text("초록은 수익, 빨강은 손실입니다. 날짜를 누르면 상세가 뜹니다.")
                    .font(.caption).foregroundColor(.gray)
            }
            if let selectedKey {
                Divider().background(Color.gray.opacity(0.4))
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(selectedKey) 상세").font(.subheadline.bold()).foregroundColor(.white)
                        Spacer()
                        Text(dailyPnl[selectedKey].map { fmtSignedMoney($0) } ?? "데이터 없음")
                            .font(.subheadline.bold())
                            .foregroundColor((dailyPnl[selectedKey] ?? 0) >= 0 ? .green : .red)
                            .monospacedDigit()
                    }
                    let dayFills = fillRows.filter { $0.time.hasPrefix(selectedKey) }
                    if dayFills.isEmpty {
                        Text("이 날짜 체결 상세 데이터 없음").font(.caption).foregroundColor(.gray)
                    } else {
                        ForEach(dayFills) { fill in
                            Text("\(String(fill.time.suffix(8))) \(fill.symbol) \(fill.side) \(fill.kindLabel) · \(fill.price) · 수량 \(fill.qty) · 실현 \(fill.pnl)\(fill.reason.isEmpty ? "" : " · \(fill.reason)")")
                                .font(.caption).foregroundColor(.white)
                        }
                    }
                }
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
                    .stroke(selectedKey == key(for: date) ? Color.yellow : (isToday ? teal : Color.clear), lineWidth: 1)
            )
            .onTapGesture { selectedKey = key(for: date) }
        } else {
            Color.clear.frame(maxWidth: .infinity).padding(.vertical, 5)
        }
    }
}

// MARK: - 신호 탭


// MARK: - 매매 일지 탭 (기록용)
//
// 웹 엔진 체결 기록을 포지션 번호로 묶어 진입·청산 한 건씩 읽기 쉽게 보여준다.
// 앱에서는 주문하지 않는다.

struct TradeRecord: Identifiable {
    let id: String
    var symbol: String = ""
    var side: String = ""
    var leverage: Int = 0
    var entry: FillRow? = nil
    var exit: FillRow? = nil
    var dateKey: String { exit?.dateKey ?? entry?.dateKey ?? "" }
    var pnlValue: Double { exit?.pnlValue ?? 0 }
    var feeValue: Double { (entry?.feeValue ?? 0) + (exit?.feeValue ?? 0) }
    var isClosed: Bool { exit != nil }
}

struct JournalTab: View {
    var signalText: String
    var lastEval: Date?
    var account: AccountState = AccountState()
    @State private var filterSymbol: String = "전체"

    private var records: [TradeRecord] {
        var byKey: [String: TradeRecord] = [:]
        var order: [String] = []
        for fill in account.fillRows {
            let key = fill.positionId > 0 ? "p\(fill.positionId)" : "f\(fill.id.uuidString)"
            if byKey[key] == nil {
                byKey[key] = TradeRecord(id: key, symbol: fill.symbol, side: fill.side, leverage: fill.leverage)
                order.append(key)
            }
            if fill.kind == "exit" {
                byKey[key]?.exit = fill
            } else if byKey[key]?.entry == nil {
                byKey[key]?.entry = fill
            }
            if byKey[key]?.leverage == 0 { byKey[key]?.leverage = fill.leverage }
        }
        return order.compactMap { byKey[$0] }
            .sorted { ($0.exit?.ts ?? $0.entry?.ts ?? 0) > ($1.exit?.ts ?? $1.entry?.ts ?? 0) }
    }
    private var filtered: [TradeRecord] {
        filterSymbol == "전체" ? records : records.filter { $0.symbol == filterSymbol }
    }
    private var closed: [TradeRecord] { records.filter { $0.isClosed } }
    private var winCount: Int { closed.filter { $0.pnlValue > 0 }.count }
    private var loseCount: Int { closed.filter { $0.pnlValue < 0 }.count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DeskHeader(signalText: signalText, lastEval: lastEval, account: account)
                    summaryCard
                    filterRow
                    if filtered.isEmpty {
                        Text(account.isStale ? "연동 지연 · 마지막 기록을 불러오지 못했습니다." : "매매 기록이 없습니다. 웹 엔진이 진입·청산하면 여기 날짜별로 쌓입니다.")
                            .font(.subheadline).foregroundColor(account.isStale ? .orange : .gray)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.white.opacity(0.05)).cornerRadius(14)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 14) {
                            ForEach(groupedDates, id: \.self) { day in
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text(day).font(.subheadline.bold()).foregroundColor(.white)
                                        Spacer()
                                        let dayPnl = filtered.filter { $0.dateKey == day && $0.isClosed }.reduce(0) { $0 + $1.pnlValue }
                                        Text((dayPnl >= 0 ? "+" : "-") + fmtMoneyFull(abs(dayPnl)))
                                            .font(.subheadline.bold()).monospacedDigit()
                                            .foregroundColor(dayPnl > 0 ? .green : (dayPnl < 0 ? .red : .gray))
                                    }
                                    ForEach(filtered.filter { $0.dateKey == day }) { record in
                                        recordCard(record)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(14)
            }
            .background(Color.black)
            .navigationTitle("매매 일지")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private var groupedDates: [String] {
        var seen: [String] = []
        for r in filtered where !seen.contains(r.dateKey) { seen.append(r.dateKey) }
        return seen
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("매매 일지 요약").font(.headline).foregroundColor(.white)
                Spacer()
                Text(account.isStale ? "연동 지연 · 마지막 숫자" : (account.synced ? "실시간 연동" : "연동 대기"))
                    .font(.caption).foregroundColor(account.isStale ? .orange : teal)
            }
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                summaryCell("자산", fmtMoneyFull(account.equity), .white)
                summaryCell("실현 PnL", (account.realizedPnl >= 0 ? "+" : "-") + fmtMoneyFull(abs(account.realizedPnl)),
                            account.realizedPnl >= 0 ? .green : .red)
                summaryCell("종료 / 승 / 패", "\(closed.count)건 · \(winCount)승 · \(loseCount)패", .white)
                summaryCell("승률", account.winRatePct.map { String(format: "%.1f%%", $0) } ?? "-", .white)
                summaryCell("누적 수수료", fmtMoneyFull(account.fees), .white)
                summaryCell("미실현 PnL", fmtSignedMoney(account.unrealizedPnl),
                            account.unrealizedPnl >= 0 ? .green : .red)
            }
            Text("자동매매는 웹 엔진이 하고, 앱은 기록만 보여줍니다. 앱에서 주문하지 않습니다.")
                .font(.caption2).foregroundColor(.gray)
        }
        .padding(14)
        .background(Color.white.opacity(0.05))
        .cornerRadius(14)
    }

    private func summaryCell(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundColor(.gray)
            Text(value).font(.subheadline.bold()).foregroundColor(color).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private var filterRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(["전체"] + MarketService.majors, id: \.self) { sym in
                    Button { filterSymbol = sym } label: {
                        Text(sym).font(.caption.bold())
                            .foregroundColor(filterSymbol == sym ? .black : .white)
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(filterSymbol == sym ? teal : Color.white.opacity(0.09))
                            .cornerRadius(16)
                    }
                }
            }
        }
    }

    private func recordCard(_ record: TradeRecord) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(record.symbol).font(.headline).foregroundColor(.white)
                Text(record.side).font(.caption.bold()).foregroundColor(.black)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(record.side == "롱" ? Color.green : Color.red).cornerRadius(5)
                if record.leverage > 0 {
                    Text("\(record.leverage)배").font(.caption.bold()).foregroundColor(teal)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(teal.opacity(0.15)).cornerRadius(5)
                }
                Spacer()
                if record.isClosed {
                    Text((record.pnlValue >= 0 ? "+" : "-") + fmtMoneyFull(abs(record.pnlValue)))
                        .font(.headline.bold()).monospacedDigit()
                        .foregroundColor(record.pnlValue > 0 ? .green : (record.pnlValue < 0 ? .red : .gray))
                } else {
                    Text("보유 중").font(.caption.bold()).foregroundColor(.yellow)
                }
            }
            if let entry = record.entry {
                journalRow("진입", "\(entry.time) · \(entry.price)")
            }
            if let exit = record.exit {
                journalRow("청산", "\(exit.time) · \(exit.price)")
            } else if account.hasPosition, account.positionSymbol == record.symbol {
                journalRow("현재가", AccountService.fmtNum(account.posMark))
                journalRow("미실현 PnL", fmtSignedMoney(account.unrealizedPnl) + String(format: " · ROE %+.2f%%", account.posNetRoe))
            }
            journalRow("수량", (record.entry ?? record.exit)?.qty ?? "-")
            journalRow("수수료", fmtMoneyFull(record.feeValue))
            if let exit = record.exit, !exit.reason.isEmpty {
                journalRow("청산 사유", exit.reason)
            }
            if let entry = record.entry, !entry.reason.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("진입 사유").font(.caption2).foregroundColor(.gray)
                    Text(entry.reason).font(.caption).foregroundColor(.white)
                }
            }
        }
        .padding(14)
        .background(Color.white.opacity(0.05))
        .cornerRadius(14)
    }

    private func journalRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title).font(.caption.bold()).foregroundColor(teal).frame(width: 72, alignment: .leading)
            Text(value).font(.caption).foregroundColor(.white).monospacedDigit()
            Spacer()
        }
    }
}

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
    @Binding var messages: [ChatMessage]
    @State private var input: String = ""

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            DeskHeader(signalText: signalText, lastEval: lastEval, account: account)
                            bubble("안녕하세요, 다니엘입니다. \(statusLine) 궁금한 점을 물어보세요.", mine: false)
                            ForEach(account.decisions.prefix(8), id: \.self) { item in
                                bubble("자동 진입 기록: \(item)", mine: false)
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
                    TextField("다니엘에게 물어보세요", text: $input)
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
        if account.isStale {
            return "연동이 지연돼 마지막 숫자를 보여드리고 있습니다. 자산은 \(fmtMoneyFull(account.equity))입니다."
        }
        if account.hasPosition {
            return "지금 \(account.positionText) \(Int(account.posLeverage))배 보유 중이고 미실현 \(fmtSignedMoney(account.unrealizedPnl))입니다."
        }
        return "지금은 웹 엔진이 관망 중이고 자산은 \(fmtMoneyFull(account.equity))입니다."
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
            if let latest = account.decisions.first { return "최근 자동 진입 기록입니다: \(latest)" }
            return "아직 자동 진입 기록이 없습니다. 신호가 통과하면 이유를 여기 남기겠습니다."
        }
        if s.contains("잔고") || s.contains("자산") || s.contains("돈") || s.contains("얼마") {
            return "자산 \(fmtMoneyFull(account.equity)), 가용 \(fmtMoneyFull(account.available)), 실현 PnL \(fmtSignedMoney(account.realizedPnl)), 수수료 \(fmtMoneyFull(account.fees))입니다."
        }
        if s.contains("포지션") || s.contains("뭐 들고") || s.contains("보유") {
            return statusLine
        }
        if s.contains("방향") || s.contains("시장") || s.contains("롱") || s.contains("숏") {
            return "자동매매는 웹 엔진이 합니다. 점수 11점 이상에 상위 방향·거래량·RSI·청산 안전·수수료 필터를 전부 통과하면 바로 진입합니다. 앱은 기록용입니다."
        }
        if s.contains("손절") {
            return account.hasPosition ? "손절가는 \(AccountService.fmtNum(account.posStop))이고 포지션 ROE -5% 기준입니다. +1R부터 본전/추적 손절로 끌고 갑니다." : "손절은 포지션 ROE -5% 기준입니다. 지금은 포지션이 없습니다."
        }
        if s.contains("안녕") || s.contains("하이") {
            return "안녕하세요! \(statusLine)"
        }
        return "\(statusLine) 진입 이유, 잔고, 포지션 중에 물어보세요."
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
        filter == "전체" ? items : items.filter { $0.category == filter }
    }
    private var badCount: Int { items.filter { $0.sentiment < 0 }.count }
    private var goodCount: Int { items.filter { $0.sentiment > 0 }.count }
    private var sentimentScore: Double {
        guard !items.isEmpty else { return 0 }
        return Double(items.map { $0.sentiment }.reduce(0, +)) / Double(items.count) * 10
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    DeskHeader(signalText: signalText, lastEval: lastEval, account: account)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("뉴스 · 이슈 게이트").font(.headline).foregroundColor(.white)
                        Text("감정점수 \(String(format: "%+.1f", sentimentScore)) · 긍정 \(goodCount)건 · 부정 \(badCount)건 · 전체 \(items.count)건")
                            .font(.subheadline.bold())
                            .foregroundColor(sentimentScore < -2 ? .red : (sentimentScore > 2 ? .green : teal))
                        Text("뉴스는 진입을 차단하지 않고 다니엘 판단에만 반영돼.")
                            .font(.caption).foregroundColor(.gray)
                        Text("코인니스 + 글로벌 크립토(Cointelegraph·Decrypt·The Block) + 매크로(CNBC·Bloomberg·연준) 실시간 수집")
                            .font(.caption).foregroundColor(.gray)
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(14)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(["전체", "코인니스", "글로벌", "매크로"], id: \.self) { source in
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
                        Text("\(filter) 뉴스 데이터 없음 · 당겨서 새로고침해줘.")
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
                Text(item.category).font(.caption2).foregroundColor(.gray)
                if item.sentiment < 0 {
                    Text("부정").font(.caption2.bold()).foregroundColor(.red)
                } else if item.sentiment > 0 {
                    Text("긍정").font(.caption2.bold()).foregroundColor(.green)
                } else {
                    Text("중립").font(.caption2).foregroundColor(.gray)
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

// MARK: - 설정 탭

struct SettingsTab: View {
    var signalText: String
    var lastEval: Date?
    var account: AccountState = AccountState()
    @AppStorage(TradingSettings.seedKey) private var seedAmountUSD: Double = TradingSettings.defaultSeed
    @AppStorage("leverageBTC") private var leverageBTC: Int = 25
    @AppStorage("leverageETH") private var leverageETH: Int = 25
    @AppStorage("leverageSOL") private var leverageSOL: Int = 20
    @AppStorage("leverageXRP") private var leverageXRP: Int = 20
    @State private var seedText: String = ""
    @State private var seedError: String = ""
    @State private var savedMessage: String = ""
    @FocusState private var seedFocused: Bool
    @AppStorage("alertsEnabled") private var alertsEnabled: Bool = true
    @AppStorage("signalAlerts") private var signalAlerts: Bool = true
    @AppStorage("whaleAlerts") private var whaleAlerts: Bool = true
    @AppStorage("priceAlerts") private var priceAlerts: Bool = true

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DeskHeader(signalText: signalText, lastEval: lastEval, account: account)

                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 10) {
                            AnimatedAvatar(size: 52)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Daniel").font(.title3.bold()).foregroundColor(.white)
                                Text("SMC 자동매매").font(.caption).foregroundColor(.gray)
                            }
                        }
                        Text("자동매매는 웹 엔진이 합니다. 앱은 차트·실시간 금액·PnL·달력·매매 일지 기록용입니다.")
                            .font(.subheadline).foregroundColor(.gray)
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(14)

                    seedLeverageCard

                    VStack(alignment: .leading, spacing: 8) {
                        Text("매매 규칙").font(.headline).foregroundColor(.white)
                        ruleRow("대상", "대장 4개 BTC·ETH·SOL·XRP · 전 시간봉 1분~월봉")
                        ruleRow("시드", "\(fmtMoneyFull(seedAmountUSD)) · 풀 시드 전액 증거금")
                        ruleRow("레버리지", "BTC \(leverageBTC)배 · ETH \(leverageETH)배 · SOL \(leverageSOL)배 · XRP \(leverageXRP)배")
                        ruleRow("진입", "풀 시드 전액 · 점수 11점 이상 · 신호 자동 진입")
                        ruleRow("손절", "포지션 ROE -5% (레버리지 기준, 수수료 포함)")
                        ruleRow("익절", "상한 없음 · +1R부터 본전/추적 손절")
                        ruleRow("복리", "자산이 늘고 줄면 다음 거래 수량 자동 재계산")
                        ruleRow("지표", "BOS·CHoCH·FVG·iFVG·OB·EQH/EQL·유동성 스윕·청산맵·고래·거래량·RSI·뉴스 전부")
                        ruleRow("평가", "서버에서 매분 평가 · 앱을 닫아도 24시간 실행")
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(14)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("알림").font(.headline).foregroundColor(.white)
                        Toggle("알림 전체", isOn: $alertsEnabled)
                        Toggle("자동 진입·청산 알림", isOn: $signalAlerts).disabled(!alertsEnabled)
                        Toggle("고래 큰 체결 알림", isOn: $whaleAlerts).disabled(!alertsEnabled)
                        Toggle("가격 급변 알림", isOn: $priceAlerts).disabled(!alertsEnabled)
                        Button("알림 권한 요청") { NotifyService.requestPermission() }
                            .font(.caption.bold()).foregroundColor(teal)
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(14)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("데이터 출처").font(.headline).foregroundColor(.white)
                        ruleRow("시세·차트·고래·청산", "OKX 공개 API (바이비트 지역 차단으로 대체)")
                        ruleRow("뉴스", "코인니스 · Cointelegraph · Decrypt · The Block · CNBC · Bloomberg · 연준")
                        ruleRow("계좌·포지션", account.isStale ? "연동 지연 · 마지막 숫자 표시 중" : (account.synced ? "실시간 연동 중" : "연동 데이터 없음"))
                        ruleRow("주문", "앱에서 주문하지 않음 · 웹 엔진 자동매매")
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(14)

                    Text("Daniel 버전 1.2 · 통계 우위는 아직 검증 중입니다. 수익 보장이 아닙니다.")
                        .font(.caption2).foregroundColor(.gray)
                }
                .padding(14)
            }
            .background(Color.black)
            .navigationTitle("설정")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { if seedText.isEmpty { seedText = Self.seedInputText(seedAmountUSD) } }
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("시드 저장") { saveSeed() }
                        .font(.caption.bold()).foregroundColor(teal)
                }
            }
        }
    }

    // MARK: 시드 · 레버리지 설정 카드

    private var seedLeverageCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("시드 · 레버리지").font(.headline).foregroundColor(.white)
                Spacer()
                Button("기본값으로") { resetTradingSettings() }
                    .font(.caption.bold()).foregroundColor(teal)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("시드 금액 (USD)").font(.caption.bold()).foregroundColor(teal)
                HStack(spacing: 8) {
                    Text("$").font(.headline).foregroundColor(.gray)
                    TextField("1400000", text: $seedText)
                        .keyboardType(.decimalPad)
                        .focused($seedFocused)
                        .font(.title3.bold()).foregroundColor(.white).monospacedDigit()
                        .padding(.horizontal, 10).padding(.vertical, 9)
                        .background(Color.white.opacity(0.08))
                        .cornerRadius(9)
                    Button("저장") { saveSeed() }
                        .font(.subheadline.bold()).foregroundColor(.black)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(teal)
                        .cornerRadius(9)
                }
                if !seedError.isEmpty {
                    Text(seedError).font(.caption).foregroundColor(.red)
                } else {
                    Text("현재 시드 \(fmtMoneyFull(seedAmountUSD)) · 1회 손절 -5% = -\(fmtMoneyFull(seedAmountUSD * 0.05)) · +1R = +\(fmtMoneyFull(seedAmountUSD * 0.05))")
                        .font(.caption).foregroundColor(.gray)
                }
            }

            Divider().background(Color.gray.opacity(0.3))

            leverageRow(symbol: "BTC", value: $leverageBTC)
            leverageRow(symbol: "ETH", value: $leverageETH)
            leverageRow(symbol: "SOL", value: $leverageSOL)
            leverageRow(symbol: "XRP", value: $leverageXRP)

            if !savedMessage.isEmpty {
                Text(savedMessage).font(.caption.bold()).foregroundColor(teal)
            }
            Text("바꾼 값은 앱에 저장되고 차트·포지션의 레버리지 표시와 명목금액·초기 시드 계산에 바로 반영됩니다. 웹 엔진 반영은 웹 설정에서 바꿔 주세요.")
                .font(.caption2).foregroundColor(.gray)
        }
        .padding(14)
        .background(Color.white.opacity(0.05))
        .cornerRadius(14)
    }

    private func leverageRow(symbol: String, value: Binding<Int>) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 1) {
                Text(symbol).font(.subheadline.bold()).foregroundColor(.white)
                Text("명목 \(fmtMoney(seedAmountUSD * Double(value.wrappedValue))) · 최대 \(TradingSettings.maxLeverage(for: symbol))배")
                    .font(.caption2).foregroundColor(.gray).monospacedDigit()
            }
            Spacer()
            Text("\(value.wrappedValue)배")
                .font(.headline.bold()).foregroundColor(teal).monospacedDigit()
                .frame(width: 58, alignment: .trailing)
            Stepper("", value: value, in: 1...TradingSettings.maxLeverage(for: symbol))
                .labelsHidden()
                .onChange(of: value.wrappedValue) { newValue in
                    savedMessage = "\(symbol) 레버리지 \(newValue)배 저장됨 · 명목 \(fmtMoney(seedAmountUSD * Double(newValue)))"
                }
        }
    }

    private func saveSeed() {
        let cleaned = seedText
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: " ", with: "")
        guard let value = Double(cleaned), value > 0, value <= 1_000_000_000_000 else {
            seedError = "시드는 0보다 큰 숫자로 입력해줘. 예: 1400000"
            return
        }
        seedError = ""
        seedAmountUSD = value
        seedText = Self.seedInputText(value)
        seedFocused = false
        savedMessage = "시드 \(fmtMoneyFull(value)) 저장됨 · 손절 -5% = -\(fmtMoneyFull(value * 0.05))"
    }

    private func resetTradingSettings() {
        seedAmountUSD = TradingSettings.defaultSeed
        leverageBTC = TradingSettings.defaultLeverage(for: "BTC")
        leverageETH = TradingSettings.defaultLeverage(for: "ETH")
        leverageSOL = TradingSettings.defaultLeverage(for: "SOL")
        leverageXRP = TradingSettings.defaultLeverage(for: "XRP")
        seedText = Self.seedInputText(TradingSettings.defaultSeed)
        seedError = ""
        savedMessage = "기본값으로 저장됨 · 시드 \(fmtMoneyFull(TradingSettings.defaultSeed)) · BTC·ETH 25배 · SOL·XRP 20배"
    }

    private static func seedInputText(_ value: Double) -> String {
        if value == value.rounded() { return String(Int(value)) }
        return String(value)
    }

    private func ruleRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title).font(.caption.bold()).foregroundColor(teal).frame(width: 64, alignment: .leading)
            Text(value).font(.caption).foregroundColor(.white)
            Spacer()
        }
    }
}
