import Foundation

/// OKX 공개 시세 (웹 엔진과 같은 대체 데이터 출처). 읽기 전용.
enum MarketService {
    static func fetchCandles(coin: MajorCoin, bar: String, limit: Int = 300) async -> [Candle] {
        guard let url = URL(string: "https://www.okx.com/api/v5/market/candles?instId=\(coin.instId)&bar=\(bar)&limit=\(limit)") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = obj["data"] as? [[String]] else { return [] }
        // OKX는 최신 캔들이 먼저 온다
        let candles: [Candle] = rows.reversed().enumerated().compactMap { idx, r in
            guard r.count >= 6,
                  let ts = Double(r[0]), let o = Double(r[1]), let h = Double(r[2]),
                  let l = Double(r[3]), let c = Double(r[4]), let v = Double(r[5]) else { return nil }
            return Candle(id: idx, ts: ts / 1000, open: o, high: h, low: l, close: c, volume: v)
        }
        return candles
    }

    static func fetchTickers() async -> [MajorCoin: CoinPrice] {
        guard let url = URL(string: "https://www.okx.com/api/v5/market/tickers?instType=SWAP") else { return [:] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 8
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rows = obj["data"] as? [[String: Any]] else { return [:] }
        var out: [MajorCoin: CoinPrice] = [:]
        for row in rows {
            guard let instId = row["instId"] as? String,
                  let coin = MajorCoin.allCases.first(where: { $0.instId == instId }),
                  let last = Double(row["last"] as? String ?? ""),
                  let open = Double(row["open24h"] as? String ?? ""), open > 0 else { continue }
            out[coin] = CoinPrice(price: last, change24hPct: (last - open) / open * 100)
        }
        return out
    }
}
