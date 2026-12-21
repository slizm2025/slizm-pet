import AppKit
import WebKit

// All input stays in AppKit. The scene receives only pose names, flags and pointer coordinates.
@MainActor
final class StudioView: NSView, WKNavigationDelegate {
    private let web: WKWebView
    private(set) var ready = false
    var onReady: (() -> Void)?
    private var retries = 0
    private var loadedSkin: PetSkin?
    private class Bridge: NSObject, WKScriptMessageHandler {
        weak var owner: StudioView?
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let owner, message.frameInfo.isMainFrame, let result = message.body as? String,
                  message.frameInfo.request.url?.deletingPathExtension().lastPathComponent == owner.sceneName else { return }
            owner.ready = result == "ready"
            owner.web.isHidden = !owner.ready
            if !owner.ready { NSLog("SlizmPet 3D: %@", result) }
            owner.onReady?()
        }
    }

    override init(frame: NSRect) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let bridge = Bridge()
        config.userContentController.add(bridge, name: "slizmpet")
        web = WKWebView(frame: NSRect(origin: .zero, size: frame.size), configuration: config)
        super.init(frame: frame)
        bridge.owner = self
        web.navigationDelegate = self
        web.isHidden = true
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .clear
        web.autoresizingMask = [.width,.height]
        addSubview(web)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private var sceneName: String { loadedSkin == .fortune ? "Fortune" : "SlizmPet" }

    func loadScene(_ skin: PetSkin) {
        if loadedSkin == skin && ready { return }
        if loadedSkin != skin { retries = 0 }
        loadedSkin = skin
        ready = false
        web.isHidden = true
        guard let url = Bundle.main.url(forResource: sceneName, withExtension: "html") else { return }
        web.loadFileURL(url, allowingReadAccessTo: url)
    }

    func send(_ options: [String: Any]) {
        web.callAsyncJavaScript("window.pet.update(options)", arguments: ["options":options], in: nil, in: .page) { result in
            if case .failure(let error) = result { NSLog("SlizmPet scene update: %@", error.localizedDescription) }
        }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        web.isHidden = true
        if retries < 2, let loadedSkin { retries += 1; loadScene(loadedSkin) }
        onReady?()
    }
}
