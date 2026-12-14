// NUKE BOY original portions only: GPL-2.0-or-later with FBNeo linking exception (Web/legal/FBNeo-Linking-Exception.txt).
import Foundation
import WebKit
import UIKit
import MetricKit
import CryptoKit
import os
import Darwin

/// The response for a native message-handler API call. No socket or URL loading is used.
struct OfflineAPIResponse {
    let status: Int
    let data: Data
    let mimeType: String
    init(status: Int = 200, data: Data = Data(), mimeType: String = "application/json") {
        self.status = status; self.data = data; self.mimeType = mimeType
    }
}

enum OfflineAssetError: LocalizedError {
    case missingResources, invalidRoot
    var errorDescription: String? {
        switch self {
        case .missingResources: return "离线运行资源缺失。"
        case .invalidRoot: return "离线游戏目录无效。"
        }
    }
}

/// Local assets for exactly one game, owned until its LocalServer session stops.
/// Create/register before constructing WKWebView; do not mutate the selected game.
/// This file expects the launcher's GameArchive and ArchiveStore definitions.
final class OfflineAssetHandler: NSObject, WKURLSchemeHandler, @unchecked Sendable {
    static let scheme = "nuke-hour"
    let baseURL: URL
    let game: GameArchive
    private let diagnosticReadOnly: Bool
    private let token: String
    private let webRoot: URL
    private let gameRoot: URL
    private let io = DispatchQueue(label: "NukeHour.offline-assets", qos: .userInitiated)
    private let apiLock = NSLock()
    private let tasksLock = NSLock()
    private var tasks: [ObjectIdentifier: TaskState] = [:]
    private var invalidated = false
    private let maximumBodyBytes = 20 * 1024 * 1024
    private let chunkBytes = 256 * 1024

    private final class TaskState: @unchecked Sendable {
        let task: WKURLSchemeTask
        let owner:ObjectIdentifier
        let lock = NSRecursiveLock()
        var active = true
        init(_ task: WKURLSchemeTask, owner:WKWebView) { self.task = task;self.owner=ObjectIdentifier(owner) }
        func cancel() { lock.lock(); active = false; lock.unlock() }
        var isActive: Bool { lock.lock(); defer { lock.unlock() }; return active }
        /// Callbacks are delivered on main. Holding this recursive lock closes the
        /// check/callback race and permits WebKit to synchronously cancel a task.
        func perform(final: Bool = false, _ callback: () -> Void) -> Bool {
            lock.lock(); defer { lock.unlock() }
            guard active else { return false }
            if final { active = false }
            callback(); return true
        }
    }

    init(game: GameArchive, resources: URL? = nil, diagnosticReadOnly: Bool = false) throws {
        self.diagnosticReadOnly = diagnosticReadOnly
        let root = resources ?? Bundle.main.resourceURL?.appendingPathComponent("Web", isDirectory: true)
        guard let root, Self.isDirectory(root) else { throw OfflineAssetError.missingResources }
        let archiveRoot = ArchiveStore.root(for: game)
        guard Self.isDirectory(archiveRoot) else { throw OfflineAssetError.invalidRoot }
        self.game = game
        self.webRoot = root.standardizedFileURL.resolvingSymlinksInPath()
        self.gameRoot = archiveRoot.standardizedFileURL.resolvingSymlinksInPath()
        let token = UUID().uuidString.lowercased()
        self.token = token
        self.baseURL = URL(string: "nuke-hour://localhost/\(token)/")!
        super.init()
    }

    private static func isDirectory(_ url: URL) -> Bool {
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue
    }

    /// Stops outstanding streams. Invoke on WebView dismantling, before releasing
    /// the handler. Scheme callbacks queued before cancellation recheck state.
    func invalidate() {
        tasksLock.lock(); invalidated = true
        let pending = Array(tasks.values); tasks.removeAll(); tasksLock.unlock()
        for state in pending { state.cancel() }
    }

    /// Cancel requests belonging to a removed view without closing the game session.
    func cancelTasks(for webView:WKWebView) {
        let owner=ObjectIdentifier(webView)
        tasksLock.lock()
        let ids=tasks.compactMap {$0.value.owner == owner ? $0.key : nil}
        let pending=ids.compactMap {tasks.removeValue(forKey:$0)}
        tasksLock.unlock()
        pending.forEach {$0.cancel()}
    }

    func webView(_ webView: WKWebView, start urlSchemeTask: WKURLSchemeTask) {
        let state = TaskState(urlSchemeTask,owner:webView)
        let id = ObjectIdentifier(urlSchemeTask)
        tasksLock.lock()
        if invalidated { tasksLock.unlock(); urlSchemeTask.didFailWithError(URLError(.cancelled)); return }
        tasks[id] = state; tasksLock.unlock()
        io.async { [self] in serve(state) }
    }

    func webView(_ webView: WKWebView, stop urlSchemeTask: WKURLSchemeTask) {
        tasksLock.lock(); let state = tasks.removeValue(forKey: ObjectIdentifier(urlSchemeTask)); tasksLock.unlock()
        state?.cancel()
    }

    private func remove(_ state: TaskState) {
        tasksLock.lock()
        let id = ObjectIdentifier(state.task)
        if tasks[id] === state { tasks.removeValue(forKey: id) }
        tasksLock.unlock()
    }

    @discardableResult
    private func deliver(_ state: TaskState, final: Bool = false, _ callback: @escaping () -> Void) -> Bool {
        var delivered = false
        if Thread.isMainThread { delivered = state.perform(final: final, callback) }
        else { DispatchQueue.main.sync { delivered = state.perform(final: final, callback) } }
        if final || !delivered { remove(state) }
        return delivered
    }

    private func finish(_ state: TaskState) { deliver(state, final: true) { state.task.didFinish() } }
    private func fail(_ state: TaskState, _ error: Error) { deliver(state, final: true) { state.task.didFailWithError(error) } }

    /// POST bridge entry. Use this from a trusted WKScriptMessageHandler after
    /// checking webView identity and frameInfo.securityOrigin. names: config,
    /// saves, log. Missing bodies are rejected instead of silently overwriting.
    /// Thread-safe; a caller may schedule it on its own serial background queue.
    func handleAPI(name: String, body: Data) -> OfflineAPIResponse {
        tasksLock.lock(); let closed = invalidated; tasksLock.unlock()
        guard !closed else { return .init(status: 410) }
        return apiResponse(name: name, method: name == "config" ? "GET" : "POST", body: body)
    }

    private func apiResponse(name: String, method: String, body: Data?) -> OfflineAPIResponse {
        apiLock.lock(); defer { apiLock.unlock() }
        guard body?.count ?? 0 <= maximumBodyBytes else { return .init(status: 413) }
        if diagnosticReadOnly && method == "POST" {return .init(status:403)}
        if name == "config", method == "GET" || method == "HEAD" {
            let zip=try? GameZIP(gameRoot.appendingPathComponent("game.zip"))
            let executable=zip.flatMap {try? ArchiveStore.identify($0).1} ?? game.executable
            let directory=zip.flatMap {try? ArchiveStore.workingDirectory($0,profileID:game.profileID,executable:executable)} ?? executable.split(separator:"/").dropLast().joined(separator:"/")
            let value: [String: Any] = ["workingDirectory":directory,"executable": executable, "basePath": "/\(token)/", "archiveBytes": game.bytes,"archiveID":game.id,"archiveEntries":game.entries,
                "profile": (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(game.profile))) ?? [:]]
            return .init(data: (try? JSONSerialization.data(withJSONObject: value)) ?? Data())
        }
        if name == "saves", method == "GET" || method == "HEAD" {
            guard let file = safeFile("saves.json", root: gameRoot) else { return .init(status: 403) }
            if let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maximumBodyBytes { return .init(status: 413) }
            return .init(data: (try? Data(contentsOf: file)) ?? Data("[]".utf8))
        }
        guard method == "POST", name == "saves" || name == "log" else { return .init(status: 404) }
        guard let body else {
            let text = "[offline-transport] POST api/\(name) arrived without HTTPBody. Use the native offlineAPI message bridge; no write was performed.\n"
            appendLog(Data(text.utf8))
            return .init(status: 400, data: Data(text.utf8), mimeType: "text/plain; charset=utf-8")
        }
        if name == "saves" {
            guard let value = try? JSONSerialization.jsonObject(with: body), value is [[String: Any]] else { return .init(status: 400) }
            guard let file = safeFile("saves.json", root: gameRoot) else { return .init(status: 403) }
            do { try body.write(to: file, options: .atomic); return .init(data: Data("{}".utf8)) }
            catch { return .init(status: 500) }
        }
        return appendLog(body) ? .init() : .init(status: 500)
    }

    /// apiLock is held by the caller; runtime logs remain bounded as in LocalServer.
    @discardableResult
    private func appendLog(_ body: Data) -> Bool {
        guard let file = safeFile("runtime.log", root: gameRoot) else { return false }
        return RuntimeLogs.append(body,to:file)
    }

    /// Decode the URL exactly once. Reject traversal, Windows separators, embedded
    /// NUL, non-local authority and token mismatches before considering any file.
    private func relativePath(_ url: URL) -> String? {
        guard url.scheme == Self.scheme, url.host == "localhost", url.user == nil, url.password == nil, url.port == nil,
              let encoded = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath,
              let decoded = encoded.removingPercentEncoding, !decoded.contains("\0"), !decoded.contains("\\"), !decoded.contains(":"),
              decoded.hasPrefix("/\(token)/") else { return nil }
        let relative = String(decoded.dropFirst(token.count + 2))
        let components = relative.split(separator: "/", omittingEmptySubsequences: false)
        guard !components.contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        return relative
    }

    private func safeFile(_ relative: String, root: URL) -> URL? {
        guard !relative.hasPrefix("/"), !relative.contains("\0"), !relative.contains("\\"), !relative.contains(":"),
              !relative.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0 == "." || $0 == ".." }) else { return nil }
        // Resolving only the complete URL is insufficient when the final file is
        // missing: Foundation can leave an existing parent symlink unresolved.
        // Reject every child symlink, including a dangling leaf used for a POST.
        // Bundled/runtime resources do not require child symlinks.
        var cursor = root
        for component in relative.split(separator: "/", omittingEmptySubsequences: true) {
            cursor.appendPathComponent(String(component))
            if (try? FileManager.default.destinationOfSymbolicLink(atPath: cursor.path)) != nil { return nil }
        }
        let file = cursor.standardizedFileURL.resolvingSymlinksInPath()
        guard file.path.hasPrefix(root.path + "/") else { return nil }
        return file
    }

    private func file(for relative: String) -> URL? {
        switch relative {
        case "game.gba" where game.profile.gba:return safeFile("game.gba",root:gameRoot)
        case "gba_bios.bin" where game.profile.gba:return ArchiveStore.gbaBIOS
        case "game.nes" where game.profile.fc: return safeFile("game.nes",root:gameRoot)
        case "", "index.html": return safeFile(game.profile.gba ? "gba/index.html":game.profile.fc ? "fc/index.html":"index.html",root:webRoot)
        case "boxedwine/fs/FJTX4.zip": return safeFile("game.zip", root: gameRoot)
        case "boxedwine/fs/fullWine1.7.55-v8.zip": return safeFile("runtime/wine-root.zip", root: webRoot)
        default: return safeFile(relative.isEmpty ? "index.html" : relative, root: webRoot)
        }
    }

    private func headers(type: String, length: UInt64) -> [String: String] {
        ["Content-Type": type, "Content-Length": String(length), "Accept-Ranges": "bytes", "Cache-Control": "no-store",
         "Cross-Origin-Opener-Policy": "same-origin", "Cross-Origin-Embedder-Policy": "require-corp",
         "Cross-Origin-Resource-Policy": "same-origin", "X-Content-Type-Options": "nosniff",
         "Access-Control-Allow-Origin": "nuke-hour://localhost", "Access-Control-Allow-Headers": "Range, Content-Type",
         "Access-Control-Expose-Headers": "Content-Range, Content-Length, Accept-Ranges",
         "Content-Security-Policy": "default-src 'none'; script-src 'self' 'unsafe-inline' 'unsafe-eval' 'wasm-unsafe-eval' blob: data:; style-src 'self' 'unsafe-inline'; img-src 'self' blob: data:; font-src 'self' blob: data:; connect-src 'self' blob: data:; media-src 'self' blob: data:; worker-src 'self' blob: data:; child-src 'none'; frame-src 'none'; object-src 'none'; base-uri 'self'; form-action 'none'"]
    }

    private func respond(_ state: TaskState, url: URL, response: OfflineAPIResponse, head: Bool = false, extra: [String: String] = [:]) {
        var fields = headers(type: response.mimeType, length: UInt64(response.data.count)); fields.merge(extra) { _, new in new }
        guard let native = HTTPURLResponse(url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: fields) else { fail(state, URLError(.badServerResponse)); return }
        guard deliver(state, { state.task.didReceive(native) }) else { return }
        if !head && !response.data.isEmpty { guard deliver(state, { state.task.didReceive(response.data) }) else { return } }
        finish(state)
    }

    private func serve(_ state: TaskState) {
        guard state.isActive else { remove(state); return }
        let request = state.task.request
        guard let url = request.url else { fail(state, URLError(.badURL)); return }
        guard let relative = relativePath(url) else { respond(state, url: url, response: .init(status: 403)); return }
        let method = (request.httpMethod ?? "GET").uppercased()
        if relative.hasPrefix("api/") {
            let name = String(relative.dropFirst(4))
            let body = request.httpBody
            respond(state, url: url, response: apiResponse(name: name, method: method, body: body), head: method == "HEAD")
            return
        }
        guard method == "GET" || method == "HEAD" else { respond(state, url: url, response: .init(status: 405)); return }
        guard let file = file(for: relative) else { respond(state, url: url, response: .init(status: 403)); return }
        guard let properties = try? file.resourceValues(forKeys: [.isRegularFileKey]), properties.isRegularFile == true,
              let handle = try? FileHandle(forReadingFrom: file) else { respond(state, url: url, response: .init(status: 404)); return }
        defer { try? handle.close() }
        do {
            let total = try handle.seekToEnd()
            let range = request.value(forHTTPHeaderField: "Range")
            guard let selection = byteSelection(range, total: total) else {
                respond(state, url: url, response: .init(status: 416), head: method == "HEAD", extra: ["Content-Range": "bytes */\(total)"]); return
            }
            let types = ["html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "mjs": "text/javascript; charset=utf-8",
                "wasm": "application/wasm", "css": "text/css; charset=utf-8", "json": "application/json", "png": "image/png",
                "jpg": "image/jpeg", "jpeg": "image/jpeg", "mp3": "audio/mpeg", "m4a": "audio/mp4", "aac": "audio/aac", "wav": "audio/wav"]
            var fields = headers(type: types[file.pathExtension.lowercased()] ?? "application/octet-stream", length: selection.length)
            if range != nil { fields["Content-Range"] = "bytes \(selection.offset)-\(selection.offset + selection.length - 1)/\(total)" }
            guard let response = HTTPURLResponse(url: url, statusCode: range == nil ? 200 : 206, httpVersion: "HTTP/1.1", headerFields: fields) else { throw URLError(.badServerResponse) }
            guard deliver(state, { state.task.didReceive(response) }) else { return }
            if method == "HEAD" { finish(state); return }
            try handle.seek(toOffset: selection.offset)
            var remaining = selection.length
            while remaining > 0 && state.isActive {
                guard let bytes = try handle.read(upToCount: Int(min(remaining, UInt64(chunkBytes)))), !bytes.isEmpty else { throw URLError(.cannotDecodeContentData) }
                remaining -= UInt64(bytes.count)
                guard deliver(state, { state.task.didReceive(bytes) }) else { return }
            }
            if state.isActive { finish(state) } else { remove(state) }
        } catch { fail(state, error) }
    }

    private func byteSelection(_ range: String?, total: UInt64) -> (offset: UInt64, length: UInt64)? {
        guard let range else { return (0, total) }
        guard total > 0, range.hasPrefix("bytes="), !range.contains(",") else { return nil }
        let pieces = range.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
        guard pieces.count == 2 else { return nil }
        let start: UInt64
        let end: UInt64
        if pieces[0].isEmpty {
            guard let suffix = UInt64(pieces[1]), suffix > 0 else { return nil }
            start = total - min(total, suffix); end = total - 1
        } else {
            guard let value = UInt64(pieces[0]), value < total else { return nil }
            start = value
            if pieces[1].isEmpty { end = total - 1 }
            else { guard let value = UInt64(pieces[1]), value >= start else { return nil }; end = min(value, total - 1) }
        }
        return (start, end - start + 1)
    }
}

/// Compatibility wrapper with no HTTP listener or socket.
final class LocalServer {
    let assets: OfflineAssetHandler
    let game: GameArchive
    #if targetEnvironment(simulator)
    var testCommand: (([String:Any]) -> Void)?
    #endif
    init(game:GameArchive,resources:URL? = nil) throws {
        self.game=game; self.assets=try OfflineAssetHandler(game:game,resources:resources)
    }
    func start() async throws -> URL {assets.baseURL}
    func stop() {assets.invalidate()}
    deinit {assets.invalidate()}
}

/// Register this stable holder before constructing WKWebView. Its game handler
/// may bind later, when the model publishes runtimeURL. It cannot change games.
final class OfflineAssetRouter:NSObject,WKURLSchemeHandler {
    private(set) var assets:OfflineAssetHandler?
    private var detached=false
    func bind(_ next:OfflineAssetHandler)->Bool {
        guard !detached else {return false}
        if let assets {return assets === next}
        assets=next;return true
    }
    func permits(_ url:URL?)->Bool {
        guard let url,let assets,url.scheme==OfflineAssetHandler.scheme,url.host=="localhost",url.user==nil,url.password==nil,url.port==nil else {return false}
        return url.path.hasPrefix(assets.baseURL.path)
    }
    func webView(_ webView:WKWebView,start urlSchemeTask:WKURLSchemeTask) {
        guard let assets else {urlSchemeTask.didFailWithError(URLError(.resourceUnavailable));return}
        assets.webView(webView,start:urlSchemeTask)
    }
    func webView(_ webView:WKWebView,stop urlSchemeTask:WKURLSchemeTask) {assets?.webView(webView,stop:urlSchemeTask)}
    func invalidate(for webView:WKWebView? = nil) {
        if let webView {assets?.cancelTasks(for:webView)}
        // LocalServer owns the game session. A disappearing view owns only its requests.
        assets=nil;detached=true
    }
}

/// Local, bounded logs. All native and JavaScript writers share the same lock.
enum RuntimeLogs {
    private static let lock=NSLock()
    static let limit=2*1024*1024
    static var appURL:URL {
        FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
            .appendingPathComponent("Diagnostics",isDirectory:true).appendingPathComponent("application.log")
    }
    @discardableResult static func append(_ data:Data,to url:URL)->Bool {
        lock.lock();defer {lock.unlock()}
        do {
            try FileManager.default.createDirectory(at:url.deletingLastPathComponent(),withIntermediateDirectories:true)
            let fm=FileManager.default
            if !fm.fileExists(atPath:url.path) {try Data().write(to:url,options:.atomic)}
            let handle=try FileHandle(forUpdating:url)
            defer {try? handle.close()}
            let size=try handle.seekToEnd()
            let incoming=Data(data.suffix(limit))
            if size+UInt64(incoming.count)>UInt64(limit) {
                try handle.seek(toOffset:size-min(size,UInt64(limit)))
                let previous=try handle.readToEnd() ?? Data()
                try previous.write(to:url.appendingPathExtension("previous"),options:.atomic)
                try handle.truncate(atOffset:0);try handle.seek(toOffset:0)
            }
            try handle.write(contentsOf:incoming)
            return true
        } catch {return false}
    }
    static func record(_ text:String,gameURL:URL?=nil) {
        let line=Data(("[native "+ISO8601DateFormatter().string(from:Date())+"] "+text+"\n").utf8)
        append(line,to:appURL)
        if let gameURL {append(line,to:gameURL)}
    }
    static func read(_ url:URL)->String {
        lock.lock();defer {lock.unlock()}
        guard let handle=try? FileHandle(forReadingFrom:url) else {return "暂无日志记录。"}
        defer {try? handle.close()}
        guard let size=try? handle.seekToEnd(),(try? handle.seek(toOffset:size-min(size,UInt64(limit)))) != nil,
              let data=try? handle.readToEnd(),!data.isEmpty else {return "暂无日志记录。"}
        // A capped tail may begin mid-character. UTF-8 repair preserves the remaining text.
        return String(decoding:data,as:UTF8.self)
    }
}


/// Uses system-delivered reports; never installs unsafe signal/exception handlers.
enum DeviceHardware {
    static let identifier:String = {
        #if targetEnvironment(simulator)
        if let model=ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {return model}
        #endif
        var info=utsname()
        guard uname(&info)==0 else {return "unknown"}
        return withUnsafeBytes(of:&info.machine) {bytes in
            String(decoding:bytes.prefix(while:{$0 != 0}),as:UTF8.self)
        }
    }()
}

enum San11VideoCompatibility {
    // iPad Air 7 (M3): 11-inch and 13-inch, Wi-Fi and cellular.
    static let iPadAir7Models:Set<String>=["iPad15,3","iPad15,4","iPad15,5","iPad15,6"]
    static func requiresSkip(hardware:String)->Bool {iPadAir7Models.contains(hardware)}
    static func shouldSkip(mode:String,hardware:String)->Bool {
        if requiresSkip(hardware:hardware) {return true}
        return mode=="skip"
    }
}

final class NukeDiagnostics:NSObject,MXMetricManagerSubscriber {
    static let shared=NukeDiagnostics()
    private var observers:[NSObjectProtocol]=[]
    private var timer:Timer?
    private var started=false
    private let sessionID=UUID().uuidString
    private var runID="none"
    private var runStarted:TimeInterval=0
    private var recentRuntime=""
    private var lastRuntimeAt:Date?
    private var memoryWarnings=0
    private var lastMemoryWarning:Date?
    private var game="none"
    private var phase="launch"
    private var stateURL:URL {RuntimeLogs.appURL.deletingLastPathComponent().appendingPathComponent("last-session.json")}
    func start() {
        guard !started else {return};started=true
        if let old=try? Data(contentsOf:stateURL) {
            RuntimeLogs.append(Data("Previous session checkpoint (not proof of a crash):\n".utf8)+old+Data("\n".utf8),to:RuntimeLogs.appURL.deletingLastPathComponent().appendingPathComponent("previous-session.log"))
        }
        MXMetricManager.shared.add(self)
        for payload in MXMetricManager.shared.pastPayloads {persist(payload.jsonRepresentation(),kind:"system-metrics")}
        for payload in MXMetricManager.shared.pastDiagnosticPayloads {persist(payload.jsonRepresentation(),kind:"system-diagnostics")}
        let center=NotificationCenter.default
        for name in [UIApplication.didReceiveMemoryWarningNotification,UIApplication.didEnterBackgroundNotification,UIApplication.willEnterForegroundNotification,UIApplication.willTerminateNotification,ProcessInfo.thermalStateDidChangeNotification] {
            observers.append(center.addObserver(forName:name,object:nil,queue:.main) { [weak self] note in self?.checkpoint(note.name.rawValue) })
        }
        timer=Timer.scheduledTimer(withTimeInterval:15,repeats:true) {[weak self] _ in self?.checkpoint("heartbeat")}
        checkpoint("application launched")
    }
    func checkpoint(_ event:String,game:String?=nil) {
        if event=="starting game" {runID=UUID().uuidString;runStarted=ProcessInfo.processInfo.systemUptime;recentRuntime="";lastRuntimeAt=nil}
        if event==UIApplication.didReceiveMemoryWarningNotification.rawValue {memoryWarnings+=1;lastMemoryWarning=Date()}
        if let game {self.game=game};if event != "heartbeat" {phase=event}
        let info=ProcessInfo.processInfo
        var snapshot:[String:Any]=["time":ISO8601DateFormatter().string(from:Date()),"game":self.game,"event":event,"lastStage":phase,"thermalState":info.thermalState.rawValue,"lowPower":info.isLowPowerModeEnabled,"availableProcessMemory":os_proc_available_memory(),"physicalMemory":info.physicalMemory,"device":UIDevice.current.model,"hardwareModel":DeviceHardware.identifier,"system":UIDevice.current.systemVersion,"build":Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "?"]
        snapshot["sessionID"]=sessionID;snapshot["runID"]=runID
        snapshot["memoryMetricScope"]="native-app-process; not WebContent"
        snapshot["memoryWarningsThisAppSession"]=memoryWarnings
        snapshot["lastMemoryWarning"]=lastMemoryWarning.map {ISO8601DateFormatter().string(from:$0)} ?? "none"
        snapshot["osBuild"]=ProcessInfo.processInfo.operatingSystemVersionString
        snapshot["appState"]=UIApplication.shared.applicationState.rawValue
        if let data=try? JSONSerialization.data(withJSONObject:snapshot,options:[.prettyPrinted,.sortedKeys]) {
            try? FileManager.default.createDirectory(at:stateURL.deletingLastPathComponent(),withIntermediateDirectories:true)
            try? data.write(to:stateURL,options:.atomic)
            RuntimeLogs.append(data+Data("\n".utf8),to:stateURL.deletingLastPathComponent().appendingPathComponent("lifecycle.log"))
        }
    }
    // Called on the main queue by the WebKit bridge; bounded independently of disk log rotation.
    func runtimeReceived(_ lines:String) {
        recentRuntime=String((recentRuntime+lines).suffix(24000));lastRuntimeAt=Date()
    }
    func webContentExited(ready:Bool) {
        let priorStage=phase
        checkpoint("WebContent process terminated")
        let record:[String:Any]=["time":ISO8601DateFormatter().string(from:Date()),
            "sessionID":sessionID,"runID":runID,"game":game,"hardwareModel":DeviceHardware.identifier,
            "system":UIDevice.current.systemVersion,"build":Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "?",
            "elapsedSeconds":runStarted>0 ? ProcessInfo.processInfo.systemUptime-runStarted : 0,
            "gameReady":ready,"lastStageBeforeExit":priorStage,"reason":"unknown: public WebKit callback supplies no termination reason",
            "nativeAvailableProcessMemory":os_proc_available_memory(),"memoryMetricScope":"native-app-process; not WebContent",
            "memoryWarningsThisAppSession":memoryWarnings,"thermalState":ProcessInfo.processInfo.thermalState.rawValue,
            "lastRuntimeAgeSeconds":lastRuntimeAt.map {Date().timeIntervalSince($0)} ?? -1,
            "recentRuntime":recentRuntime]
        if let data=try? JSONSerialization.data(withJSONObject:record,options:[.sortedKeys]) {persist(data,kind:"webcontent-exits")}
    }
    private func persist(_ data:Data,kind:String) {
        let directory=RuntimeLogs.appURL.deletingLastPathComponent()
        RuntimeLogs.append(data+Data("\n".utf8),to:directory.appendingPathComponent(kind+".jsonl"))
        if kind.hasPrefix("system-") {
            let receipt:[String:String]=["receivedAt":ISO8601DateFormatter().string(from:Date()),"kind":kind,"sha256":SHA256.hash(data:data).map {String(format:"%02x",$0)}.joined(),"note":"Payload timestamps and build identify the affected run; receipt time is not incident time."]
            if let metadata=try? JSONSerialization.data(withJSONObject:receipt,options:.sortedKeys) {RuntimeLogs.append(metadata+Data("\n".utf8),to:directory.appendingPathComponent("system-report-receipts.jsonl"))}
        }
    }
    func didReceive(_ payloads:[MXDiagnosticPayload]) {for p in payloads {persist(p.jsonRepresentation(),kind:"system-diagnostics")}}
    func didReceive(_ payloads:[MXMetricPayload]) {for p in payloads {persist(p.jsonRepresentation(),kind:"system-metrics")}}
    static func allLogs()->String {
        var report="NUKE BOY 全部诊断日志\n硬件型号：\(DeviceHardware.identifier)\n导出时间："+ISO8601DateFormatter().string(from:Date())+"\n包含应用、所有游戏、上次会话和系统已交付报告；不包含游戏本体与存档。\n系统报告可能延迟交付；未收到报告不代表没有异常。上次会话中断也可能是用户手动结束。\n"
        report+="\n===== 安装包运行核心 SHA256 =====\n"
        for name in ["launcher.js","runtime/boxedwine-san11.js","runtime/boxedwine-san11.wasm","runtime/boxedwine.js","runtime/boxedwine.wasm"] {
            if let file=Bundle.main.resourceURL?.appendingPathComponent("Web").appendingPathComponent(name),let data=try? Data(contentsOf:file,options:.mappedIfSafe) {
                report+="\(name) bytes=\(data.count) sha256=\(SHA256.hash(data:data).map {String(format:"%02x",$0)}.joined())\n"
            } else {report+="\(name): unavailable\n"}
        }
        let directory=RuntimeLogs.appURL.deletingLastPathComponent()
        for file in ((try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:nil)) ?? []).sorted(by:{$0.lastPathComponent<$1.lastPathComponent}) {
            guard ["log","previous","json","jsonl"].contains(file.pathExtension) else {continue}
            report+="\n===== 应用 / "+file.lastPathComponent+" =====\n"+RuntimeLogs.read(file)+"\n"
        }
        for game in ArchiveStore.library() {
            report+="\n游戏资源：\(game.profile.title) · \(game.id) · \(game.bytes) bytes · \(game.entries) entries · \(game.executable)\n"
            for name in ["runtime.log.previous","runtime.log","Godot/godot.log","Godot/boot.log"] {
                let file=ArchiveStore.root(for:game).appendingPathComponent(name)
                if FileManager.default.fileExists(atPath:file.path) {report+="\n===== "+game.profile.title+" / "+name+" =====\n"+RuntimeLogs.read(file)+"\n"}
            }
            if game.profile.nativeGodot {
                for name in ["godot.log","boot.log","nuke-status.json"] {
                    let file=ArchiveStore.nativePackageRoot(for:game).appendingPathComponent("Godot").appendingPathComponent(name)
                    if FileManager.default.fileExists(atPath:file.path) {report+="\n===== "+game.profile.title+" / 共享运行日志 / "+name+" =====\n"+RuntimeLogs.read(file)+"\n"}
                }
            }
        }
        return report
    }
}
