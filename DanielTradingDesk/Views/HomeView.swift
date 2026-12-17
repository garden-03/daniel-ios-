import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var ticker: LiveTickerService

    var body: some View {
        let live = store.live
        let journal = live.journal
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AppHeader(title: "홈")
                StaleBanner(account: live)

                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("자산").font(.caption).foregroundColor(.gray)
                        Text(Fmt.money(live.equity))
                            .font(.system(size: 32, weight: .bold)).foregroundColor(.white)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        HStack(spacing: 12) {
                            Text("누적 \(Fmt.signedMoney(live.equity - live.initialEquity)) (\(Fmt.pct(live.cumulativeReturnPct)))")
                                .foregroundColor(Theme.pnl(live.cumulativeReturnPct))
                            Text("오늘 \(Fmt.signedMoney(live.dailyPnl))")
                                .foregroundColor(Theme.pnl(live.dailyPnl))
                        }
                        .font(.caption.bold())
                    }
                }

                PositionCard(account: live)

                Card {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()),
                                        GridItem(.flexible())], spacing: 10) {
                        Metric(label: "미실현 PnL", value: Fmt.signedMoney(live.unrealizedPnl),
                               color: Theme.pnl(live.unrealizedPnl))
                        Metric(label: "실현 PnL", value: Fmt.signedMoney(live.realizedPnl),
                               color: Theme.pnl(live.realizedPnl))
                        Metric(label: "가용 잔고", value: Fmt.money(live.available))
                        Metric(label: "사용 증거금", value: Fmt.money(live.usedMargin))
                        Metric(label: "누적 수수료", value: Fmt.money(live.feesPaid))
                        Metric(label: "승률", value: "\(live.closedCount)건 · \(Fmt.pct(live.winRatePct, signed: false))")
                        Metric(label: "최고 자산", value: Fmt.money(live.peakEquity))
                        Metric(label: "현재 낙폭", value: Fmt.pct(-live.currentDrawdownPct))
                        Metric(label: "시드", value: Fmt.money(live.initialEquity))
                    }
                }

                Card {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("대장 코인 실시간").font(.subheadline.bold()).foregroundColor(.white)
                        ForEach(MajorCoin.allCases) { coin in
                            HStack {
                                Text(coin.rawValue).font(.subheadline.bold()).foregroundColor(.white)
                                    .frame(width: 52, alignment: .leading)
                                if let p = ticker.prices[coin] {
                                    Text(Fmt.price(p.price)).font(.subheadline).foregroundColor(.white)
                                    Spacer()
                                    Text(Fmt.pct(p.change24hPct)).font(.caption.bold())
                                        .foregroundColor(Theme.pnl(p.change24hPct))
                                } else {
                                    Text("불러오는 중").font(.caption).foregroundColor(.gray)
                                    Spacer()
                                }
                            }
                        }
                        Text(ticker.connected ? "실시간 연결됨 · OKX 시세" : "실시간 연결 대기 · OKX 시세")
                            .font(.caption2).foregroundColor(.gray)
                    }
                }

                if !journal.isEmpty {
                    Text("최근 매매").font(.headline).foregroundColor(.white)
                    ForEach(Array(journal.prefix(3))) { entry in
                        JournalRow(entry: entry,
                                   livePnl: entry.isOpen ? live.unrealizedPnl : nil,
                                   liveRoe: entry.isOpen ? live.position?.roePct : nil)
                    }
                }
            }
            .padding(14)
        }
        .background(Color.black)
        .refreshable { await store.refresh() }
    }
}
