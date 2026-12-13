
struct DeviceProbe: UIViewRepresentable {
    class Receiver: NSObject, WKScriptMessageHandler {
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let text = message.body as? String else {return}
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("probe.txt")
            let old = (try? String(contentsOf:url,encoding:.utf8)) ?? ""
            try? (old + text + "\n").write(to:url,atomically:true,encoding:.utf8)
            print(text)
        }
    }
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController.add(Receiver(),name:"probe")
        let web = WKWebView(frame:.zero,configuration:cfg)
        let root = Bundle.main.bundleURL
        web.loadFileURL(root.appendingPathComponent("probe.html"),allowingReadAccessTo:root)
        return web
    }
    func updateUIView(_ view: WKWebView,context: Context) {}
}
