import SwiftUI

@main
struct DanielTradingDeskApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(store.ticker)
                .preferredColorScheme(.dark)
                .task { store.start() }
        }
    }
}
