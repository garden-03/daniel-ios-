import SwiftUI
struct ContentView: View {
    @StateObject private var model = DeskWebModel()
    var body: some View {
        DeskWebView(model: model)
            .ignoresSafeArea()
            .background(Color.black)
    }
}
