import SwiftUI

/// 기록 전용 앱 셸. 선택한 탭 하나만 그려서 부드럽게 유지한다.
struct ContentView: View {
    @State private var tab: Tab = .home

    enum Tab: String, CaseIterable {
        case home = "홈"
        case chart = "차트"
        case calendar = "달력"
        case journal = "일지"
        case news = "뉴스"
        case settings = "설정"

        var icon: String {
            switch self {
            case .home: return "house.fill"
            case .chart: return "chart.line.uptrend.xyaxis"
            case .calendar: return "calendar"
            case .journal: return "book.fill"
            case .news: return "newspaper.fill"
            case .settings: return "gearshape.fill"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch tab {
                case .home: HomeView()
                case .chart: ChartView()
                case .calendar: CalendarView()
                case .journal: JournalView()
                case .news: NewsView()
                case .settings: SettingsView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Divider().background(Color.white.opacity(0.12))
            HStack(spacing: 0) {
                ForEach(Tab.allCases, id: \.self) { item in
                    Button { tab = item } label: {
                        VStack(spacing: 3) {
                            Image(systemName: item.icon).font(.system(size: 18))
                            Text(item.rawValue).font(.caption2.bold())
                        }
                        .foregroundColor(tab == item ? Theme.teal : .gray)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                    }
                }
            }
            .background(Color.black)
        }
        .background(Color.black)
    }
}
