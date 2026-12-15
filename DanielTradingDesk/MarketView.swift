import SwiftUI

struct MarketView: View {
    @State private var coins: [CoinPrice] = []
    @State private var errorText: String? = nil
    @State private var updatedAt: Date? = nil
    @State private var isLoading: Bool = false

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if coins.isEmpty && isLoading {
                    ProgressView("시세 불러오는 중")
                        .foregroundColor(.gray)
                } else if coins.isEmpty, let errorText {
                    VStack(spacing: 12) {
                        Text("시세를 못 가져왔어")
                            .foregroundColor(.white)
                        Text(errorText)
                            .font(.caption)
                            .foregroundColor(.gray)
                            .multilineTextAlignment(.center)
                        Button("다시 시도") {
                            Task { await load() }
                        }
                    }
                    .padding()
                } else {
                    List {
                        Section {
                            ForEach(coins) { coin in
                                HStack {
                                    Text(coin.symbol)
                                        .font(.headline)
                                        .foregroundColor(.white)
                                    Spacer()
                                    VStack(alignment: .trailing, spacing: 2) {
                                        Text(formatPrice(coin.price))
                                            .foregroundColor(.white)
                                            .monospacedDigit()
                                        Text(String(format: "%+.2f%%", coin.change24hPct))
                                            .font(.caption)
                                            .foregroundColor(coin.change24hPct >= 0 ? .green : .red)
                                            .monospacedDigit()
                                    }
                                }
                                .listRowBackground(Color.black)
                            }
                        } header: {
                            Text(headerText)
                                .foregroundColor(.gray)
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .background(Color.black)
                    .refreshable {
                        await load()
                    }
                }
            }
            .navigationTitle("메이저 시세")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await load() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
            .task {
                await load()
            }
        }
    }

    private var headerText: String {
        if let updatedAt {
            let formatter = DateFormatter()
            formatter.dateFormat = "HH:mm:ss"
            return "OKX 무기한 선물 · \(formatter.string(from: updatedAt)) 갱신"
        }
        return "OKX 무기한 선물"
    }

    private func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            coins = try await MarketService.fetchMajors()
            updatedAt = Date()
            errorText = nil
        } catch {
            errorText = error.localizedDescription
        }
    }

    private func formatPrice(_ price: Double) -> String {
        if price >= 100 {
            return String(format: "%.2f", price)
        } else if price >= 1 {
            return String(format: "%.4f", price)
        } else {
            return String(format: "%.6f", price)
        }
    }
}
