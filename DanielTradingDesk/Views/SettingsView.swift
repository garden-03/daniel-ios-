import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: AppStore
    @AppStorage(TradingSettings.seedKey) private var seed: Double = TradingSettings.defaultSeed
    @State private var seedText: String = ""
    @State private var savedNote = ""

    var body: some View {
        let live = store.live
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AppHeader(title: "설정")
                StaleBanner(account: live)

                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("시드 · 레버리지").font(.headline).foregroundColor(.white)
                        Text("앱 표시 기준입니다. 웹 엔진 자동매매 설정은 웹 설정에서 바꿉니다.")
                            .font(.caption).foregroundColor(.gray)
                        HStack(spacing: 8) {
                            TextField("시드 금액", text: $seedText)
                                .keyboardType(.decimalPad)
                                .textFieldStyle(.roundedBorder)
                                .foregroundColor(.black)
                            Button("저장") { saveSeed() }
                                .font(.subheadline.bold())
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(Theme.teal).foregroundColor(.black)
                                .cornerRadius(9)
                        }
                        if !savedNote.isEmpty {
                            Text(savedNote).font(.caption).foregroundColor(Theme.teal)
                        }
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())],
                                  spacing: 8) {
                            Metric(label: "현재 시드", value: Fmt.money(seed))
                            Metric(label: "손절 -5% 금액", value: Fmt.money(seed * 0.05))
                            Metric(label: "+1R 금액", value: Fmt.money(seed * 0.05))
                            Metric(label: "서버 자산", value: Fmt.money(live.equity))
                        }
                        Divider().background(Color.white.opacity(0.15))
                        ForEach(MajorCoin.allCases) { coin in
                            LeverageRow(coin: coin,
                                        serverLeverage: live.leverageByAsset[coin.rawValue])
                        }
                        Button("기본값으로 복원") { resetDefaults() }
                            .font(.caption.bold()).foregroundColor(.orange)
                    }
                }

                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("역할").font(.headline).foregroundColor(.white)
                        Text("웹 엔진이 자동매매하고, 이 앱은 차트·실시간 금액·PnL·달력·매매 일지를 보여주는 기록용입니다. 앱에서는 주문하지 않습니다.")
                            .font(.caption).foregroundColor(.gray)
                        Text("대상 대장 4개 BTC·ETH·SOL·XRP · 시세 OKX")
                            .font(.caption).foregroundColor(.gray)
                        Text("연동 상태 \(live.isStale ? "지연" : "정상") · \(live.syncAgeText)")
                            .font(.caption).foregroundColor(live.isStale ? .orange : .gray)
                        Text("버전 2.0").font(.caption2).foregroundColor(.gray)
                    }
                }
            }
            .padding(14)
        }
        .background(Color.black)
        .onAppear {
            if seedText.isEmpty { seedText = String(format: "%.0f", seed) }
        }
        .refreshable { await store.refresh() }
    }

    private func saveSeed() {
        let cleaned = seedText.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
        guard let value = Double(cleaned), value > 0 else {
            savedNote = "숫자를 확인해 주세요"
            return
        }
        seed = value
        savedNote = "시드 \(Fmt.money(value)) 저장됐습니다"
    }

    private func resetDefaults() {
        seed = TradingSettings.defaultSeed
        seedText = String(format: "%.0f", TradingSettings.defaultSeed)
        for coin in MajorCoin.allCases {
            UserDefaults.standard.removeObject(forKey: TradingSettings.leverageKey(coin))
        }
        savedNote = "기본값으로 복원했습니다"
    }
}

private struct LeverageRow: View {
    var coin: MajorCoin
    var serverLeverage: Int?
    @State private var value: Int = 0

    var body: some View {
        HStack {
            Text(coin.rawValue).font(.subheadline.bold()).foregroundColor(.white)
                .frame(width: 52, alignment: .leading)
            if let serverLeverage {
                Text("웹 \(serverLeverage)배").font(.caption2).foregroundColor(.gray)
            }
            Spacer()
            Stepper(value: $value, in: 1...coin.maxLeverage) {
                Text("\(value)배").font(.subheadline.bold()).foregroundColor(.white)
            }
            .labelsHidden()
            Text("\(value)배").font(.subheadline.bold()).foregroundColor(.white)
                .frame(width: 52, alignment: .trailing)
        }
        .onAppear { value = TradingSettings.leverage(coin) }
        .onChange(of: value) { newValue in
            UserDefaults.standard.set(newValue, forKey: TradingSettings.leverageKey(coin))
        }
    }
}
