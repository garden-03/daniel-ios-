import SwiftUI

struct NewsView: View {
    @EnvironmentObject var store: AppStore
    @State private var items: [NewsItem] = []
    @State private var loading = true
    @State private var filter = "전체"

    private var filtered: [NewsItem] {
        filter == "전체" ? items : items.filter { $0.category == filter }
    }

    var body: some View {
        let live = store.live
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                AppHeader(title: "뉴스")
                StaleBanner(account: live)

                if !live.decisions.isEmpty || !live.comments.isEmpty {
                    Text("다니엘 기록").font(.headline).foregroundColor(.white)
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(live.decisions.prefix(8)) { d in
                                HStack(alignment: .top, spacing: 8) {
                                    AvatarView(size: 28)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text([d.coin, d.direction,
                                              d.score > 0 ? "\(d.score)점" : ""]
                                            .filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.caption.bold()).foregroundColor(.white)
                                        if !d.reason.isEmpty {
                                            Text(d.reason).font(.caption).foregroundColor(.gray)
                                                .lineLimit(3)
                                        }
                                        if d.ts > 0 {
                                            Text(Fmt.dateTime(d.ts)).font(.caption2)
                                                .foregroundColor(.gray)
                                        }
                                    }
                                    Spacer()
                                }
                            }
                            ForEach(live.comments.prefix(5), id: \.self) { comment in
                                Text(comment).font(.caption).foregroundColor(.gray)
                            }
                        }
                    }
                }

                Text("뉴스").font(.headline).foregroundColor(.white)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(["전체", "코인니스", "글로벌", "매크로"], id: \.self) { c in
                            Button { filter = c } label: {
                                Text(c).font(.caption.bold())
                                    .padding(.horizontal, 12).padding(.vertical, 7)
                                    .background(filter == c ? Theme.teal : Color.white.opacity(0.08))
                                    .foregroundColor(filter == c ? .black : .white)
                                    .cornerRadius(9)
                            }
                        }
                    }
                }

                if loading && items.isEmpty {
                    ProgressView("뉴스 불러오는 중").foregroundColor(.gray)
                        .frame(maxWidth: .infinity).padding(.vertical, 30)
                } else if filtered.isEmpty {
                    Text("뉴스 데이터 없음 · 당겨서 새로고침해 주세요")
                        .font(.subheadline).foregroundColor(.gray)
                } else {
                    ForEach(filtered) { item in
                        Card {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(item.source).font(.caption2.bold())
                                        .foregroundColor(Theme.teal)
                                    Text(item.category).font(.caption2).foregroundColor(.gray)
                                    if item.sentiment < 0 {
                                        Text("부정").font(.caption2.bold()).foregroundColor(.red)
                                    } else if item.sentiment > 0 {
                                        Text("긍정").font(.caption2.bold()).foregroundColor(.green)
                                    }
                                    Spacer()
                                }
                                if let url = URL(string: item.link), !item.link.isEmpty {
                                    Link(item.title, destination: url)
                                        .font(.subheadline).foregroundColor(.white)
                                } else {
                                    Text(item.title).font(.subheadline).foregroundColor(.white)
                                }
                            }
                        }
                    }
                }
            }
            .padding(14)
        }
        .background(Color.black)
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        loading = items.isEmpty
        let fetched = await NewsService.fetchAll()
        if !fetched.isEmpty { items = fetched }
        loading = false
    }
}
