import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            DeskView()
                .tabItem {
                    Label("데스크", systemImage: "chart.line.uptrend.xyaxis")
                }

            MarketView()
                .tabItem {
                    Label("시세", systemImage: "list.bullet.rectangle")
                }

            SettingsView()
                .tabItem {
                    Label("설정", systemImage: "gearshape")
                }
        }
        .tint(.green)
        .background(Color.black)
    }
}

struct DeskView: View {
    @StateObject private var webModel = DeskWebModel()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                dashboardHeader
                Divider().overlay(Color.white.opacity(0.15))
                DeskWebView(model: webModel)
            }
            .background(Color.black)
            .navigationTitle("Daniel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        webModel.goBack()
                    } label: {
                        Image(systemName: "chevron.left")
                    }
                    .disabled(!webModel.canGoBack)

                    Button {
                        webModel.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }

                    Button {
                        webModel.openHome()
                    } label: {
                        Image(systemName: "house")
                    }
                }
            }
        }
    }

    private var dashboardHeader: some View {
        HStack(spacing: 12) {
            Image("Avatar")
                .resizable()
                .scaledToFill()
                .frame(width: 52, height: 52)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.2), lineWidth: 1))

            VStack(alignment: .leading, spacing: 4) {
                Text("Daniel")
                    .font(.headline)
                    .foregroundColor(.white)
                Text("자산 · 포지션 · 미실현 PnL은 아래 데스크에서 실시간으로 확인해")
                    .font(.caption)
                    .foregroundColor(.gray)
                    .lineLimit(2)
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text("가상 머니")
                    .font(.caption2)
                    .foregroundColor(.green)
                Text("매분 평가")
                    .font(.caption2)
                    .foregroundColor(.gray)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.black)
    }
}
