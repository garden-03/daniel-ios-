import SwiftUI

struct CalendarView: View {
    @EnvironmentObject var store: AppStore
    @State private var monthOffset = 0
    @State private var selectedDay: String = Fmt.dayKey(Date().timeIntervalSince1970)

    var body: some View {
        let live = store.live
        let daily = live.dailyPnlByDay
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AppHeader(title: "PnL 달력")
                StaleBanner(account: live)

                Card {
                    VStack(spacing: 10) {
                        HStack {
                            Button { monthOffset -= 1 } label: {
                                Image(systemName: "chevron.left").foregroundColor(.white)
                            }
                            Spacer()
                            Text(monthTitle).font(.headline).foregroundColor(.white)
                            Spacer()
                            Button { monthOffset += 1 } label: {
                                Image(systemName: "chevron.right").foregroundColor(.white)
                            }
                            .disabled(monthOffset >= 0)
                            .opacity(monthOffset >= 0 ? 0.3 : 1)
                        }
                        HStack(spacing: 12) {
                            Text("이번 달 \(Fmt.signedMoney(monthTotal(daily)))")
                                .foregroundColor(Theme.pnl(monthTotal(daily)))
                            Text("거래한 날 \(monthDays(daily))일").foregroundColor(.gray)
                        }
                        .font(.caption.bold())

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 7),
                                  spacing: 6) {
                            ForEach(["일", "월", "화", "수", "목", "금", "토"], id: \.self) { d in
                                Text(d).font(.caption2).foregroundColor(.gray)
                            }
                            ForEach(cells, id: \.id) { cell in
                                dayCell(cell, pnl: cell.key.flatMap { daily[$0] })
                            }
                        }
                    }
                }

                Text("\(selectedDay) 기록").font(.headline).foregroundColor(.white)
                let dayEntries = live.journal.filter { $0.dateKey == selectedDay }
                if dayEntries.isEmpty {
                    Text("이 날 청산 기록이 없습니다").font(.subheadline).foregroundColor(.gray)
                } else {
                    if let pnl = daily[selectedDay] {
                        Text("날짜 손익 \(Fmt.signedMoney(pnl))")
                            .font(.subheadline.bold()).foregroundColor(Theme.pnl(pnl))
                    }
                    ForEach(dayEntries) { entry in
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

    private struct Cell: Identifiable {
        var id: Int
        var day: Int?
        var key: String?
    }

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = Fmt.kst
        return cal
    }
    private var monthDate: Date {
        calendar.date(byAdding: .month, value: monthOffset,
                      to: calendar.startOfDay(for: Date())) ?? Date()
    }
    private var monthTitle: String {
        let f = DateFormatter()
        f.dateFormat = "yyyy년 M월"
        f.timeZone = Fmt.kst
        return f.string(from: monthDate)
    }
    private var cells: [Cell] {
        let cal = calendar
        guard let range = cal.range(of: .day, in: .month, for: monthDate),
              let first = cal.date(from: cal.dateComponents([.year, .month], from: monthDate))
        else { return [] }
        let lead = cal.component(.weekday, from: first) - 1
        var out: [Cell] = (0..<lead).map { Cell(id: -$0 - 1, day: nil, key: nil) }
        for day in range {
            if let date = cal.date(byAdding: .day, value: day - 1, to: first) {
                out.append(Cell(id: day, day: day,
                                key: Fmt.dayKey(date.timeIntervalSince1970)))
            }
        }
        return out
    }
    private func monthTotal(_ daily: [String: Double]) -> Double {
        let prefix = String(Fmt.dayKey(monthDate.timeIntervalSince1970).prefix(7))
        return daily.filter { $0.key.hasPrefix(prefix) }.values.reduce(0, +)
    }
    private func monthDays(_ daily: [String: Double]) -> Int {
        let prefix = String(Fmt.dayKey(monthDate.timeIntervalSince1970).prefix(7))
        return daily.keys.filter { $0.hasPrefix(prefix) }.count
    }

    @ViewBuilder
    private func dayCell(_ cell: Cell, pnl: Double?) -> some View {
        if let day = cell.day, let key = cell.key {
            Button { selectedDay = key } label: {
                VStack(spacing: 2) {
                    Text("\(day)").font(.caption.bold())
                        .foregroundColor(selectedDay == key ? .black : .white)
                    if let pnl {
                        Text(compact(pnl)).font(.system(size: 8).bold())
                            .foregroundColor(selectedDay == key ? .black : Theme.pnl(pnl))
                            .lineLimit(1).minimumScaleFactor(0.6)
                    } else {
                        Text(" ").font(.system(size: 8))
                    }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 6)
                .background(selectedDay == key ? Theme.teal
                            : (pnl.map { Theme.pnl($0).opacity(0.14) } ?? Color.white.opacity(0.04)))
                .cornerRadius(8)
            }
        } else {
            Color.clear.frame(height: 36)
        }
    }

    private func compact(_ v: Double) -> String {
        if abs(v) >= 1000 { return String(format: "%+.0fK", v / 1000) }
        return String(format: "%+.0f", v)
    }
}
