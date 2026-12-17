import Foundation

/// 웹 엔진이 승인 없이 발행하는 계좌 기록을 읽는다. 앱은 읽기만 한다.
enum AccountService {
    static let blobURL = "https://superjsonblob.com/api/jsonBlob/3dacdec1-4e8f-43d5-8707-9fb61d9636e3"
    static let fallbackURL = "https://raw.githubusercontent.com/garden-03/daniel-ios-/main/state.json"

    static func fetch() async -> AccountState? {
        if let st = await fetch(urlString: blobURL) { return st }
        return await fetch(urlString: fallbackURL)
    }

    private static func fetch(urlString: String) async -> AccountState? {
        guard let url = URL(string: urlString) else { return nil }
        var req = URLRequest(url: url)
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.timeoutInterval = 6
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        guard let (data, response) = try? await URLSession.shared.data(for: req),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return parse(obj)
    }

    static func parse(_ obj: Any) -> AccountState? {
        guard var root = obj as? [String: Any] else { return nil }
        if let account = root["account"] as? [String: Any] {
            for (k, v) in account where root[k] == nil { root[k] = v }
        }
        var st = AccountState()
        st.equity = num(root, ["equity", "totalEquity", "cashBalance"]) ?? TradingSettings.seed
        st.available = num(root, ["availableBalance", "available"]) ?? st.equity
        st.usedMargin = num(root, ["usedMargin"]) ?? 0
        st.unrealizedPnl = num(root, ["unrealizedPnl"]) ?? 0
        st.realizedPnl = num(root, ["realizedPnl"]) ?? 0
        st.dailyPnl = num(root, ["dailyPnl"]) ?? 0
        st.feesPaid = num(root, ["feesPaid", "fees"]) ?? 0
        st.fundingPnl = num(root, ["fundingPnl"]) ?? 0
        st.initialEquity = TradingSettings.hasStoredSeed
            ? TradingSettings.seed
            : (num(root, ["initialEquity", "seedUsd"]) ?? TradingSettings.seed)
        st.peakEquity = num(root, ["peakEquity"]) ?? max(st.equity, st.initialEquity)
        st.closedCount = Int(num(root, ["closedCount"]) ?? 0)
        st.winRatePct = num(root, ["winRatePct"]) ?? 0
        st.cumulativeReturnPct = num(root, ["cumulativeReturnPct"])
            ?? (st.initialEquity > 0 ? (st.equity / st.initialEquity - 1) * 100 : 0)
        if TradingSettings.hasStoredSeed, st.initialEquity > 0 {
            st.cumulativeReturnPct = (st.equity / st.initialEquity - 1) * 100
        }
        st.currentDrawdownPct = num(root, ["currentDrawdownPct"]) ?? 0
        st.maxDrawdownPct = num(root, ["maxDrawdownPct"]) ?? 0
        st.nextEntryMargin = num(root, ["nextEntryMarginUsd"]) ?? st.equity
        st.serverNow = num(root, ["serverNow"]) ?? 0
        if let lev = root["leverageByAsset"] as? [String: Any] {
            for coin in MajorCoin.allCases {
                if let v = lev[coin.rawValue] as? NSNumber {
                    st.leverageByAsset[coin.rawValue] = v.intValue
                }
            }
        }
        if let pos = root["position"] as? [String: Any] {
            st.position = parsePosition(pos, fallbackPnl: st.unrealizedPnl)
            if let p = st.position {
                st.unrealizedPnl = p.unrealizedPnl
                if st.usedMargin == 0 { st.usedMargin = p.margin }
            }
        }
        st.fills = (root["fills"] as? [Any] ?? [])
            .compactMap { $0 as? [String: Any] }
            .filter { ($0["voided"] as? Bool) != true }
            .map(parseFill)
            .sorted { $0.ts > $1.ts }
        var decisionRows = root["decisions"] as? [Any] ?? []
        if decisionRows.isEmpty,
           let dd = root["danielDecision"] as? [String: Any],
           let recent = dd["recent"] as? [Any] {
            decisionRows = recent
        }
        st.decisions = decisionRows.compactMap { item -> DecisionRecord? in
            guard let d = item as? [String: Any] else { return nil }
            let reason = str(d, ["decisionReason", "reason"]) ?? ""
            return DecisionRecord(
                id: Int(num(d, ["positionId", "id"]) ?? 0),
                coin: str(d, ["asset", "symbol", "coin"]) ?? "",
                direction: str(d, ["direction", "side"]) ?? "",
                score: Int(num(d, ["score"]) ?? 0),
                reason: reason,
                ts: num(d, ["decidedAt", "createdAt", "ts"]) ?? 0)
        }
        st.comments = (root["comments"] as? [Any] ?? []).prefix(10).compactMap {
            ($0 as? [String: Any]).flatMap { str($0, ["text", "comment", "message"]) }
        }
        st.synced = true
        return st
    }

    private static func parsePosition(_ pos: [String: Any], fallbackPnl: Double) -> Position? {
        let raw = str(pos, ["asset", "coin", "symbol", "instId"]) ?? ""
        guard let coin = MajorCoin.from(raw) else { return nil }
        let dir = (str(pos, ["direction", "side"]) ?? "").lowercased()
        var p = Position(coin: coin, isLong: !(dir.contains("short") || dir.contains("sell")))
        p.leverage = num(pos, ["leverage", "lev"]) ?? Double(TradingSettings.leverage(coin))
        p.quantity = num(pos, ["quantity", "qty", "size", "amount"]) ?? 0
        p.avgPrice = num(pos, ["avgEntryPrice", "averageEntryPrice", "entryPrice", "avgPrice"]) ?? 0
        p.markPrice = num(pos, ["markPrice", "lastPrice", "currentPrice"]) ?? 0
        p.margin = num(pos, ["margin", "usedMargin"]) ?? 0
        p.notional = num(pos, ["notional", "notionalAmount", "positionValue"]) ?? (p.quantity * p.avgPrice)
        p.unrealizedPnl = num(pos, ["unrealizedPnl", "pnl", "upnl"]) ?? fallbackPnl
        p.roePct = num(pos, ["netRoePct", "roePct", "roe"])
            ?? (p.margin > 0 ? p.unrealizedPnl / p.margin * 100 : 0)
        p.stopPrice = num(pos, ["stopPrice", "stopLossPrice", "stop", "trailingStopPrice"]) ?? 0
        p.breakevenPrice = num(pos, ["breakevenPrice"]) ?? 0
        p.liquidationPrice = num(pos, ["liquidationPrice", "liqPrice"]) ?? 0
        p.openedAt = num(pos, ["openedAt", "entryTs", "createdAt"]) ?? 0
        if p.openedAt > 1e12 { p.openedAt /= 1000 }
        return p
    }

    private static func parseFill(_ d: [String: Any]) -> Fill {
        let raw = (str(d, ["asset", "symbol", "coin"]) ?? "")
            .replacingOccurrences(of: "-USDT-SWAP", with: "")
            .replacingOccurrences(of: "USDT", with: "").uppercased()
        let dir = (str(d, ["direction", "side", "action"]) ?? "").lowercased()
        var ts = num(d, ["ts", "timestamp", "createdAt", "filledAt"]) ?? 0
        if ts > 1e12 { ts /= 1000 }
        return Fill(
            id: Int(num(d, ["id"]) ?? 0),
            ts: ts,
            coin: MajorCoin(rawValue: raw),
            symbolRaw: raw,
            isLong: !(dir.contains("short") || dir.contains("sell")),
            isExit: (str(d, ["kind", "type"]) ?? "").lowercased() == "exit",
            positionId: Int(num(d, ["positionId"]) ?? 0),
            price: num(d, ["price", "entryPrice", "exitPrice", "fillPrice"]) ?? 0,
            quantity: num(d, ["quantity", "qty", "size", "amount"]) ?? 0,
            fee: num(d, ["fee", "fees"]) ?? 0,
            realizedPnl: num(d, ["realizedPnl", "pnl"]) ?? 0,
            reason: Fmt.reasonLabel(str(d, ["reason", "note"]) ?? ""))
    }

    private static func num(_ d: [String: Any], _ keys: [String]) -> Double? {
        for k in keys {
            if let v = d[k] as? NSNumber { return v.doubleValue }
            if let v = d[k] as? String, let n = Double(v) { return n }
        }
        return nil
    }
    private static func str(_ d: [String: Any], _ keys: [String]) -> String? {
        for k in keys {
            if let v = d[k] as? String, !v.isEmpty { return v }
        }
        return nil
    }
}
