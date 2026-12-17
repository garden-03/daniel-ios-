import SwiftUI

struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(Theme.card)
            .cornerRadius(14)
    }
}

struct Metric: View {
    var label: String
    var value: String
    var color: Color = .white
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption2).foregroundColor(.gray)
            Text(value).font(.subheadline.bold()).foregroundColor(color)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 연동이 오래됐으면 관망으로 속이지 않고 먼저 알린다
struct StaleBanner: View {
    var account: AccountState
    var body: some View {
        if account.isStale {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                Text("연동 지연 · 마지막 숫자 (\(account.syncAgeText))")
                    .font(.caption.bold())
                Spacer()
            }
            .foregroundColor(.orange)
            .padding(10)
            .background(Color.orange.opacity(0.12))
            .cornerRadius(10)
        }
    }
}

struct AppHeader: View {
    @EnvironmentObject var store: AppStore
    var title: String

    var body: some View {
        let live = store.live
        HStack(spacing: 10) {
            AvatarView(size: 40)
            VStack(alignment: .leading, spacing: 1) {
                Text("Daniel").font(.headline).foregroundColor(.white)
                Text(statusText(live)).font(.caption2)
                    .foregroundColor(live.isStale ? .orange : .gray)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 1) {
                Text(Fmt.money(live.equity)).font(.subheadline.bold()).foregroundColor(.white)
                Text(Fmt.signedMoney(live.unrealizedPnl))
                    .font(.caption2.bold()).foregroundColor(Theme.pnl(live.unrealizedPnl))
            }
        }
    }

    private func statusText(_ live: AccountState) -> String {
        if live.isStale { return "연동 지연 · \(live.syncAgeText)" }
        if let pos = live.position {
            return "\(pos.coin.rawValue) \(pos.directionLabel) \(Int(pos.leverage))배 보유 중"
        }
        return "기록용 · 웹 엔진 자동매매 중"
    }
}

struct PositionCard: View {
    var account: AccountState

    var body: some View {
        Card {
            if let pos = account.position {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("\(pos.coin.rawValue) \(pos.directionLabel)")
                            .font(.headline)
                            .foregroundColor(pos.isLong ? Theme.up : Theme.down)
                        Text("\(Int(pos.leverage))배").font(.caption.bold())
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Color.white.opacity(0.1)).cornerRadius(5)
                            .foregroundColor(.white)
                        Spacer()
                        Text(Fmt.pct(pos.roePct)).font(.headline)
                            .foregroundColor(Theme.pnl(pos.roePct))
                    }
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()),
                                        GridItem(.flexible())], spacing: 8) {
                        Metric(label: "미실현 PnL", value: Fmt.signedMoney(pos.unrealizedPnl),
                               color: Theme.pnl(pos.unrealizedPnl))
                        Metric(label: "평단가", value: Fmt.price(pos.avgPrice))
                        Metric(label: "현재가", value: Fmt.price(pos.markPrice))
                        Metric(label: "수량", value: Fmt.qty(pos.quantity))
                        Metric(label: "증거금", value: Fmt.money(pos.margin))
                        Metric(label: "명목금액", value: Fmt.money(pos.notional))
                        if pos.stopPrice > 0 {
                            Metric(label: "손절가", value: Fmt.price(pos.stopPrice))
                        }
                        if pos.breakevenPrice > 0 {
                            Metric(label: "본전가", value: Fmt.price(pos.breakevenPrice))
                        }
                        if pos.liquidationPrice > 0 {
                            Metric(label: "청산가", value: Fmt.price(pos.liquidationPrice))
                        }
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: account.isStale ? "exclamationmark.triangle" : "moon.zzz")
                        .foregroundColor(account.isStale ? .orange : .gray)
                    Text(account.isStale ? "연동 지연이라 포지션을 확정할 수 없습니다"
                                         : "포지션 없음 · 관망 중")
                        .font(.subheadline).foregroundColor(.gray)
                    Spacer()
                }
            }
        }
    }
}

struct JournalRow: View {
    var entry: JournalEntry
    var livePnl: Double? = nil
    var liveRoe: Double? = nil

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(entry.symbolRaw).font(.subheadline.bold()).foregroundColor(.white)
                    Text(entry.directionLabel).font(.caption.bold())
                        .foregroundColor(entry.isLong ? Theme.up : Theme.down)
                    if entry.leverage > 0 {
                        Text("\(entry.leverage)배").font(.caption2).foregroundColor(.gray)
                    }
                    if entry.isOpen {
                        Text("보유 중").font(.caption2.bold()).foregroundColor(Theme.teal)
                    }
                    Spacer()
                    if entry.isOpen, let livePnl {
                        Text(Fmt.signedMoney(livePnl)).font(.subheadline.bold())
                            .foregroundColor(Theme.pnl(livePnl))
                    } else if !entry.isOpen {
                        Text(Fmt.signedMoney(entry.pnl)).font(.subheadline.bold())
                            .foregroundColor(Theme.pnl(entry.pnl))
                    }
                }
                if let e = entry.entry {
                    row("진입", "\(Fmt.dateTime(e.ts)) · \(Fmt.price(e.price)) · 수량 \(Fmt.qty(e.quantity))")
                }
                if let x = entry.exit {
                    row("청산", "\(Fmt.dateTime(x.ts)) · \(Fmt.price(x.price))")
                    if !x.reason.isEmpty { row("사유", x.reason) }
                } else if let liveRoe {
                    row("현재 ROE", Fmt.pct(liveRoe))
                }
                row("수수료", Fmt.money(entry.fees))
                if !entry.entryReason.isEmpty, entry.entryReason != "보유 중" {
                    Text(entry.entryReason).font(.caption).foregroundColor(.gray)
                        .lineLimit(3)
                }
            }
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label).font(.caption2).foregroundColor(.gray)
                .frame(width: 52, alignment: .leading)
            Text(value).font(.caption).foregroundColor(.white.opacity(0.85))
            Spacer()
        }
    }
}
