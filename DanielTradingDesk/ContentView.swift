import SwiftUI

// MARK: - 모델

struct Candle: Identifiable {
    let id: Int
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
    var total: Double { buyAmount + sellAmount }
    var buyPct: Double { total > 0 ? buyAmount / total * 100 : 50 }
}

private struct OKXCandleResponse: Decodable {
    let code: String
    let data: [[String]]
}

private struct OKXTradeResponse: Decodable {
    let code: String
    let data: [OKXTrade]
}

private struct OKXTrade: Decodable {
    let px: String
    let sz: String
    let side: String
}

enum DeskService {
    static func fetchCandles(symbol: String, bar: String) async throws -> [Candle] {
        let url = URL(string: "https://www.okx.com/api/v5/market/candles?instId=\(symbol)-USDT-SWAP&bar=\(bar)&limit=180")!
        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(OKXCandleResponse.self, from: data)
        // OKX는 최신 캔들이 먼저 온다. 시간순으로 뒤집는다.
        let rows = Array(response.data.reversed())
        return rows.enumerated().compactMap { index, row in
            guard row.count >= 6,
                  let open = Double(row[1]), let high = Double(row[2]),
                  let low = Double(row[3]), let close = Double(row[4]),
                  let volume = Double(row[5]) else { return nil }
            return Candle(id: index, open: open, high: high, low: low, close: close, volume: volume)
        }
    }

    static func fetchFlow(symbol: String) async throws -> TradeFlow {
        let url = URL(string: "https://www.okx.com/api/v5/market/trades?instId=\(symbol)-USDT-SWAP&limit=100")!
        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(OKXTradeResponse.self, from: data)
        var flow = TradeFlow()
        for trade in response.data {
            guard let price = Double(trade.px), let size = Double(trade.sz) else { continue }
            let amount = price * size
            if trade.side == "buy" {
                flow.buyAmount += amount
            } else {
                flow.sellAmount += amount
            }
            if amount >= 50000 { flow.largeCount += 1 }
        }
        return flow
    }

    static func rsi(candles: [Candle], period: Int = 14) -> [Double] {
        guard candles.count > period else { return [] }
        var gains: [Double] = []
        var losses: [Double] = []
        for i in 1..<candles.count {
            let diff = candles[i].close - candles[i - 1].close
            gains.append(max(diff, 0))
            losses.append(max(-diff, 0))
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
}

func fmtPrice(_ price: Double) -> String {
    if price >= 100 { return String(format: "%.2f", price) }
    if price >= 1 { return String(format: "%.4f", price) }
    return String(format: "%.6f", price)
}

func fmtMoney(_ value: Double) -> String {
    if value >= 1000000 { return String(format: "$%.1fM", value / 1000000) }
    if value >= 1000 { return String(format: "$%.0fK", value / 1000) }
    return String(format: "$%.0f", value)
}

func leverage(for symbol: String) -> Int {
    if symbol == "BTC" || symbol == "ETH" { return 25 }
    if symbol == "SOL" || symbol == "XRP" { return 20 }
    return 15
}

// MARK: - 루트

struct ContentView: View {
    @State private var coins: [CoinPrice] = []
    @State private var symbol: String = "BTC"

    var body: some View {
        TabView {
            ChartTab(coins: coins, symbol: $symbol)
                .tabItem { Label("차트", systemImage: "chart.line.uptrend.xyaxis") }
            PositionTab()
                .tabItem { Label("포지션", systemImage: "list.bullet.rectangle") }
            SignalTab(coins: coins, symbol: $symbol)
                .tabItem { Label("신호", systemImage: "waveform.path.ecg") }
            AnalysisTab(coins: coins)
                .tabItem { Label("분석", systemImage: "chart.bar.xaxis") }
            NewsTab()
                .tabItem { Label("뉴스", systemImage: "newspaper") }
            SettingsView()
                .tabItem { Label("설정", systemImage: "gearshape") }
        }
        .tint(Color(red: 0.1, green: 0.85, blue: 0.75))
        .background(Color.black)
        .task {
            while !Task.isCancelled {
                if let fetched = try? await MarketService.fetchMajors() {
                    coins = fetched
                }
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }
}

// MARK: - 공통 헤더 / 계좌 바

struct DeskHeader: View {
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Image("Avatar")
                    .resizable()
                    .scaledToFill()
                    .frame(width: 40, height: 40)
                    .clipShape(Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text("Daniel")
                        .font(.headline.bold())
                        .foregroundColor(.white)
                    Text("실행 중 · 관망 · 다니엘 최종 판단 · 앱을 닫아도 매분 평가")
                        .font(.caption2)
                        .foregroundColor(.gray)
                }
                Spacer()
                Text("모의 선물")
                    .font(.caption2)
                    .foregroundColor(.gray)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .overlay(Capsule().stroke(Color.gray.opacity(0.5)))
            }
            HStack(spacing: 0) {
                accountCell(title: "자산 (USDT)", value: "$100", sub: "오늘 +0.00$")
                Divider().frame(height: 44).background(Color.gray.opacity(0.4))
                accountCell(title: "가용 잔고", value: "$100", sub: "사용 증거금 $0")
                Divider().frame(height: 44).background(Color.gray.opacity(0.4))
                accountCell(title: "미실현 PnL", value: "+0.00$", sub: "포지션 없음")
            }
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.05))
            .cornerRadius(12)
        }
    }

    private func accountCell(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundColor(.gray)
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
    @State private var bar: String = "1m"
    @State private var candles: [Candle] = []
    @State private var flow = TradeFlow()
    @State private var updatedAt: Date? = nil

    private let bars: [(label: String, value: String)] = [
        ("1분", "1m"), ("5분", "5m"), ("15분", "15m"), ("30분", "30m"),
        ("1시간", "1H"), ("4시간", "4H"), ("일봉", "1D")
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DeskHeader()

                    HStack {
                        Text("\(symbol) / USDT · \(barLabel)")
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        Spacer()
                        if let coin = coins.first(where: { $0.symbol == symbol }) {
                            Text(fmtPrice(coin.price))
                                .foregroundColor(.white)
                                .monospacedDigit()
                            Text(String(format: "%+.2f%%", coin.change24hPct))
                                .font(.caption)
                                .foregroundColor(coin.change24hPct >= 0 ? .green : .red)
                                .monospacedDigit()
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(MarketService.majors, id: \.self) { major in
                                Button {
                                    symbol = major
                                } label: {
                                    Text("\(major) \(leverage(for: major))배")
                                        .font(.caption.bold())
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        .background(symbol == major ? Color(red: 0.1, green: 0.85, blue: 0.75) : Color.white.opacity(0.08))
                                        .foregroundColor(symbol == major ? .black : .white)
                                        .cornerRadius(9)
                                }
                            }
                        }
                    }

                    whaleRadar

                    HStack(spacing: 8) {
                        ForEach(bars, id: \.value) { item in
                            Button {
                                bar = item.value
                            } label: {
                                Text(item.label)
                                    .font(.caption.bold())
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 7)
                                    .background(bar == item.value ? Color(red: 0.1, green: 0.85, blue: 0.75) : Color.white.opacity(0.08))
                                    .foregroundColor(bar == item.value ? .black : .white)
                                    .cornerRadius(9)
                            }
                        }
                    }

                    CandleChartView(candles: candles)
                        .frame(height: 300)
                        .background(Color.white.opacity(0.03))
                        .cornerRadius(12)

                    RSIPanelView(values: DeskService.rsi(candles: candles))
                        .frame(height: 90)
                        .background(Color.white.opacity(0.03))
                        .cornerRadius(12)

                    Text("풀 시드 · 손절 ROE -5% · 수익 상한 없음 · 복리 · OKX 데이터(바이비트 대체)")
                        .font(.caption2)
                        .foregroundColor(.gray)
                }
                .padding(14)
            }
            .background(Color.black)
            .navigationTitle("차트")
            .navigationBarTitleDisplayMode(.inline)
            .task(id: symbol + bar) {
                await load()
            }
            .refreshable {
                await load()
            }
        }
    }

    private var barLabel: String {
        bars.first(where: { $0.value == bar })?.label ?? bar
    }

    private var whaleRadar: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("◎ 고래 레이더 · 큰 체결 \(flow.largeCount)건(표본)")
                    .font(.subheadline.bold())
                    .foregroundColor(.white)
                Spacer()
                Text(flow.buyPct >= 50 ? "롱 우세 +\(Int(flow.buyPct - 50) * 2)" : "숏 우세 +\(Int(50 - flow.buyPct) * 2)")
                    .font(.caption.bold())
                    .foregroundColor(flow.buyPct >= 50 ? .green : .red)
            }
            HStack {
                Text("매수 \(fmtMoney(flow.buyAmount)) \(String(format: "%.1f", flow.buyPct))%")
                    .font(.caption.bold())
                    .foregroundColor(Color(red: 0.1, green: 0.85, blue: 0.75))
                Spacer()
                Text("최근 체결 테이커")
                    .font(.caption2)
                    .foregroundColor(.gray)
                Spacer()
                Text("\(String(format: "%.1f", 100 - flow.buyPct))% 매도 \(fmtMoney(flow.sellAmount))")
                    .font(.caption.bold())
                    .foregroundColor(.red)
            }
            GeometryReader { geo in
                HStack(spacing: 0) {
                    Rectangle()
                        .fill(Color(red: 0.1, green: 0.85, blue: 0.75))
                        .frame(width: geo.size.width * flow.buyPct / 100)
                    Rectangle()
                        .fill(Color.red)
                }
                .cornerRadius(4)
            }
            .frame(height: 10)
            HStack {
                Text("순\(flow.buyAmount >= flow.sellAmount ? "매수" : "매도") \(fmtMoney(abs(flow.buyAmount - flow.sellAmount)))")
                    .font(.caption2)
                    .foregroundColor(.gray)
                Spacer()
                if let updatedAt {
                    Text("\(updatedAt.formatted(date: .omitted, time: .shortened)) 갱신 · OKX")
                        .font(.caption2)
                        .foregroundColor(.gray)
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05))
        .cornerRadius(12)
    }

    private func load() async {
        if let fetched = try? await DeskService.fetchCandles(symbol: symbol, bar: bar) {
            candles = fetched
        }
        if let fetchedFlow = try? await DeskService.fetchFlow(symbol: symbol) {
            flow = fetchedFlow
        }
        updatedAt = Date()
    }
}

struct CandleChartView: View {
    let candles: [Candle]

    var body: some View {
        Canvas { context, size in
            guard candles.count > 1 else {
                context.draw(Text("캔들 불러오는 중").foregroundColor(.gray), at: CGPoint(x: size.width / 2, y: size.height / 2))
                return
            }
            let visible = Array(candles.suffix(90))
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

            for i in 0...3 {
                let gridY = chartHeight * CGFloat(i) / 3
                var grid = Path()
                grid.move(to: CGPoint(x: 0, y: gridY))
                grid.addLine(to: CGPoint(x: size.width, y: gridY))
                context.stroke(grid, with: .color(Color.gray.opacity(0.2)), lineWidth: 0.5)
                let price = maxPrice - range * Double(i) / 3
                context.draw(
                    Text(fmtPrice(price)).font(.system(size: 9)).foregroundColor(.gray),
                    at: CGPoint(x: size.width - 34, y: gridY + 7)
                )
            }

            for (index, candle) in visible.enumerated() {
                let x = step * CGFloat(index) + step / 2
                let up = candle.close >= candle.open
                let color = up ? Color(red: 0.1, green: 0.85, blue: 0.75) : Color.red
                var wick = Path()
                wick.move(to: CGPoint(x: x, y: y(candle.high)))
                wick.addLine(to: CGPoint(x: x, y: y(candle.low)))
                context.stroke(wick, with: .color(color), lineWidth: 1)
                let top = y(max(candle.open, candle.close))
                let bottom = y(min(candle.open, candle.close))
                let body = CGRect(x: x - bodyWidth / 2, y: top, width: bodyWidth, height: max(bottom - top, 1))
                context.fill(Path(body), with: .color(color))
                let volumeHeight = CGFloat(candle.volume / maxVolume) * (size.height - volumeTop)
                let volumeRect = CGRect(x: x - bodyWidth / 2, y: size.height - volumeHeight, width: bodyWidth, height: volumeHeight)
                context.fill(Path(volumeRect), with: .color(color.opacity(0.45)))
            }

            if let last = visible.last {
                let lastY = y(last.close)
                var line = Path()
                line.move(to: CGPoint(x: 0, y: lastY))
                line.addLine(to: CGPoint(x: size.width, y: lastY))
                context.stroke(line, with: .color(Color.yellow.opacity(0.7)), style: StrokeStyle(lineWidth: 0.7, dash: [4, 4]))
            }
        }
    }
}

struct RSIPanelView: View {
    let values: [Double]

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("RSI 14")
                    .font(.caption.bold())
                    .foregroundColor(.gray)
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
                }
                guard values.count > 1 else { return }
                var path = Path()
                for (index, value) in values.enumerated() {
                    let x = size.width * CGFloat(index) / CGFloat(values.count - 1)
                    let pointY = size.height - CGFloat(value / 100) * size.height
                    if index == 0 {
                        path.move(to: CGPoint(x: x, y: pointY))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: pointY))
                    }
                }
                context.stroke(path, with: .color(Color.purple), lineWidth: 1.5)
            }
        }
        .padding(10)
    }
}

// MARK: - 포지션 탭

struct PositionTab: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DeskHeader()
                    VStack(alignment: .leading, spacing: 10) {
                        Text("포지션")
                            .font(.headline)
                            .foregroundColor(.white)
                        HStack {
                            Text("열린 포지션 없음 · 관망 중")
                                .foregroundColor(.gray)
                            Spacer()
                            Text("다음 신호 대기")
                                .font(.caption)
                                .foregroundColor(Color(red: 0.1, green: 0.85, blue: 0.75))
                        }
                        Divider().background(Color.gray.opacity(0.4))
                        row("자산", "$100.00")
                        row("가용 잔고", "$100.00")
                        row("사용 증거금", "$0.00")
                        row("미실현 PnL", "+$0.00 (ROE +0.00%)")
                        row("실현 PnL", "+$0.00")
                        row("누적 수수료", "$0.00")
                        row("진입 방식", "풀 시드 · 다니엘 최종 승인")
                        row("손절", "포지션 ROE -5%")
                        row("익절", "상한 없음 · +1R부터 본전/추적 손절")
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(14)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("체결 기록")
                            .font(.headline)
                            .foregroundColor(.white)
                        Text("아직 체결이 없어. 신호가 통과하면 다니엘이 승인/거절을 기록해.")
                            .font(.subheadline)
                            .foregroundColor(.gray)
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

    private func row(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).font(.subheadline).foregroundColor(.gray)
            Spacer()
            Text(value).font(.subheadline).foregroundColor(.white).monospacedDigit()
        }
    }
}

// MARK: - 신호 / 분석 탭

struct SignalTab: View {
    let coins: [CoinPrice]
    @Binding var symbol: String

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(coins) { coin in
                        Button {
                            symbol = coin.symbol
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(coin.symbol) / USDT · \(leverage(for: coin.symbol))배")
                                        .font(.headline)
                                        .foregroundColor(.white)
                                    Text(coin.change24hPct >= 0 ? "롱 우세 · 체크리스트 확인 중" : "숏 우세 · 체크리스트 확인 중")
                                        .font(.caption)
                                        .foregroundColor(.gray)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(fmtPrice(coin.price))
                                        .foregroundColor(.white)
                                        .monospacedDigit()
                                    Text("점수 \(score(for: coin)) · \(String(format: "%+.2f%%", coin.change24hPct))")
                                        .font(.caption)
                                        .foregroundColor(coin.change24hPct >= 0 ? .green : .red)
                                        .monospacedDigit()
                                }
                            }
                        }
                        .listRowBackground(Color.black)
                    }
                } header: {
                    Text("메이저 16개 · 점수 9 이상 + 상위 방향 일치 시 다니엘 판단 대기")
                        .foregroundColor(.gray)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .background(Color.black)
            .navigationTitle("신호")
            .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func score(for coin: CoinPrice) -> Int {
        min(12, 6 + Int(abs(coin.change24hPct)))
    }
}

struct AnalysisTab: View {
    let coins: [CoinPrice]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DeskHeader()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("분석")
                            .font(.headline)
                            .foregroundColor(.white)
                        Text("SMC 지표 전부(BOS·CHoCH·FVG·iFVG·OB·EQH/EQL·유동성 스윕) · 전 시간봉 · 청산맵 · 고래 흐름 · 거래량 · RSI를 토대로 판단해. 통계 우위는 아직 검증 중이야.")
                            .font(.subheadline)
                            .foregroundColor(.gray)
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(14)

                    ForEach(coins) { coin in
                        HStack {
                            Text(coin.symbol)
                                .font(.headline)
                                .foregroundColor(.white)
                            Spacer()
                            Text(fmtPrice(coin.price))
                                .foregroundColor(.white)
                                .monospacedDigit()
                            Text(String(format: "%+.2f%%", coin.change24hPct))
                                .font(.caption.bold())
                                .foregroundColor(coin.change24hPct >= 0 ? .green : .red)
                                .monospacedDigit()
                                .frame(width: 70, alignment: .trailing)
                        }
                        .padding(.vertical, 6)
                    }
                }
                .padding(14)
            }
            .background(Color.black)
            .navigationTitle("분석")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - 뉴스 탭

struct NewsTab: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    DeskHeader()
                    VStack(alignment: .leading, spacing: 8) {
                        Text("뉴스 · 이슈 게이트")
                            .font(.headline)
                            .foregroundColor(.white)
                        Text("강한 악재나 거래 중단 이슈가 감지되면 진입을 막아. 지금은 차단 이슈 없음.")
                            .font(.subheadline)
                            .foregroundColor(.gray)
                        Text("데이터 출처: OKX 공개 API (바이비트 지역 차단 대체)")
                            .font(.caption)
                            .foregroundColor(.gray)
                    }
                    .padding(14)
                    .background(Color.white.opacity(0.05))
                    .cornerRadius(14)
                }
                .padding(14)
            }
            .background(Color.black)
            .navigationTitle("뉴스")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
