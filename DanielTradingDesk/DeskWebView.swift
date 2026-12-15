import SwiftUI
import WebKit

/// 데스크 웹 화면을 여는 WKWebView 모델.
/// 기본 데이터 스토어를 사용하므로 로그인 쿠키가 앱 재실행 후에도 유지된다.
final class DeskWebModel: ObservableObject {
    @Published var canGoBack: Bool = false
    @Published var isLoading: Bool = false

    let homeURL = URL(string: "https://muse.ai")!

    private(set) lazy var webView: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.allowsBackForwardNavigationGestures = true
        webView.backgroundColor = .black
        webView.isOpaque = false
        webView.scrollView.backgroundColor = .black
        return webView
    }()

    func loadHomeIfNeeded() {
        if webView.url == nil {
            if let saved = UserDefaults.standard.string(forKey: "deskURL"),
               let url = URL(string: saved) {
                webView.load(URLRequest(url: url))
            } else {
                webView.load(URLRequest(url: homeURL))
            }
        }
    }

    func openHome() {
        webView.load(URLRequest(url: homeURL))
    }

    func goBack() {
        if webView.canGoBack {
            webView.goBack()
        }
    }

    func reload() {
        webView.reload()
    }
}

struct DeskWebView: UIViewRepresentable {
    @ObservedObject var model: DeskWebModel

    func makeCoordinator() -> Coordinator {
        Coordinator(model: model)
    }

    func makeUIView(context: Context) -> WKWebView {
        model.webView.navigationDelegate = context.coordinator
        model.loadHomeIfNeeded()
        return model.webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private let model: DeskWebModel

        init(model: DeskWebModel) {
            self.model = model
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.model.isLoading = true
                self.model.canGoBack = webView.canGoBack
            }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            DispatchQueue.main.async {
                self.model.isLoading = false
                self.model.canGoBack = webView.canGoBack
            }
            if let url = webView.url, url.absoluteString.contains("smc-jadongmaemae-baegteseuteu") {
                UserDefaults.standard.set(url.absoluteString, forKey: "deskURL")
            }
            let js = """
            (function(){
              if(location.href.includes('smc-jadongmaemae-baegteseuteu'))return;
              var tries=0;
              var timer=setInterval(function(){
                tries++;
                var els=[].slice.call(document.querySelectorAll('a,button,[role=button],div,span'));
                var card=els.find(function(e){var t=(e.textContent||'').trim();return t.startsWith('Daniel')&&t.includes('공간');});
                if(card){card.click();clearInterval(timer);return;}
                var nav=els.find(function(e){var a=(e.getAttribute&& (e.getAttribute('aria-label')||''));var t=(e.textContent||'').trim();return a.includes('공간')||a.includes('Space')||t==='공간'||t==='Spaces';});
                if(nav)nav.click();
                if(tries>80)clearInterval(timer);
              },500);
            })();
            """
            webView.evaluateJavaScript(js, completionHandler: nil)
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            DispatchQueue.main.async {
                self.model.isLoading = false
                self.model.canGoBack = webView.canGoBack
            }
        }
    }
}
