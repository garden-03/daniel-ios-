import Foundation

/// OKX 웹소켓 실시간 가격. 화면 갱신은 0.3초 단위로 모아 부드럽게 유지한다.
@MainActor
final class LiveTickerService: ObservableObject {
    @Published private(set) var prices: [MajorCoin: CoinPrice] = [:]
    @Published private(set) var connected = false

    private var task: URLSessionWebSocketTask?
    private var buffer: [MajorCoin: CoinPrice] = [:]
    private var lastFlush = Date.distantPast
    private var lastMessage = Date.distantPast
    private var running = false

    func start() {
        guard !running else { return }
        running = true
        Task { await restFallbackLoop() }
        connect()
    }

    private func connect() {
        guard let url = URL(string: "wss://ws.okx.com:8443/ws/v5/public") else { return }
        let ws = URLSession.shared.webSocketTask(with: url)
        task = ws
        ws.resume()
        let args = MajorCoin.allCases.map { "{\"channel\":\"tickers\",\"instId\":\"\($0.instId)\"}" }
            .joined(separator: ",")
        ws.send(.string("{\"op\":\"subscribe\",\"args\":[\(args)]}")) { _ in }
        Task { await receiveLoop(ws) }
        Task { await pingLoop(ws) }
    }

    private func receiveLoop(_ ws: URLSessionWebSocketTask) async {
        while running, task === ws {
            do {
                let message = try await ws.receive()
                lastMessage = Date()
                if !connected { connected = true }
                if case .string(let text) = message { handle(text) }
            } catch {
                if connected { connected = false }
                break
            }
        }
        guard running, task === ws else { return }
        try? await Task.sleep(nanoseconds: 2_000_000_000)
        if running { connect() }
    }

    private func pingLoop(_ ws: URLSessionWebSocketTask) async {
        while running, task === ws {
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard task === ws else { return }
            ws.send(.string("ping")) { _ in }
        }
    }

    /// 웹소켓이 조용하면 REST로 가격을 이어받는다
    private func restFallbackLoop() async {
        while running {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard Date().timeIntervalSince(lastMessage) > 4 else { continue }
            let fetched = await MarketService.fetchTickers()
            if !fetched.isEmpty { publish(fetched) }
        }
    }

    private func handle(_ text: String) {
        guard let data = text.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = obj["data"] as? [[String: Any]] else { return }
        for row in rows {
            guard let instId = row["instId"] as? String,
                  let coin = MajorCoin.allCases.first(where: { $0.instId == instId }),
                  let last = Double(row["last"] as? String ?? ""),
                  let open = Double(row["open24h"] as? String ?? ""), open > 0 else { continue }
            buffer[coin] = CoinPrice(price: last, change24hPct: (last - open) / open * 100)
        }
        let now = Date()
        if now.timeIntervalSince(lastFlush) >= 0.3, !buffer.isEmpty {
            lastFlush = now
            publish(buffer)
            buffer.removeAll()
        }
    }

    private func publish(_ new: [MajorCoin: CoinPrice]) {
        var merged = prices
        var changed = false
        for (coin, value) in new where merged[coin] != value {
            merged[coin] = value
            changed = true
        }
        if changed { prices = merged }
    }
}
