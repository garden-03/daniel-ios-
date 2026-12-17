import Foundation

/// 가벼운 뉴스 수집 (코인니스 + 글로벌 + 매크로 RSS)
enum NewsService {
    private static let feeds: [(source: String, url: String, category: String)] = [
        ("코인니스", "https://coinness.com/rss", "코인니스"),
        ("Cointelegraph", "https://cointelegraph.com/rss", "글로벌"),
        ("Decrypt", "https://decrypt.co/feed", "글로벌"),
        ("The Block", "https://www.theblock.co/rss.xml", "글로벌"),
        ("CNBC", "https://www.cnbc.com/id/100003114/device/rss/rss.html", "매크로"),
        ("Bloomberg", "https://feeds.bloomberg.com/markets/news.rss", "매크로"),
        ("Federal Reserve", "https://www.federalreserve.gov/feeds/press_all.xml", "매크로"),
    ]

    static func fetchAll() async -> [NewsItem] {
        await withTaskGroup(of: [NewsItem].self) { group in
            for feed in feeds {
                group.addTask { await fetch(feed) }
            }
            var all: [NewsItem] = []
            for await items in group { all.append(contentsOf: items) }
            return all
        }
    }

    private static func fetch(_ feed: (source: String, url: String, category: String)) async -> [NewsItem] {
        guard let url = URL(string: feed.url) else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return [] }
        let parser = RSSParser(source: feed.source, category: feed.category)
        let xml = XMLParser(data: data)
        xml.delegate = parser
        if xml.parse(), !parser.items.isEmpty {
            return Array(parser.items.prefix(20))
        }
        if feed.source == "코인니스" {
            return [NewsItem(title: "코인니스 실시간 속보 보기", source: "코인니스",
                             category: "코인니스", link: "https://coinness.com",
                             date: "", sentiment: 0)]
        }
        return []
    }

    static func sentiment(_ title: String) -> Int {
        let lower = title.lowercased()
        let bad = ["hack", "ban", "crash", "lawsuit", "charges", "war", "collapse",
                   "해킹", "금지", "폭락", "소송"]
        let good = ["etf", "approval", "record high", "surge", "승인", "신고가", "급등", "상장"]
        if bad.contains(where: { lower.contains($0) }) { return -1 }
        if good.contains(where: { lower.contains($0) }) { return 1 }
        return 0
    }
}

private final class RSSParser: NSObject, XMLParserDelegate {
    var items: [NewsItem] = []
    private let source: String
    private let category: String
    private var title = "", link = "", date = "", element = ""
    private var inItem = false

    init(source: String, category: String) {
        self.source = source
        self.category = category
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        element = elementName
        if elementName == "item" || elementName == "entry" {
            inItem = true; title = ""; link = ""; date = ""
        }
        if inItem, elementName == "link", let href = attributeDict["href"], link.isEmpty {
            link = href
        }
    }
    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inItem else { return }
        switch element {
        case "title": title += string
        case "link": link += string
        case "pubDate", "updated", "published": date += string
        default: break
        }
    }
    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let s = String(data: CDATABlock, encoding: .utf8) {
            self.parser(parser, foundCharacters: s)
        }
    }
    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "item" || elementName == "entry" {
            inItem = false
            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty {
                items.append(NewsItem(
                    title: t, source: source, category: category,
                    link: link.trimmingCharacters(in: .whitespacesAndNewlines),
                    date: String(date.prefix(25)),
                    sentiment: NewsService.sentiment(t)))
            }
        }
        element = ""
    }
}
