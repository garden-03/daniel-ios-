import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            DeskView()
                .tabItem { Label("데스크", systemImage: "chart.line.uptrend.xyaxis") }
            MarketView()
                .tabItem { Label("시세", systemImage: "list.bullet.rectangle") }
            SettingsView()
                .tabItem { Label("설정", systemImage: "gearshape") }
        }
        .tint(.green)
        .background(Color.black)
    }
}

struct DeskView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        Image("Avatar")
                            .resizable().scaledToFill()
                            .frame(width: 56, height: 56)
                            .clipShape(Circle())
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Daniel").font(.title2.bold()).foregroundColor(.white)
                            Text("다니엘 최종 판단 · 풀 시드 · 손절 -5% · 복리")
                                .font(.caption).foregroundColor(.gray)
                        }
                        Spacer()
                        Text("가상 머니").font(.caption).foregroundColor(.green)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("트레이딩 데스크").font(.headline).foregroundColor(.white)
                        Text("메이저 16개 · 전 시간봉 · SMC 지표 전부 · 청산맵 · 고래 흐름")
                            .font(.subheadline).foregroundColor(.gray)
                        Text("신호가 뜨면 다니엘이 최종 승인/거절해. 수익 상한 없이 추적 손절로만 보호해.")
                            .font(.subheadline).foregroundColor(.gray)
                    }
                    .padding()
                    .background(Color.white.opacity(0.06))
                    .cornerRadius(16)
                    MarketView()
                        .frame(minHeight: 520)
                }
                .padding()
            }
            .background(Color.black)
            .navigationTitle("Daniel")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
