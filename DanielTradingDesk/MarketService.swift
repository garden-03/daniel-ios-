import Foundation

struct CoinPrice: Identifiable {
    let symbol: String
    let price: Double
    let change24hPct: Double

    var id: String { symbol }
}

private struct OKXTickerResponse: Decodable {
    let code: String
    let data: [OKXTicker]
}

private struct OKXTicker: Decodable {
    let instId: String
    let last: String
    let open24h: String
}

/// OKX 공개 API로 메이저 코인 무기한 선물 시세를 가져온다.
/// 로그인이나 API 키 없이 동작한다. 데스크 본체와 같은 데이터 출처(OKX 대체)다.
enum MarketService {
    static let majors = [
        "BTC", "ETH", "SOL", "XRP", "DOGE", "ADA", "LINK", "AVAX",
        "LTC", "DOT", "NEAR", "UNI", "ATOM", "ARB", "OP", "SUI"
    ]

    static func fetchMajors() async throws -> [CoinPrice] {
        let url = URL(string: "https://www.okx.com/api/v5/market/tickers?instType=SWAP")!
        let (data, _) = try await URLSession.shared.data(from: url)
        let response = try JSONDecoder().decode(OKXTickerResponse.self, from: data)

        var bySymbol: [String: CoinPrice] = [:]
        for ticker in response.data {
            // instId 예: "BTC-USDT-SWAP"
            let parts = ticker.instId.split(separator: "-")
            guard parts.count == 3, parts[1] == "USDT", parts[2] == "SWAP" else { continue }
            let symbol = String(parts[0])
            guard majors.contains(symbol) else { continue }
            guard let price = Double(ticker.last), let open = Double(ticker.open24h), open > 0 else { continue }
            let change = (price - open) / open * 100
            bySymbol[symbol] = CoinPrice(symbol: symbol, price: price, change24hPct: change)
        }

        return majors.compactMap { bySymbol[$0] }
    }
}
