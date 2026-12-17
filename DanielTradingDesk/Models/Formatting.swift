import Foundation
import SwiftUI

enum Theme {
    static let teal = Color(red: 0.1, green: 0.85, blue: 0.75)
    static let card = Color.white.opacity(0.05)
    static let up = Color.green
    static let down = Color.red
    static func pnl(_ v: Double) -> Color { v >= 0 ? up : down }
}

enum Fmt {
    static func money(_ v: Double) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        return "$" + (f.string(from: NSNumber(value: v)) ?? String(format: "%.2f", v))
    }
    static func signedMoney(_ v: Double) -> String {
        (v >= 0 ? "+" : "-") + money(abs(v))
    }
    static func price(_ v: Double) -> String {
        if v >= 100 { return String(format: "%.2f", v) }
        if v >= 1 { return String(format: "%.4f", v) }
        if v > 0 { return String(format: "%.6f", v) }
        return "-"
    }
    static func qty(_ v: Double) -> String {
        v >= 100 ? String(format: "%.0f", v) : String(format: "%.4g", v)
    }
    static func pct(_ v: Double, signed: Bool = true) -> String {
        signed ? String(format: "%+.2f%%", v) : String(format: "%.2f%%", v)
    }

    static var kst: TimeZone { TimeZone(identifier: "Asia/Seoul") ?? .current }

    static func dayKey(_ ts: Double) -> String {
        guard ts > 0 else { return "" }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = kst
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: Date(timeIntervalSince1970: ts > 1e12 ? ts / 1000 : ts))
    }
    static func dateTime(_ ts: Double) -> String {
        guard ts > 0 else { return "-" }
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm"
        f.timeZone = kst
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: Date(timeIntervalSince1970: ts > 1e12 ? ts / 1000 : ts))
    }
    static func time(_ ts: Double) -> String {
        guard ts > 0 else { return "-" }
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        f.timeZone = kst
        f.locale = Locale(identifier: "en_US_POSIX")
        return f.string(from: Date(timeIntervalSince1970: ts > 1e12 ? ts / 1000 : ts))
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
}
