import Foundation
import WidgetKit

/// 앱 전체 상태. 웹 엔진 기록을 주기적으로 읽고, 가격은 실시간으로 얹는다.
/// 앱에서는 어떤 주문도 하지 않는다 (기록 전용).
@MainActor
final class AppStore: ObservableObject {
    @Published private(set) var account = AccountState()
    let ticker = LiveTickerService()
    private var started = false
    private var lastServerNow: Double = 0

    /// 실시간 가격이 반영된 표시용 계좌
    var live: AccountState {
        guard let pos = account.position else { return account }
        return account.applyingLivePrice(ticker.prices[pos.coin]?.price)
    }

    func price(_ coin: MajorCoin) -> CoinPrice? { ticker.prices[coin] }

    func start() {
        guard !started else { return }
        started = true
        ticker.start()
        Task { await pollLoop() }
    }

    func refresh() async {
        guard let fetched = await AccountService.fetch() else { return }
        // 같은 숫자를 다시 대입하면 화면 전체가 다시 그려진다
        if fetched != account {
            lastServerNow = fetched.serverNow
            account = fetched
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func pollLoop() async {
        while !Task.isCancelled {
            await refresh()
            try? await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }
}
