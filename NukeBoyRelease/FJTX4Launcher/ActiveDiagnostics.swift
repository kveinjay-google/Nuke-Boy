// NUKE BOY original portions only: GPL-2.0-or-later with FBNeo linking exception (Web/legal/FBNeo-Linking-Exception.txt).
import SwiftUI
import WebKit
import CryptoKit

private struct ProbeTrial: Codable {
    var name: String
    var outcome = "pending"
    var started: Date?
    var ended: Date?
    var observations: [String] = []
}

private struct ProbeRun: Codable {
    var id = UUID()
    var build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "?"
    var hardware = DeviceHardware.identifier
    var system = UIDevice.current.systemVersion
    var archive: String?
    var trials: [ProbeTrial]
    var completed = false
}

@MainActor final class ActiveDiagnostics: NSObject, ObservableObject, WKNavigationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
    static let shared = ActiveDiagnostics()
    @Published private(set) var running = false
    @Published private(set) var status = ""
    @Published private(set) var page: WKWebView?
    private var run: ProbeRun?
    private var index = 0
    private var game: GameArchive?
    private var assets: OfflineAssetHandler?
    private var timer: Task<Void,Never>?
    private var sample = ""
    private var idleSetting: Bool?
    private var journal: URL { RuntimeLogs.appURL.deletingLastPathComponent().appendingPathComponent("active-diagnostics.json") }
    private var fixture: URL {journal.deletingLastPathComponent().appendingPathComponent("active-sample.bin")}
    private let decoder = JSONDecoder()
    var needsResume: Bool {
        guard !running, let data=try? Data(contentsOf:journal),
              let old=try? decoder.decode(ProbeRun.self,from:data) else {return false}
        return !old.completed && old.build == Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String
    }

    func cancel() {
        guard running, let count=run?.trials.count else {return}
        for i in 0..<count where ["running","pending"].contains(run!.trials[i].outcome) {
            run?.trials[i].outcome="cancelled";run?.trials[i].ended=Date()
        }
        cleanup();run?.completed=true
        if persist() {status="已停止，现有结果可导出。";running=false}
    }

    func start(_ games:[GameArchive], selected: GameArchive? = nil) {
        guard !running else {return}
        game = selected ?? games.first {$0.profileID=="san11pk"}
        var names = ["WebGL","WASM","游戏 · 默认 JIT","游戏 · 80 MiB JIT","游戏 · 精简 WebGL","游戏 · 精简 WebGL + 80 MiB JIT","游戏 · GDI","JIT replay"]
        #if INTERNAL_DIAGNOSTICS
        if ProcessInfo.processInfo.arguments.contains("--probe-check-errors") {names += ["QA exception","QA timeout","QA termination callback"]}
        #endif
        run = ProbeRun(archive:game?.id,trials:names.map {ProbeTrial(name:$0)})
        sample = ""
        try? FileManager.default.removeItem(at:fixture)
        running = true
        advance()
    }

    func resume(_ games:[GameArchive]) {
        guard !running, let data=try? Data(contentsOf:journal), let old=try? decoder.decode(ProbeRun.self,from:data) else {return}
        run=old
        if old.completed {status=summary();return}
        guard old.build == Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String else {status="上个版本的中断现场已保留";return}
        game=games.first {$0.id==old.archive}
        sample=(try? Data(contentsOf:fixture).base64EncodedString()) ?? ""
        for i in old.trials.indices where old.trials[i].outcome=="running" {
            run?.trials[i].outcome="interrupted"; run?.trials[i].ended=Date()
        }
        running=true
        if persist() {advance()}
    }

    private func persist() -> Bool {
        do {
            let data=try JSONEncoder().encode(run)
            try FileManager.default.createDirectory(at:journal.deletingLastPathComponent(),withIntermediateDirectories:true)
            try data.write(to:journal,options:.atomic)
            return true
        } catch {
            cleanup(); running=false; status="诊断记录保存失败："+error.localizedDescription
            return false
        }
    }

    private func summary() -> String {
        guard let run else {return ""}
        let passed=run.trials.filter {$0.outcome=="pass"}.count
        return "诊断完成，\(passed)/\(run.trials.count) 项通过。可导出全部结果。"
    }
    private func observe(_ detail:String) {
        guard running, run?.trials[index].outcome=="running" else {return}
        var list=run!.trials[index].observations
        let elapsed=Date().timeIntervalSince(run!.trials[index].started ?? Date())
        list.append(String(format:"%.3fs ",elapsed)+String(detail.prefix(500)))
        if list.count>80 {list.remove(at:8)}
        run?.trials[index].observations=list
        _=persist()
    }
    private func cleanup() {
        timer?.cancel();timer=nil
        page?.navigationDelegate=nil
        if let page {
            page.configuration.userContentController.removeAllScriptMessageHandlers()
            page.stopLoading();page.removeFromSuperview()
        }
        page=nil; assets?.invalidate();assets=nil
        if let idleSetting {UIApplication.shared.isIdleTimerDisabled=idleSetting;self.idleSetting=nil}
    }
    private func finish(_ outcome:String,_ detail:String) {
        guard running,run?.trials[index].outcome=="running" else {return}
        observe(detail)
        guard running else {return}
        run?.trials[index].outcome=outcome; run?.trials[index].ended=Date()
        cleanup()
        if persist() {Task { await Task.yield(); self.advance() }}
    }
    private func script(_ name:String) throws -> String {
        guard let file=Bundle.main.url(forResource:name,withExtension:"js",subdirectory:"Web") else {throw CocoaError(.fileNoSuchFile)}
        return try String(contentsOf:file,encoding:.utf8)
    }
    private func advance() {
        guard running, let next=run?.trials.firstIndex(where:{$0.outcome=="pending"}) else {
            if running {run?.completed=true;if persist() {status=summary();running=false}}
            return
        }
        index=next
        let name=run!.trials[index].name
        run?.trials[index].started=Date();run?.trials[index].outcome="running"
        status="\(index+1)/\(run!.trials.count)  \(name)"
        guard persist() else {return}
        if idleSetting == nil {idleSetting=UIApplication.shared.isIdleTimerDisabled}
        UIApplication.shared.isIdleTimerDisabled=true
        let isGame=name.hasPrefix("游戏")
        if isGame && game==nil {finish("skipped","未导入三国志11");return}
        if name=="JIT replay" && sample.isEmpty {finish("skipped","无已成功实例化的采样模块");return}
        do {
            let c=WKWebViewConfiguration()
            c.websiteDataStore = .nonPersistent()
            let bridge=c.userContentController
            func inject(_ s:String) {bridge.addUserScript(WKUserScript(source:s,injectionTime:.atDocumentStart,forMainFrameOnly:true))}
            bridge.add(self,name:"launcher")
            bridge.addScriptMessageHandler(self,contentWorld:.page,name:"probeStep")
            if isGame,let game {
                let handler=try OfflineAssetHandler(game:game,diagnosticReadOnly:true)
                assets=handler;c.setURLSchemeHandler(handler,forURLScheme:OfflineAssetHandler.scheme)
                bridge.addScriptMessageHandler(self,contentWorld:.page,name:"offlineAPI")
                inject(OfflineNetworkGuard.source)
                inject("window.__NukeSan11LeanGL=\(name.contains("精简 WebGL"));window.__NukeSan11GDI=\(name.contains("GDI"));window.__NukeHourQuietTest=true;window.__NukeSan11VideoCompat=true;window.probeBudget=\(name.contains("80") ? 83886080 : 0);")
                inject(try script("active-game"))
            } else {inject(try script("active-probes"))}
            let view=WKWebView(frame:CGRect(x:0,y:0,width:320,height:180),configuration:c)
            page=view;view.navigationDelegate=self
            if let assets {view.load(URLRequest(url:assets.baseURL))}
            else {view.loadHTMLString("<html><body></body></html>",baseURL:nil)}
            let seconds = name=="QA timeout" ? 2 : (isGame ? 90 : 25)
            timer=Task { [weak view] in
                try? await Task.sleep(nanoseconds:UInt64(seconds)*1_000_000_000)
                guard !Task.isCancelled,let view,self.page===view else {return}
                self.finish("timeout","超时 \(seconds)s")
            }
        } catch {finish("error",error.localizedDescription)}
    }
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {
        guard page===webView,assets==nil else {return}
        let name=run!.trials[index].name
        #if INTERNAL_DIAGNOSTICS
        if name=="QA timeout" {return}
        if name=="QA termination callback" {webViewWebContentProcessDidTerminate(webView);return}
        #endif
        webView.callAsyncJavaScript("return await runActiveProbe(stage,sample)",arguments:["stage":name,"sample":sample],in:nil,in:.page) { [weak self,weak webView] result in
            guard let self,let webView,self.page===webView else {return}
            switch result {
            case .success(let value):self.finish("pass",String(describing:value))
            case .failure(let error):self.finish("error",error.localizedDescription)
            }
        }
    }
    func webView(_ view:WKWebView,decidePolicyFor action:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        let target=action.request.url
        let local = assets.map {target == $0.baseURL} ?? (target?.absoluteString == "about:blank")
        decisionHandler(view === page && local ? .allow : .cancel)
    }
    func webViewWebContentProcessDidTerminate(_ view:WKWebView) {
        if page===view {finish("webcontent-terminated","收到 WebKit 退出回调，原因未知")}
    }
    func webView(_ view:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {
        if page===view {finish("navigation-error",error.localizedDescription)}
    }
    func userContentController(_ c:WKUserContentController,didReceive message:WKScriptMessage,replyHandler:@escaping(Any?,String?)->Void) {
        guard let view=message.webView,page===view,message.frameInfo.isMainFrame else {replyHandler(nil,"inactive");return}
        if message.name=="probeStep",let step=message.body as? String {observe(step);replyHandler(running ? true:nil,running ? nil:"journal unavailable");return}
        if message.name=="offlineAPI" {replyHandler(["status":200,"mimeType":"application/json","text":"{}"],nil);return}
        replyHandler(nil,"unknown")
    }
    func userContentController(_ c:WKUserContentController,didReceive message:WKScriptMessage) {
        guard let view=message.webView,page===view,message.frameInfo.isMainFrame,let d=message.body as? [String:Any] else {return}
        if let text=d["sample"] as? String,sample.isEmpty,text.count<=65536,let bytes=Data(base64Encoded:text),bytes.starts(with:[0,97,115,109]) {
            do {try bytes.write(to:fixture,options:.atomic);sample=text;observe("sample SHA256 "+SHA256.hash(data:bytes).map {String(format:"%02x",$0)}.joined())}
            catch {observe("sample save failed")}
        }
        if let detail=d["probe"] as? String {observe(detail)}
        if let lines=d["diagnosticLog"] as? String {
            for line in lines.split(separator:"\n") where ["[runtime-memory]","[startup-milestone]","compiledBlocks=26000 ","lib/libGL.so.1","lib/libEGL.so.1","[graphics-library]"].contains(where:{line.contains($0)}) {observe(String(line))}
        }
        if let error=(d["launchFailure"] ?? d["error"]) as? String {finish("error",error);return}
        if d["gameReady"] as? Bool==true {finish("pass","游戏就绪图像匹配");return}
        if d["gameExited"] as? Bool==true {finish("guest-exit","游戏在就绪前退出")}
    }
}

struct ActiveProbeSurface:UIViewRepresentable {
    @ObservedObject var runner:ActiveDiagnostics
    func makeUIView(context:Context)->UIView {UIView()}
    func updateUIView(_ view:UIView,context:Context) {
        if let page=runner.page,page.superview !== view {page.frame=view.bounds;page.autoresizingMask=[.flexibleWidth,.flexibleHeight];view.addSubview(page)}
    }
}
