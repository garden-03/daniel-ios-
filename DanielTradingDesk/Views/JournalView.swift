import SwiftUI

struct JournalView: View {
    @EnvironmentObject var store: AppStore
    @State private var filter: MajorCoin? = nil

    var body: some View {
        let live = store.live
        let entries = live.journal.filter { filter == nil || $0.coin == filter }
        let closed = entries.filter { !$0.isOpen }
        let wins = closed.filter { $0.pnl > 0 }.count

        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AppHeader(title: "매매 일지")
                StaleBanner(account: live)

                Card {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()),
                                        GridItem(.flexible())], spacing: 10) {
                        Metric(label: "실현 PnL", value: Fmt.signedMoney(live.realizedPnl),
                               color: Theme.pnl(live.realizedPnl))
                        Metric(label: "종료 / 승 / 패",
                               value: "\(closed.count) / \(wins) / \(closed.count - wins)")
                        Metric(label: "승률",
                               value: closed.isEmpty ? "-"
                                   : Fmt.pct(Double(wins) / Double(closed.count) * 100, signed: false))
                        Metric(label: "누적 수수료", value: Fmt.money(live.feesPaid))
                        Metric(label: "미실현 PnL", value: Fmt.signedMoney(live.unrealizedPnl),
                               color: Theme.pnl(live.unrealizedPnl))
                        Metric(label: "자산", value: Fmt.money(live.equity))
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterChip("전체", nil)
                        ForEach(MajorCoin.allCases) { coin in
                            filterChip(coin.rawValue, coin)
                        }
                    }
                }

                if entries.isEmpty {
                    Text("매매 기록이 없습니다").font(.subheadline).foregroundColor(.gray)
                        .padding(.vertical, 30)
                        .frame(maxWidth: .infinity)
                } else {
                    ForEach(grouped(entries), id: \.day) { group in
                        HStack {
                            Text(group.day).font(.subheadline.bold()).foregroundColor(.white)
                            Spacer()
                            let dayPnl = group.entries.filter { !$0.isOpen }
                                .map(\.pnl).reduce(0, +)
                            if group.entries.contains(where: { !$0.isOpen }) {
                                Text(Fmt.signedMoney(dayPnl)).font(.caption.bold())
                                    .foregroundColor(Theme.pnl(dayPnl))
                            }
                        }
                        ForEach(group.entries) { entry in
                            JournalRow(entry: entry,
                                       livePnl: entry.isOpen ? live.unrealizedPnl : nil,
                                       liveRoe: entry.isOpen ? live.position?.roePct : nil)
                        }
                    }
                }
            }
            .padding(14)
        }
        .background(Color.black)
        .refreshable { await store.refresh() }
    }

    private func filterChip(_ label: String, _ coin: MajorCoin?) -> some View {
        Button { filter = coin } label: {
            Text(label).font(.caption.bold())
                .padding(.horizontal, 12).padding(.vertical, 7)
                .background(filter == coin ? Theme.teal : Color.white.opacity(0.08))
                .foregroundColor(filter == coin ? .black : .white)
                .cornerRadius(9)
        }
    }

    private func grouped(_ entries: [JournalEntry]) -> [(day: String, entries: [JournalEntry])] {
        var order: [String] = []
        var map: [String: [JournalEntry]] = [:]
        for e in entries {
            if map[e.dateKey] == nil { order.append(e.dateKey) }
            map[e.dateKey, default: []].append(e)
        }
        return order.map { (day: $0.isEmpty ? "날짜 없음" : $0, entries: map[$0] ?? []) }
    }
}
