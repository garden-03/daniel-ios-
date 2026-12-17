import SwiftUI

struct ChartView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ticker: LiveTickerService
    @State private var coin: MajorCoin = .btc
    @State private var bar: String = "1m"
    @State private var candles: [Candle] = []
    @State private var loading = true
    @State private var visibleCount: Double = 80
    @State private var endOffset: Double = 0   // 0 = 최신, 양수 = 과거로 이동
    @State private var dragStartOffset: Double = 0
    @State private var pinchStartCount: Double = 80
    @State private var didPickInitialCoin = false

    private let bars = ["1m", "5m", "15m", "1h", "4h", "1d"]

    var body: some View {
        let live = store.live
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AppHeader(title: "차트")
                StaleBanner(account: live)

                HStack(spacing: 8) {
                    ForEach(MajorCoin.allCases) { c in
                        Button { coin = c } label: {
                            Text(c.rawValue).font(.caption.bold())
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(coin == c ? Theme.teal : Color.white.opacity(0.08))
                                .foregroundColor(coin == c ? .black : .white)
                                .cornerRadius(9)
                        }
                    }
                    Spacer()
                    if let p = ticker.prices[coin] {
                        VStack(alignment: .trailing, spacing: 0) {
                            Text(Fmt.price(p.price)).font(.headline).foregroundColor(.white)
                            Text(Fmt.pct(p.change24hPct)).font(.caption2.bold())
                                .foregroundColor(Theme.pnl(p.change24hPct))
                        }
                    }
                }

                HStack(spacing: 6) {
                    ForEach(bars, id: \.self) { b in
                        Button { bar = b } label: {
                            Text(b).font(.caption2.bold())
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background(bar == b ? Color.white.opacity(0.25) : Color.white.opacity(0.06))
                                .foregroundColor(.white)
                                .cornerRadius(7)
                        }
                    }
                    Spacer()
                    Text("드래그 이동 · 핀치 확대").font(.caption2).foregroundColor(.gray)
                }

                Card {
                    if loading && candles.isEmpty {
                        ProgressView("차트 불러오는 중").foregroundColor(.gray)
                            .frame(maxWidth: .infinity).frame(height: 320)
                    } else if candles.isEmpty {
                        Text("차트 데이터 없음 · 당겨서 새로고침해 주세요")
                            .font(.subheadline).foregroundColor(.gray)
                            .frame(maxWidth: .infinity).frame(height: 320)
                    } else {
                        CandleCanvas(candles: displayCandles,
                                     visibleCount: Int(visibleCount),
                                     endOffset: Int(endOffset),
                                     livePrice: ticker.prices[coin]?.price,
                                     avgPrice: live.position?.coin == coin ? live.position?.avgPrice : nil,
                                     stopPrice: live.position?.coin == coin ? live.position?.stopPrice : nil)
                            .frame(height: 340)
                            .gesture(dragGesture)
                            .simultaneousGesture(pinchGesture)
                            .onTapGesture(count: 2) {
                                visibleCount = 80; endOffset = 0
                            }
                    }
                }

                if let pos = live.position, pos.coin == coin {
                    PositionCard(account: live)
                }
                Text("OKX 시세 · 웹 엔진이 자동매매하고 앱은 기록만 보여줍니다")
                    .font(.caption2).foregroundColor(.gray)
            }
            .padding(14)
        }
        .background(Color.black)
        .refreshable { await load() }
        .task(id: "\(coin.rawValue)-\(bar)") { await loadLoop() }
        .onAppear {
            if !didPickInitialCoin {
                didPickInitialCoin = true
                if let held = store.account.position?.coin { coin = held }
            }
        }
    }

    /// 마지막 캔들은 실시간 가격으로 갱신
    private var displayCandles: [Candle] {
        guard var last = candles.last, let p = ticker.prices[coin]?.price, p > 0 else {
            return candles
        }
        last.close = p
        last.high = max(last.high, p)
        last.low = min(last.low, p)
        var out = candles
        out[out.count - 1] = last
        return out
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                let perCandle: Double = 6
                let delta = Double(value.translation.width) / perCandle
                endOffset = min(max(dragStartOffset + delta, 0),
                                Double(max(0, candles.count - 20)))
            }
            .onEnded { _ in dragStartOffset = endOffset }
    }

    private var pinchGesture: some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                visibleCount = min(max(pinchStartCount / Double(scale), 20), 300)
            }
            .onEnded { _ in pinchStartCount = visibleCount }
    }

    private func load() async {
        let fetched = await MarketService.fetchCandles(coin: coin, bar: bar)
        if !fetched.isEmpty { candles = fetched }
        loading = false
    }

    private func loadLoop() async {
        loading = candles.isEmpty
        endOffset = 0
        dragStartOffset = 0
        await load()
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            if Task.isCancelled { return }
            await load()
        }
    }
}

private struct CandleCanvas: View {
    var candles: [Candle]
    var visibleCount: Int
    var endOffset: Int
    var livePrice: Double?
    var avgPrice: Double?
    var stopPrice: Double?

    var body: some View {
        Canvas { context, size in
            guard !candles.isEmpty, size.width > 0, size.height > 0 else { return }
            let end = max(1, candles.count - endOffset)
            let start = max(0, end - visibleCount)
            let slice = Array(candles[start..<end])
            guard !slice.isEmpty else { return }
            let priceH = size.height * 0.82
            let volTop = size.height * 0.85
            let volH = size.height * 0.13
            var lo = slice.map(\.low).min() ?? 0
            var hi = slice.map(\.high).max() ?? 1
            if hi <= lo { hi = lo + 1 }
            let pad = (hi - lo) * 0.06
            lo -= pad; hi += pad
            func y(_ price: Double) -> CGFloat {
                CGFloat(priceH - (price - lo) / (hi - lo) * priceH)
            }
            // 격자 + 가격 라벨
            for i in 0...4 {
                let price = lo + (hi - lo) * Double(i) / 4
                let yy = y(price)
                var line = Path()
                line.move(to: CGPoint(x: 0, y: yy))
                line.addLine(to: CGPoint(x: size.width, y: yy))
                context.stroke(line, with: .color(.white.opacity(0.07)), lineWidth: 0.5)
                context.draw(Text(Fmt.price(price)).font(.system(size: 9)).foregroundColor(.gray),
                             at: CGPoint(x: size.width - 34, y: yy - 6), anchor: .leading)
            }
            let step = size.width / CGFloat(slice.count)
            let bodyW = max(1, step * 0.65)
            let maxVol = slice.map(\.volume).max() ?? 1
            for (i, c) in slice.enumerated() {
                let x = step * CGFloat(i) + step / 2
                let up = c.close >= c.open
                let color: Color = up ? Theme.up : Theme.down
                var wick = Path()
                wick.move(to: CGPoint(x: x, y: y(c.high)))
                wick.addLine(to: CGPoint(x: x, y: y(c.low)))
                context.stroke(wick, with: .color(color), lineWidth: 1)
                let top = y(max(c.open, c.close))
                let bottom = y(min(c.open, c.close))
                let rect = CGRect(x: x - bodyW / 2, y: top,
                                  width: bodyW, height: max(1, bottom - top))
                context.fill(Path(rect), with: .color(color))
                if maxVol > 0 {
                    let vh = CGFloat(c.volume / maxVol) * volH
                    let vrect = CGRect(x: x - bodyW / 2, y: volTop + volH - vh,
                                       width: bodyW, height: vh)
                    context.fill(Path(vrect), with: .color(color.opacity(0.45)))
                }
            }
            func hline(_ price: Double?, _ color: Color, _ label: String) {
                guard let price, price > lo, price < hi else { return }
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y(price)))
                line.addLine(to: CGPoint(x: size.width, y: y(price)))
                context.stroke(line, with: .color(color.opacity(0.8)),
                               style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                context.draw(Text("\(label) \(Fmt.price(price))").font(.system(size: 9).bold())
                    .foregroundColor(color),
                             at: CGPoint(x: 4, y: y(price) - 7), anchor: .leading)
            }
            hline(avgPrice, Theme.teal, "평단")
            hline(stopPrice, .orange, "손절")
            hline(livePrice, .white.opacity(0.6), "현재")
        }
    }
}
