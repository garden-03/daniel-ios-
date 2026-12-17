import WidgetKit
import SwiftUI

// MARK: - 모델

struct DeskEntry: TimelineEntry {
    let date: Date
    var asset: String = "BTC"
    var direction: String = ""          // long / short / "" (포지션 없음)
    var leverage: Double = 0
    var price: Double = 0
    var change24hPct: Double = 0
    var unrealizedPnl: Double = 0
    var roePct: Double = 0
    var equity: Double = 1400000
    var spark: [Double] = []
    var qty: Double = 0
    var avgEntry: Double = 0
    var margin: Double = 0
    var cashBalance: Double = 0
    var serverNow: Double = 0
    var synced: Bool = false
    var isStale: Bool { synced && serverNow > 0 && Date().timeIntervalSince1970 - serverNow > 180 }
    var hasPosition: Bool { !direction.isEmpty }
    var isLong: Bool { direction == "long" }
}

// MARK: - 데이터

enum WidgetService {
    static let ntfyURL = URL(string: "https://ntfy.sh/daniel-desk-7f3k9x2m/json?poll=1&since=10m")!
    static let stateURLs: [String] = [
        "https://jsonblob.com/api/jsonBlob/JSONBLOB_ID_PLACEHOLDER",
        "https://superjsonblob.com/api/jsonBlob/3dacdec1-4e8f-43d5-8707-9fb61d9636e3",
        "https://raw.githubusercontent.com/garden-03/daniel-ios-/main/state.json",
    ]

    // 체결 즉시 발행되는 superjsonblob을 먼저 읽고, 실패하면 옛 경로에서
    // serverNow가 가장 최신인 것을 쓴다. (ntfy 옛 메시지가 최신 상태를 덮지 않게)
    private static func fetchState() async -> [String: Any]? {
        if let url = URL(string: "https://superjsonblob.com/api/jsonBlob/3dacdec1-4e8f-43d5-8707-9fb61d9636e3") {
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            req.timeoutInterval = 6
            req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            if let (data, response) = try? await URLSession.shared.data(for: req),
               (response as? HTTPURLResponse)?.statusCode == 200,
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                return root
            }
        }
        var best: [String: Any]?
        var bestNow: Double = -1
        for urlString in stateURLs where !urlString.contains("PLACEHOLDER") {
            guard let url = URL(string: urlString) else { continue }
            var fallback = URLRequest(url: url)
            fallback.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            fallback.timeoutInterval = 8
            fallback.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            if let (data, response) = try? await URLSession.shared.data(for: fallback),
               (response as? HTTPURLResponse)?.statusCode == 200,
               let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let now = num(root["serverNow"]) ?? 0
                if now > bestNow { bestNow = now; best = root }
            }
        }
        return best
    }

    static func fetch() async -> DeskEntry {
        var entry = DeskEntry(date: Date())
        // 1) 서버 계좌 상태 (포지션·자산·PnL) — ntfy 실시간, state.json 폴백
        if var root = await fetchState() {
            // 중첩 구조(paper/account/data/state) 방어
            if root["equity"] == nil && root["position"] == nil {
                for key in ["paper", "account", "data", "state"] {
                    if let nested = root[key] as? [String: Any] { root = nested; break }
                }
            }
            entry.synced = true
            entry.serverNow = num(root["serverNow"]) ?? 0
            entry.equity = num(root["equity"]) ?? entry.equity
            entry.cashBalance = num(root["cashBalance"]) ?? 0
            entry.unrealizedPnl = num(root["unrealizedPnl"]) ?? 0
            if let pos = root["position"] as? [String: Any],
               let asset = (pos["asset"] as? String) ?? (pos["symbol"] as? String), !asset.isEmpty {
                entry.asset = asset.replacingOccurrences(of: "USDT", with: "").uppercased()
                entry.direction = (pos["direction"] as? String) ?? ""
                entry.leverage = num(pos["leverage"]) ?? 0
                entry.price = num(pos["markPrice"]) ?? num(pos["avgEntryPrice"]) ?? 0
                entry.unrealizedPnl = num(pos["unrealizedPnl"]) ?? entry.unrealizedPnl
                entry.roePct = num(pos["roePct"]) ?? num(pos["netRoePct"]) ?? 0
                entry.qty = num(pos["quantity"]) ?? num(pos["qty"]) ?? 0
                entry.avgEntry = num(pos["avgEntryPrice"]) ?? num(pos["averageEntryPrice"]) ?? num(pos["entryPrice"]) ?? 0
                entry.margin = num(pos["margin"]) ?? num(pos["usedMargin"]) ?? 0
            }
        }
        // 2) OKX 실시간 티커 + 1분 캔들 스파크라인
        let inst = "\(entry.asset)-USDT-SWAP"
        if let url = URL(string: "https://www.okx.com/api/v5/market/ticker?instId=\(inst)"),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let rows = root["data"] as? [[String: Any]], let row = rows.first {
            if let last = num(row["last"]), last > 0 { entry.price = last }
            if let open = num(row["open24h"]), open > 0, entry.price > 0 {
                entry.change24hPct = (entry.price - open) / open * 100
            }
        }
        // OKX 현재가로 미실현 PnL·자산·ROE를 위젯 갱신 시점에 다시 계산
        if entry.hasPosition, entry.qty > 0, entry.avgEntry > 0, entry.price > 0 {
            let gross = entry.isLong ? entry.qty * (entry.price - entry.avgEntry)
                                     : entry.qty * (entry.avgEntry - entry.price)
            entry.unrealizedPnl = gross
            if entry.cashBalance != 0 { entry.equity = entry.cashBalance + gross }
            if entry.margin > 0 { entry.roePct = gross / entry.margin * 100 }
        }
        if let url = URL(string: "https://www.okx.com/api/v5/market/candles?instId=\(inst)&bar=1m&limit=60"),
           let (data, _) = try? await URLSession.shared.data(from: url),
           let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let rows = root["data"] as? [[Any]] {
            entry.spark = rows.reversed().compactMap { $0.count > 4 ? num($0[4]) : nil }
        }
        return entry
    }

    private static func num(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let s = value as? String { return Double(s) }
        return nil
    }
}

// MARK: - 타임라인

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> DeskEntry {
        var e = DeskEntry(date: Date())
        e.asset = "BTC"; e.direction = ""; e.leverage = 0
        e.price = 0; e.change24hPct = 0; e.unrealizedPnl = 0
        e.roePct = 0; e.equity = 1400000
        e.spark = []
        return e
    }

    func getSnapshot(in context: Context, completion: @escaping (DeskEntry) -> Void) {
        Task { completion(await WidgetService.fetch()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DeskEntry>) -> Void) {
        Task {
            let entry = await WidgetService.fetch()
            let next = Calendar.current.date(byAdding: .minute, value: 1, to: Date()) ?? Date().addingTimeInterval(60)
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }
}

// MARK: - 뷰

struct Sparkline: View {
    let values: [Double]
    let color: Color

    var body: some View {
        GeometryReader { geo in
            if values.count > 1 {
                let minV = values.min() ?? 0
                let maxV = values.max() ?? 1
                let span = max(maxV - minV, 0.0000001)
                let stepX = geo.size.width / CGFloat(values.count - 1)
                ZStack {
                    // 채움
                    Path { path in
                        for (i, v) in values.enumerated() {
                            let x = CGFloat(i) * stepX
                            let y = geo.size.height * (1 - CGFloat((v - minV) / span))
                            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                            else { path.addLine(to: CGPoint(x: x, y: y)) }
                        }
                        path.addLine(to: CGPoint(x: geo.size.width, y: geo.size.height))
                        path.addLine(to: CGPoint(x: 0, y: geo.size.height))
                        path.closeSubpath()
                    }
                    .fill(color.opacity(0.18))
                    // 선
                    Path { path in
                        for (i, v) in values.enumerated() {
                            let x = CGFloat(i) * stepX
                            let y = geo.size.height * (1 - CGFloat((v - minV) / span))
                            if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                            else { path.addLine(to: CGPoint(x: x, y: y)) }
                        }
                    }
                    .stroke(color, style: StrokeStyle(lineWidth: 2, lineJoin: .round))
                }
            }
        }
    }
}

struct DanielWidgetView: View {
    var entry: DeskEntry
    @Environment(\.widgetFamily) var family

    private var accent: Color {
        if entry.hasPosition { return entry.unrealizedPnl >= 0 ? .green : .red }
        return entry.change24hPct >= 0 ? .green : .red
    }
    private var teal: Color { Color(red: 0.1, green: 0.85, blue: 0.75) }

    private func fmtPrice(_ v: Double) -> String {
        if v <= 0 { return "-" }
        if v >= 1000 { return String(format: "%.1f", v) }
        if v >= 1 { return String(format: "%.3f", v) }
        return String(format: "%.4f", v)
    }
    private func fmtMoney(_ v: Double) -> String {
        String(format: "%@%.2f", v >= 0 ? "+" : "-", abs(v))
    }
    private func fmtEquity(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return f.string(from: NSNumber(value: v)) ?? String(format: "%.2f", v)
    }

    var body: some View {
        if family == .systemSmall {
            smallView
        } else {
            mediumView
        }
    }

    // 작은 위젯 전용: Daniel, 코인·방향·레버리지, 큰 현재가, PnL·ROE, 자산만
    private var smallView: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.green)
                Text("Daniel")
                    .font(.system(size: 15, weight: .heavy))
                    .foregroundColor(.white)
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text("자산 $\(fmtEquity(entry.equity))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.gray)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(entry.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                        .font(.system(size: 9))
                        .foregroundColor(.gray)
                }
            }
            HStack(spacing: 5) {
                Text(entry.asset)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                if entry.hasPosition {
                    Text(entry.isLong ? "롱" : "숏")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(entry.isLong ? Color.green : Color.red)
                        .cornerRadius(4)
                    Text("\(Int(entry.leverage))배")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(teal)
                } else {
                    Text(entry.isStale ? "연동 지연" : (entry.synced ? "관망 중" : "연동 대기"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(entry.isStale ? .orange : .gray)
                }
            }
            Spacer(minLength: 0)
            Text(fmtPrice(entry.price))
                .font(.system(size: 30, weight: .heavy))
                .foregroundColor(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if entry.hasPosition {
                Text("PnL \(fmtMoney(entry.unrealizedPnl))$ · ROE \(String(format: "%@%.2f%%", entry.roePct >= 0 ? "+" : "", entry.roePct))")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(accent)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Text(String(format: "%@%.2f%%", entry.change24hPct >= 0 ? "+" : "", entry.change24hPct))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(entry.change24hPct >= 0 ? .green : .red)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var mediumView: some View {
        VStack(alignment: .leading, spacing: 6) {
            // 헤더: 코인 + Daniel 로고 느낌
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(entry.asset)USDT")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundColor(.white)
                    Text(entry.date, format: .dateTime.month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                        .font(.system(size: 11))
                        .foregroundColor(.gray)
                }
                Spacer()
                HStack(spacing: 2) {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.green)
                    Text("Daniel")
                        .font(.system(size: 16, weight: .heavy))
                        .foregroundColor(.white)
                }
            }

            // 포지션 배지
            if entry.hasPosition {
                HStack(spacing: 5) {
                    Text(entry.isLong ? "롱" : "숏")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(entry.isLong ? Color.green : Color.red)
                        .cornerRadius(4)
                    Text("\(Int(entry.leverage))배")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(teal)
                    Spacer()
                    Text("자산 $\(fmtEquity(entry.equity))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.gray)
                }
            } else {
                HStack {
                    Text(entry.isStale ? "연동 지연 · 마지막 숫자" : (entry.synced ? "관망 중 · 웹 엔진 자동매매" : "연동 대기 중"))
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(entry.isStale ? .orange : .gray)
                    Spacer()
                    Text("자산 $\(fmtEquity(entry.equity))")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.gray)
                }
            }

            // 스파크라인
            Sparkline(values: entry.spark, color: accent)
                .frame(height: 44)

            // 현재가 + 변동/PnL
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(fmtPrice(entry.price))
                    .font(.system(size: 30, weight: .heavy))
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                VStack(alignment: .leading, spacing: 0) {
                        Text(String(format: "%@%.2f%%", entry.change24hPct >= 0 ? "+" : "", entry.change24hPct))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(entry.change24hPct >= 0 ? .green : .red)
                        if entry.hasPosition {
                            Text("PnL \(fmtMoney(entry.unrealizedPnl))$ · ROE \(String(format: "%@%.2f%%", entry.roePct >= 0 ? "+" : "", entry.roePct))")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(accent)
                        }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - 위젯

struct DanielWidget: Widget {
    let kind: String = "DanielWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: Provider()) { entry in
            DanielWidgetView(entry: entry)
                .modifier(WidgetBackground())
        }
        .configurationDisplayName("Daniel 포지션")
        .description("포지션·현재가·PnL·자산 (갱신 시각 표시)")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct WidgetBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content.containerBackground(for: .widget) { Color.black }
        } else {
            content.background(Color.black)
        }
    }
}

@main
struct DanielWidgetBundle: WidgetBundle {
    var body: some Widget {
        DanielWidget()
    }
}
