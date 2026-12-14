// NUKE BOY original portions only: GPL-2.0-or-later with FBNeo linking exception (Web/legal/FBNeo-Linking-Exception.txt).
import SwiftUI
import WebKit
import UniformTypeIdentifiers
import AVFAudio
import CryptoKit
import SceneKit
import ImageIO
import AVFoundation

@MainActor final class GameMusicPlayer {
    private var player: AVAudioPlayer?
    private var currentPath = ""
    private var volume:Float = 1
    private var suspended = false
    private var monitor:Timer?
    private var validated = Set<String>()
    private var guestGain:Float=1
    private var wmaTimer:Timer?
    private var wmaSerial=0
    private var wmaLoop=false
    private var wmaPaused=false
    private var wmaLeading=0.0,wmaTrailing=0.0,wmaLastReport=0.0
    var wmaFeedback:(([String:Any])->Void)?
    var report:((String)->Void)?
    func apply(_ preferences:RuntimePreferences) {
        #if targetEnvironment(simulator)
        volume=0
        #else
        volume=(preferences.muted || ProcessInfo.processInfo.arguments.contains("--quiet-test")) ? 0 : Float(preferences.volume)
        #endif
        player?.volume=volume*guestGain
    }
    func play(path:String,data:Data) {
        guestGain=1
        let source=(path as NSString).lastPathComponent.lowercased()
        if source==currentPath,let player {if !suspended && !player.isPlaying {player.play()};return}
        let directory=ArchiveStore.musicURL
        do {
            let entries=try JSONSerialization.jsonObject(with:Data(contentsOf:directory.appendingPathComponent("manifest.json"))) as? [[String:Any]] ?? []
            guard let entry=entries.first(where:{($0["source"] as? String)?.lowercased()==source}),
                  let name=entry["output"] as? String,name==(name as NSString).lastPathComponent,
                  let midiHash=entry["midiSha256"] as? String,
                  SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==midiHash else {throw LauncherError.message("背景音乐缓存与游戏曲目不匹配：\(source)")}
            let url=directory.appendingPathComponent(name)
            if !validated.contains(name) {
                let bytes=try Data(contentsOf:url)
                guard SHA256.hash(data:bytes).map({String(format:"%02x",$0)}).joined()==entry["audioSha256"] as? String else {throw LauncherError.message("背景音乐缓存校验失败")}
                validated.insert(name)
            }
            try AVAudioSession.sharedInstance().setCategory(.playback,mode:.default,options:[.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            let next=try AVAudioPlayer(contentsOf:url)
            next.numberOfLoops = -1;next.volume=volume;next.prepareToPlay()
            player?.stop();player=next;currentPath=source
            if !suspended {guard next.play() else {throw LauncherError.message("无法启动背景音乐")}}
            report?("[music-cache] playing \(source), duration=\(next.duration), volume=\(volume)")
            monitor?.invalidate()
            monitor=Timer.scheduledTimer(withTimeInterval:5,repeats:true) { [weak self] _ in
                Task { @MainActor [weak self] in guard let self,let player=self.player else {return};if !self.suspended && !player.isPlaying {
                        try? AVAudioSession.sharedInstance().setActive(true)
                        self.report?("[music-recover] resumed=\(player.play())")
                    }
                    self.report?("[music-clock] \(self.currentPath) time=\(player.currentTime) playing=\(player.isPlaying) suspended=\(self.suspended) volume=\(player.volume)") }
            }
        } catch {report?("[music-cache-error] \(error.localizedDescription)")}
    }
    func handleWMA(_ event:[String:Any]) {
        guard ArchiveStore.load()?.profileID == "san9pk",let op=event["op"] as? String else {return}
        wmaSerial=event["serial"] as? Int ?? wmaSerial
        let value=event["value"] as? Int ?? 0
        switch op {
        case "initialize":guestGain=1;wmaLeading=0;wmaTrailing=0;report?("[wma-native] initialized");sendWMAState()
        case "leading":wmaLeading=max(0,Double(value)/1000)
        case "trailing":wmaTrailing=max(0,Double(value)/1000)
        case "volume":guestGain=value <= -10000 ? 0 : Float(pow(10,Double(max(-10000,min(0,value)))/2000));player?.volume=volume*guestGain
        case "pause":wmaPaused=true;player?.pause();sendWMAState()
        case "resume":wmaPaused=false;if !suspended {player?.play()};sendWMAState()
        case "stop","terminate":
            wmaTimer?.invalidate();wmaTimer=nil;player?.stop();player=nil;currentPath="";sendWMAState()
        case "play":
            guard let source=(event["track"] as? String)?.lowercased(),source.range(of:"^bgm_[0-9]{2}\\.wma$",options:.regularExpression) != nil else {return}
            do {
                let directory=ArchiveStore.musicURL
                let entries=try JSONSerialization.jsonObject(with:Data(contentsOf:directory.appendingPathComponent("manifest.json"))) as? [[String:Any]] ?? []
                guard let entry=entries.first(where:{($0["source"] as? String)?.lowercased()==source}),let name=entry["output"] as? String,name==(name as NSString).lastPathComponent else {throw LauncherError.message("音乐缓存缺少曲目：\(source)")}
                let url=directory.appendingPathComponent(name)
                if !validated.contains(name) {
                    let bytes=try Data(contentsOf:url)
                    guard SHA256.hash(data:bytes).map({String(format:"%02x",$0)}).joined()==entry["audioSha256"] as? String else {throw LauncherError.message("音乐缓存校验失败")}
                    validated.insert(name)
                }
                try AVAudioSession.sharedInstance().setCategory(.playback,mode:.default,options:[.mixWithOthers]);try AVAudioSession.sharedInstance().setActive(true)
                let next=try AVAudioPlayer(contentsOf:url)
                wmaLoop=(event["loop"] as? Int ?? 0) != 0;wmaPaused=false
                next.numberOfLoops=0;next.volume=volume*guestGain;next.prepareToPlay()
                next.currentTime=min(wmaLeading,max(0,next.duration-0.05))
                player?.stop();player=next;currentPath=source
                if !suspended {guard next.play() else {throw LauncherError.message("无法播放背景音乐")}}
                report?("[wma-native] playing \(source), duration=\(next.duration), loop=\(wmaLoop), gain=\(next.volume)")
                wmaTimer?.invalidate()
                wmaTimer=Timer.scheduledTimer(withTimeInterval:0.20,repeats:true) {[weak self] _ in Task { @MainActor [weak self] in self?.pollWMA() }}
                sendWMAState()
            } catch {report?("[wma-native-error] \(error.localizedDescription)");sendWMAState()}
        default:break
        }
    }
    private func pollWMA() {
        if let player,!suspended,!wmaPaused {
            let end=max(wmaLeading+0.05,player.duration-wmaTrailing)
            if !player.isPlaying || player.currentTime>=end {
                if wmaLoop {player.currentTime=min(wmaLeading,player.duration);player.play()}
                else {player.stop()}
            }
        }
        sendWMAState()
        if let player,ProcessInfo.processInfo.systemUptime-wmaLastReport>5 {
            wmaLastReport=ProcessInfo.processInfo.systemUptime
            report?("[wma-clock] \(currentPath) time=\(player.currentTime) playing=\(player.isPlaying) volume=\(player.volume)")
        }
    }
    private func sendWMAState() {
        let exists=player != nil
        let paused=exists && (suspended || wmaPaused)
        let playing=exists && (player!.isPlaying || paused)
        wmaFeedback?(["serial":wmaSerial,"playing":playing,"paused":paused,"position":(player?.currentTime ?? 0)*10_000_000])
    }
    func setSuspended(_ value:Bool) {
        suspended=value
        if value {player?.pause()}else if !wmaPaused {player?.play()}
    }
    func stop() {wmaTimer?.invalidate();wmaTimer=nil;wmaFeedback=nil;wmaPaused=false;guestGain=1;monitor?.invalidate();monitor=nil;player?.stop();player=nil;currentPath="";validated.removeAll()}
}

#if targetEnvironment(simulator)
private let offlineDiagnosticsEnabled = true
#else
private let offlineDiagnosticsEnabled = false
#endif

@MainActor final class LauncherModel: ObservableObject {
    @Published var game = ArchiveStore.load()
    @Published var games = ArchiveStore.library()
    @Published var progressText = ""
    var preferencesStore:UserDefaults {game.map {ArchiveStore.preferences(for:$0)} ?? .standard}
    func select(_ selected:GameArchive) {
        guard !running,!importing else {return}
        ArchiveStore.select(selected);game=selected
    }
    func deleteGame(_ deleted:GameArchive) {
        guard !running,!importing,games.contains(where:{$0.id==deleted.id}) else {return}
        do {
            try ArchiveStore.deleteGame(deleted)
            games=ArchiveStore.library()
            if game?.id==deleted.id {game=games.first;if let game {ArchiveStore.select(game)} else {UserDefaults.standard.removeObject(forKey:"selectedGameID")}}
        } catch {self.error=error.localizedDescription}
    }
    @Published var importing = false
    @Published var progress = 0.0
    @Published var error: String? { didSet { startupFailureGame = nil } }
    private(set) var startupFailureGame: GameArchive?

    func reportError(_ message: String) {
        error = message
        if running, !gameReady, game?.profileID == "san11pk" { startupFailureGame = game }
    }

    // A stalled WebContent process may never answer a JavaScript save or dispose request.
    func leaveSan11Startup() {
        guard running, !gameReady, game?.profileID == "san11pk" else { return }
        launchRun = UUID()
        diagnosticTask?.cancel()
        diagnosticTask = nil
        music.stop()
        let stalledView = webView
        webView = nil
        stalledView?.stopLoading()
        runtimeURL = nil
        server?.stop()
        server = nil
        running = false
    }
    @Published var gameReady = false
    @Published var exiting = false
    @Published var running = false
    @Published var status = "等待启动"
    @Published var rightClick = false
    @Published var runtimeURL: URL?
    let music = GameMusicPlayer()
    var webView: WKWebView?
    @Published var arcade:ArcadeRuntime?
    @Published var nativeRuntime:GodotRuntime?
    @Published var nativeFPS:Double=0
    func recordRuntimeEvent(_ event:String) {
        RuntimeLogs.record(event,gameURL:game.map {ArchiveStore.root(for:$0).appendingPathComponent("runtime.log")})
    }
    private var joystickInputActive = false
    func fcButton(_ button:String,_ down:Bool) {
        if let arcade {arcade.button(button,down);return}
        guard game?.profile.fc == true || game?.profile.gba == true,["A","B","Start","Select","L","R"].contains(button) else {return}
        webView?.evaluateJavaScript("window.FJTX4Input?.button('\(button)',\(down ? "true":"false"))")
    }
    func moveJoystick(_ vector:CGSize) {
        if let arcade {arcade.move(vector);return}
        if let nativeRuntime {nativeRuntime.send(["type":"joystick","x":vector.width,"y":vector.height,"mode":preferencesStore.string(forKey:"joystickMode") ?? "cursor"]);return}
        if vector != .zero && !joystickInputActive { webView?.becomeFirstResponder() }
        joystickInputActive = vector != .zero
        let mode=game?.profileID == "mm7" ? "camera" : preferencesStore.string(forKey:"joystickMode") ?? "cursor"
        let stored=preferencesStore.double(forKey:"cursorSpeed")
        let speed=stored > 0 ? stored : 1
        webView?.evaluateJavaScript("window.FJTX4Input?.setJoystick(\(vector.width),\(vector.height),'\(mode)',\(speed))",completionHandler:nil)
    }
    func movePointer(_ delta:CGSize) {
        if let nativeRuntime {nativeRuntime.send(["type":"move","x":delta.width*2,"y":delta.height*2]);return}
        guard delta.width.isFinite,delta.height.isFinite else {return}
        webView?.evaluateJavaScript("window.FJTX4Input?.movePointer(\(delta.width),\(delta.height))")
    }
    func setVirtualKey(_ name:String,_ code:Int,_ down:Bool) {
        if let arcade {arcade.key(code,down);return}
        if let nativeRuntime {nativeRuntime.send(["type":"key","code":code,"down":down]);return}
        guard let data=try? JSONEncoder().encode(name),let value=String(data:data,encoding:.utf8) else {return}
        webView?.evaluateJavaScript("window.FJTX4Input?.setKey(\(value),\(code),\(down ? "true" : "false"))")
    }
    func mouseClick(_ right:Bool) {
        if let nativeRuntime {nativeRuntime.send(["type":"click","right":right]);return}
        webView?.becomeFirstResponder()
        webView?.evaluateJavaScript(right ? "window.FJTX4Input?.rightClick()" : "window.FJTX4Input?.leftClick()")
    }
    func mouseWheel(_ steps:Int) {
        if let nativeRuntime {nativeRuntime.send(["type":"wheel","steps":steps]);return}
        guard steps != 0 else { return }
        webView?.evaluateJavaScript("window.FJTX4Input?.wheel(\(steps))")
    }
    func rollDice() {
        if nativeRuntime != nil {mouseClick(false);return}
        if game?.profileID == "mm7" {key("s",83);return}
        webView?.becomeFirstResponder()
        webView?.evaluateJavaScript("window.FJTX4Input?.rollDice()",completionHandler:nil)
    }
    func confirm() {
        if nativeRuntime != nil {mouseClick(false);return}
        if game?.profileID == "mm7" {key("a",65);return}
        webView?.becomeFirstResponder()
        if preferencesStore.string(forKey:"confirmAction") == "enter" { key("Enter",13) }
        else { webView?.evaluateJavaScript("window.FJTX4Input?.leftClick()",completionHandler:nil) }
    }
    func cancelGameAction() {
        if game?.profileID == "mm7" {key(" ",32)} else {key("Escape",27)}
    }
    func alternateGameAction() {
        if game?.profileID == "mm7" {key("Enter",13)} else {key("Tab",9)}
    }
    private var heldDirections: Set<String> = []
    func setDirections(_ directions:Set<String>) {
        if let arcade,directions.isEmpty {arcade.clear();return}
        if nativeRuntime != nil {if directions.isEmpty {moveJoystick(.zero)};return}
        if directions.isEmpty {joystickInputActive = false;webView?.evaluateJavaScript("window.FJTX4Input?.stop()",completionHandler:nil)}
        let codes=["ArrowLeft":37,"ArrowUp":38,"ArrowRight":39,"ArrowDown":40]
        for key in heldDirections.subtracting(directions) { webView?.evaluateJavaScript("window.FJTX4Input?.setKey('\(key)',\(codes[key]!),false)",completionHandler:nil) }
        for key in directions.subtracting(heldDirections) { webView?.evaluateJavaScript("window.FJTX4Input?.setKey('\(key)',\(codes[key]!),true)",completionHandler:nil) }
        heldDirections=directions
    }
    var server: LocalServer?
    var diagnosticTask: Task<Void,Never>?

    var destinationTab:String?
    var destinationSettingsCategory:String?
    var launchHandled = false
    func importGame(_ url:URL) {importGames([url])}
    func importGames(_ urls:[URL]) {
        guard !running,!importing,!urls.isEmpty else {return}
        importing=true;progress=0;error=nil
        Task {
            let inputs=urls
            let scoped=inputs.filter {$0.startAccessingSecurityScopedResource()}
            defer {scoped.forEach {$0.stopAccessingSecurityScopedResource()}}
            let urls:[URL]
            do {urls=try await Task.detached {try ArchiveStore.importCandidates(inputs)}.value}
            catch {self.error=error.localizedDescription;importing=false;return}
            guard !urls.isEmpty else {self.error="没有找到 ZIP、NES 或 GBA 文件";importing=false;return}
            var failures=[String]()
            var last:GameArchive?
            for (index,url) in urls.enumerated() {
                do {
                    if url.lastPathComponent.lowercased()=="gba_bios.zip" {
                        try await Task.detached {try ArchiveStore.importGBABIOS(url)}.value
                        progressText="GBA BIOS 已导入";progress=Double(index+1)/Double(urls.count);continue
                    }
                    #if NUKE_FB
                    if url.lastPathComponent=="wofa.dat" {
                        try await Task.detached {try ArchiveStore.installTranslation(url)}.value
                        progressText="亚洲版汉化已导入";progress=Double(index+1)/Double(urls.count);continue
                    }
                    if url.lastPathComponent.lowercased()=="neogeo.zip" {
                        try await Task.detached {try ArchiveStore.importBIOS(url)}.value
                        progressText="Neo Geo BIOS 已导入";progress=Double(index+1)/Double(urls.count);continue
                    }
                    #endif
                    let result=try await Task.detached(priority:.userInitiated) {
                        try ArchiveStore.importArchive(url) {value,text in Task { @MainActor in self.progress=(Double(index)+value)/Double(urls.count);self.progressText=text }}
                    }.value
                    last=result;games=ArchiveStore.library()
                } catch {failures.append(url.lastPathComponent+" · "+error.localizedDescription)}
            }
            if !failures.isEmpty {self.error=failures.joined(separator:"\n")}
            importing=false
            if let last {select(last)}
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--autostart"),last != nil {start()}
            #endif
        }
    }
    private enum San11Mode: String, CaseIterable {
        case standard, leanGL, leanGLLimited
        var usesLeanGL: Bool { self != .standard }
        var budget: Int { self == .leanGLLimited ? 80 * 1024 * 1024 : 0 }
    }
    private var san11Mode = San11Mode.standard
    private var san11StartupTimer: Task<Void, Never>?
    private let san11RecoveryKey = "san11-recovery-build66"
    private var san11RecoveryEnabled: Bool {
        #if INTERNAL_DIAGNOSTICS
        if ProcessInfo.processInfo.arguments.contains("--qa-san11-recovery") { return true }
        #endif
        return San11VideoCompatibility.requiresSkip(hardware: DeviceHardware.identifier)
    }
    var san11RuntimeScript: String {
        """
        window.__NukeSan11LeanGL=\(san11Mode.usesLeanGL);
        (() => {
            let admitted = 0;
            const budget = \(san11Mode.budget);
            if (budget) globalThis.nukeDiagnosticJitAdmission = bytes => {
                if (admitted + bytes > budget) return false;
                admitted += bytes;
                return true;
            };
        })();
        """
    }
    func resumeSan11Startup() -> Bool {
        guard san11RecoveryEnabled,
              let saved = UserDefaults.standard.dictionary(forKey: san11RecoveryKey),
              let archive = saved["archive"] as? String,
              let raw = saved["mode"] as? String,
              let mode = San11Mode(rawValue: raw),
              let pending = games.first(where: { $0.id == archive && $0.profileID == "san11pk" }) else { return false }
        clearSan11Startup()
        select(pending)
        recordRuntimeEvent("[san11-recovery] interrupted mode=\(mode.rawValue)")
        guard let next = nextSan11Mode(after: mode) else {
            error = "游戏启动中断，已保留诊断记录。"
            startupFailureGame = pending
            return true
        }
        startSan11Attempt(next)
        return true
    }
    private func nextSan11Mode(after mode: San11Mode) -> San11Mode? {
        San11Mode.allCases.drop(while: { $0 != mode }).dropFirst().first
    }
    func cancelSan11StartupForDiagnostics() {
        clearSan11Startup()
        leaveSan11Startup()
    }
    private func clearSan11Startup() {
        san11StartupTimer?.cancel()
        san11StartupTimer = nil
        UserDefaults.standard.removeObject(forKey: san11RecoveryKey)
    }
    func finishSan11Startup() {
        guard game?.profileID == "san11pk", san11RecoveryEnabled else { return }
        clearSan11Startup()
        preferencesStore.set(san11Mode.rawValue, forKey: "san11-working-renderer")
        recordRuntimeEvent("[san11-recovery] ready mode=\(san11Mode.rawValue)")
    }
    @discardableResult
    func handleSan11StartupFailure(_ message: String) -> Bool {
        guard running, !gameReady, !exiting, game?.profileID == "san11pk" else { return false }
        let mode = san11Mode
        recordRuntimeEvent("[san11-recovery] failed mode=\(mode.rawValue) progress=\(launchPercent)% reason=\(message)")
        let next = san11RecoveryEnabled ? nextSan11Mode(after: mode) : nil
        if next == nil { reportError(message) }
        clearSan11Startup()
        leaveSan11Startup()
        if let next, let game {
            let archiveID = game.id
            let retryRun = launchRun
            UserDefaults.standard.set(["archive": archiveID, "mode": mode.rawValue], forKey: san11RecoveryKey)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(400))
                guard launchRun == retryRun, !running, !importing, self.game?.id == archiveID,
                      UserDefaults.standard.dictionary(forKey: san11RecoveryKey)?["archive"] as? String == archiveID else { return }
                startSan11Attempt(next)
            }
        }
        return true
    }

    @Published var launchPercent=0
    @Published var launchStage="准备启动"
    @Published var launchStageSince=Date()
    private var launchRun=UUID()
    private var lastLaunchLogged = -1
    func launchUpdate(_ value:Double,_ stage:String,run:UUID?=nil) {
        guard running,!gameReady,run == nil || run == launchRun,value.isFinite,value>=Double(launchPercent)/100 else{return}
        let percent=min(100,max(launchPercent,Int(value*100)))
        if stage != launchStage {launchStageSince=Date()}
        let changed=stage != launchStage
        guard changed || percent != launchPercent else{return}
        launchStage=stage;launchPercent=percent
        if changed || percent>=lastLaunchLogged+5 || percent==100 {
            lastLaunchLogged=percent
            let message="[launch-progress] \(percent)% \(stage)"
            recordRuntimeEvent(message);NukeDiagnostics.shared.checkpoint(message)
        }
    }
    func start() {
        #if INTERNAL_DIAGNOSTICS
        if ProcessInfo.processInfo.arguments.contains("--qa-san11-recovery") {
            startSan11Attempt(.standard)
            return
        }
        #endif
        let savedMode = preferencesStore.string(forKey: "san11-working-renderer").flatMap(San11Mode.init(rawValue:))
        startSan11Attempt(san11RecoveryEnabled ? savedMode ?? .standard : .standard)
    }
    private func startSan11Attempt(_ mode: San11Mode) {
        guard let game,!running,!importing else { return }
        san11Mode = game.profileID == "san11pk" ? mode : .standard
        if game.profile.nativeGodot,!preferencesStore.bool(forKey:"nativeGodotDefaultsV1") {preferencesStore.set(true,forKey:"handheldLayout");preferencesStore.set("gamepad",forKey:"controlDeckMode");preferencesStore.set(true,forKey:"nativeGodotDefaultsV1")}
        if (game.profile.gba || game.profile.fc || game.profile.arcade),!preferencesStore.bool(forKey:"deckSkinsV1") {
            let current=preferencesStore.string(forKey:"handheldTheme") ?? ""
            if FCSkin(rawValue:current)==nil {
                preferencesStore.set(game.profile.gba ? "indigo":game.profile.fc ? "classic":"carbon",forKey:"handheldTheme")
            }
            preferencesStore.set(true,forKey:"deckSkinsV1")
        }
        if (game.profile.gba || game.profile.fc || game.profile.arcade),!preferencesStore.bool(forKey:"fcDefaultsV1") {
            preferencesStore.set(true,forKey:"handheldLayout");preferencesStore.set("gamepad",forKey:"controlDeckMode");preferencesStore.set(false,forKey:"handheldScreenFill");preferencesStore.set("original",forKey:"displayAspect");preferencesStore.set(true,forKey:"fcDefaultsV1")
        }
        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try audioSession.setActive(true)
        } catch {
            recordRuntimeEvent("[audio-session] activation failed: \(error.localizedDescription)")
        }
        let routes = audioSession.currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ",")
        recordRuntimeEvent("[audio-session] output=\(routes) rate=\(audioSession.sampleRate) channels=\(audioSession.outputNumberOfChannels) bufferSeconds=\(audioSession.ioBufferDuration)")
        music.report = { [weak self] message in self?.recordRuntimeEvent(message) }
        NukeDiagnostics.shared.checkpoint("starting game",game:game.profileID)
        recordRuntimeEvent("Starting game: "+game.profileID)
        error = nil; gameReady = false; status = "正在准备运行环境…"; running = true
        launchRun=UUID();let run=launchRun;launchPercent=0;launchStage="准备启动";lastLaunchLogged = -1
        launchUpdate(0.01,"检查游戏文件",run:run)
        if game.profileID == "san11pk" {
            recordRuntimeEvent("[san11-recovery] starting mode=\(san11Mode.rawValue)")
            if san11RecoveryEnabled {
                UserDefaults.standard.set(["archive": game.id, "mode": mode.rawValue], forKey: san11RecoveryKey)
                san11StartupTimer = Task {
                    do { try await Task.sleep(for: .seconds(90)) } catch { return }
                    guard run == launchRun else { return }
                    handleSan11StartupFailure("等待游戏主菜单超过 90 秒。")
                }
            }
        }
        Task {
            do {
                #if INTERNAL_DIAGNOSTICS
                if game.profileID == "san11pk" {
                    if mode == .standard, ProcessInfo.processInfo.arguments.contains("--qa-san11-recovery") {
                        launchUpdate(0.88, "启动游戏程序，等待首帧", run: run)
                        try await Task.sleep(for: .seconds(4))
                        guard run == launchRun else { return }
                        throw LauncherError.message("真机验证：模拟默认图形路径失败")
                    }
                    if ProcessInfo.processInfo.arguments.contains("--qa-san11-wait") {
                        launchUpdate(0.88, "启动游戏程序，等待首帧", run: run)
                        return
                    }
                    if ProcessInfo.processInfo.arguments.contains("--qa-san11-fail") {
                        throw LauncherError.message("真机验证：模拟启动失败")
                    }
                }
                #endif
                if game.profile.arcade {
                    guard run==launchRun,running else{return}
                    let machine=try ArcadeRuntime(game:game)
                    machine.onError={ [weak self] message in self?.reportError(message) }
                    machine.fps={ [weak self] value in self?.nativeFPS=value }
                    try machine.run()
                    arcade=machine
                    launchUpdate(1,"载入完成",run:run);gameReady=true;status="街机"
                    return
                }
                if game.profile.nativeGodot {
                    let directory=try await Task.detached(priority:.userInitiated){try GodotRuntime.prepare(game) {value,stage in Task { @MainActor in self.launchUpdate(value,stage,run:run)}}}.value
                    guard running else {return}
                    let runtime:GodotRuntime
                    if let resident=GodotRuntime.resident {
                        guard resident.directory==directory else {throw LauncherError.message("切换另一份 Godot 游戏资源前，请重新打开 NUKE BOY。")}
                        runtime=resident
                    } else {runtime=GodotRuntime(directory:directory)}
                    launchUpdate(0.76,"初始化原生引擎",run:run)
                    await Task.yield()
                    try runtime.start(game:game);nativeRuntime=runtime
                    launchUpdate(0.90,"加载场景与首帧",run:run)
                    try await runtime.waitUntilReady()
                    guard running,nativeRuntime === runtime else{return}
                    launchUpdate(1,"载入完成",run:run);gameReady=true;status="Godot 原生运行"
                    runtime.monitor={ [weak self] fps in self?.nativeFPS=fps }
                    #if DEBUG || INTERNAL_DIAGNOSTICS || targetEnvironment(simulator)
                    if ProcessInfo.processInfo.arguments.contains("--diagnostics") {
                        diagnosticTask=Task { @MainActor [weak self] in
                            var previous=try? Data(contentsOf:ArchiveStore.documents.appendingPathComponent("diagnostic-command.json"))
                            while !Task.isCancelled {
                                try? await Task.sleep(nanoseconds:200_000_000)
                                guard let self,self.nativeRuntime === runtime else{return}
                                let path=ArchiveStore.documents.appendingPathComponent("diagnostic-command.json")
                                guard let data=try? Data(contentsOf:path),data != previous,let c=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else{continue}
                                previous=data
                                if let x=c["x"] as? Double,let y=c["y"] as? Double {runtime.send(["type":"tap","x":x,"y":y])}
                                if let key=c["key"] as? String,let code=c["code"] as? Int {self.key(key,code)}
                                if let x=c["moveX"] as? Double,let y=c["moveY"] as? Double {self.movePointer(CGSize(width:x,height:y))}
                                if let right=c["click"] as? Bool {self.mouseClick(right)}
                                if let x=c["joystickX"] as? Double,let y=c["joystickY"] as? Double {self.moveJoystick(CGSize(width:x,height:y))}
                                if let orientation=c["orientation"] as? String,let scene=UIApplication.shared.connectedScenes.first as? UIWindowScene {
                                    scene.requestGeometryUpdate(.iOS(interfaceOrientations:orientation=="portrait" ? .portrait : .landscapeLeft)) {error in self.recordRuntimeEvent("orientation QA: "+error.localizedDescription)}
                                }
                                if c["restartAfterExit"] as? Bool == true {
                                    Task { @MainActor in
                                        for _ in 0..<300 {
                                            try? await Task.sleep(nanoseconds:100_000_000)
                                            if !self.running {
                                                if let profile=c["restartProfile"] as? String,let next=self.games.first(where:{$0.profileID==profile}) {self.select(next)}
                                                try? await Task.sleep(nanoseconds:8_000_000_000);self.start();return
                                            }
                                        }
                                    }
                                }
                                if let menu=c["uiMenu"] as? String {NotificationCenter.default.post(name:Notification.Name("NukeQADisplayMenu"),object:nil,userInfo:["menu":menu])}
                                if let mode=c["quickDisplay"] as? String {NotificationCenter.default.post(name:Notification.Name("NukeQADisplayMenu"),object:nil,userInfo:["mode":mode])}
                                if c["nativeQuit"] as? Bool == true {runtime.send(["type":"quit"])}
                                if c["screenshot"] as? Bool == true {runtime.send(["type":"screenshot"])}
                                if c["restart"] as? Bool == true {self.stop();Task {try? await Task.sleep(nanoseconds:700_000_000);self.start()}}
                                if let volume=c["volume"] as? Double {runtime.send(["type":"preferences","volume":volume,"muted":c["muted"] as? Bool ?? true])}
                                if c["exit"] as? Bool == true {self.stop()}
                                try? data.write(to:ArchiveStore.documents.appendingPathComponent("diagnostic-ack.json"),options:.atomic)
                            }
                        }
                    }
                    #endif
                    recordRuntimeEvent("Native Godot 4.7.2 started")
                    return
                }
                if game.profile.gba {try ArchiveStore.checkGBA(game)}
                else if game.profile.fc {_ = try ArchiveStore.loadFC(game)}
                else {try ArchiveStore.validateResources(GameZIP(ArchiveStore.root(for:game).appendingPathComponent("game.zip")),profileID:game.profileID,executable:game.executable)}
                let server = try LocalServer(game:game); self.server = server
                #if targetEnvironment(simulator)
                server.testCommand = { [weak self] command in
                    Task { @MainActor in
                        guard let self else { return }
                        if let key = command["key"] as? String, let code = command["code"] as? Int { self.key(key,code) }
                        if let x = command["x"] as? Double, let y = command["y"] as? Double { self.webView?.evaluateJavaScript("window.FJTX4Input?.tap(\(x),\(y))") }
                        if let values = command["preferences"] as? [String:Any] {
                            if let aspect = values["aspect"] as? String, ["original","wide","classicWide","ultrawide","screen","crop"].contains(aspect) { self.preferencesStore.set(aspect,forKey:"displayAspect") }
                            if let volume = values["volume"] as? Double { self.preferencesStore.set(min(1,max(0,volume)),forKey:"gameVolume") }
                            for (jsonKey,key) in [("muted","gameMuted"),("showPerformance","showPerformance"),("defaultControls","defaultControls")] {
                                if let value = values[jsonKey] as? Bool { self.preferencesStore.set(value,forKey:key) }
                            }
                        }
                        if let scheduler = command["scheduler"] as? String, ["immediate","raf"].contains(scheduler) { self.webView?.evaluateJavaScript("window.FJTX4SetScheduler?.('\(scheduler)')") }
                        if command["save"] as? Bool == true { self.save() }
                        if command["exit"] as? Bool == true { self.stop() }
                    }
                }
                #endif
                launchUpdate(0.06,"准备离线运行环境",run:run)
                let url = try await server.start()
                guard run == launchRun, running else { return }
                #if targetEnvironment(simulator)
                try? Data(url.absoluteString.utf8).write(to:ArchiveStore.documents.appendingPathComponent("test-runtime-url.txt"),options:.atomic)
                #endif
                #if DEBUG || INTERNAL_DIAGNOSTICS || targetEnvironment(simulator)
                if offlineDiagnosticsEnabled || ProcessInfo.processInfo.arguments.contains("--diagnostics") {
                    diagnosticTask?.cancel()
                    diagnosticTask = Task { @MainActor [weak self] in
                        var previousCommand: Data?
                        while !Task.isCancelled {
                            try? await Task.sleep(nanoseconds:1_000_000_000)
                            guard let self, self.running else { break }
                            let file = ArchiveStore.documents.appendingPathComponent("diagnostic-command.json")
                            guard let data = try? Data(contentsOf:file), let command = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else { continue }
                            guard data != previousCommand else { continue };previousCommand = data
                            try? data.write(to:ArchiveStore.documents.appendingPathComponent("diagnostic-ack.json"),options:.atomic)
                            #if targetEnvironment(simulator)
                            self.server?.testCommand?(command)
                            #else
                            if let x=command["x"] as? Double,let y=command["y"] as? Double {self.webView?.evaluateJavaScript("window.FJTX4Input?.tap(\(x),\(y))",completionHandler:nil)}
                            if let key=command["key"] as? String,let code=command["code"] as? Int {self.key(key,code)}
                            if command["save"] as? Bool == true {self.save()}
                            #endif
                            if let steps=command["wheel"] as? Int {self.mouseWheel(max(-12,min(12,steps)))}
                            #if INTERNAL_DIAGNOSTICS
                            if command["exportDiagnostics"] as? Bool == true {
                                Task {
                                    let report=await Task.detached(priority:.utility) {NukeDiagnostics.allLogs()}.value
                                    try? Data(report.utf8).write(to:ArchiveStore.documents.appendingPathComponent("diagnostic-export.txt"),options:.atomic)
                                }
                            }
                            if command["mediaProbe"] as? Bool == true {
                                Task { @MainActor in
                                    do {
                                        let asset=AVURLAsset(url:ArchiveStore.documents.appendingPathComponent("diagnostic-movie.mpg"))
                                        let playable=try await asset.load(.isPlayable)
                                        let tracks=try await asset.loadTracks(withMediaType:.video)
                                        self.recordRuntimeEvent("QA native MPEG asset playable=\(playable) videoTracks=\(tracks.count)")
                                    } catch {self.recordRuntimeEvent("QA native MPEG asset error: \(error)")}
                                }
                            }
                            #endif
                            if let js=command["js"] as? String {
                                self.webView?.evaluateJavaScript(js) { value,error in self.recordRuntimeEvent("diagnostic-js: \(String(describing:value)) error: \(String(describing:error))") }
                            }
                            if command["probe"] as? Bool == true {
                                self.webView?.evaluateJavaScript("JSON.stringify({time:Date.now(),visibility:document.visibilityState,abort:typeof ABORT!=='undefined'?ABORT:null,heap:window.__FJTX4Module?.HEAPU32?.buffer.byteLength,canvas:[document.getElementById('canvas').width,document.getElementById('canvas').height]})") { value,error in
                                    self.recordRuntimeEvent("probe: \(String(describing:value)) error: \(String(describing:error))")
                                }
                            }
                            if command["snapshot"] as? Bool == true {
                                self.webView?.evaluateJavaScript("document.getElementById(window.__NukeSan11GDI ? 'boxedwine-webgl-canvas-0' : 'canvas').toDataURL('image/png')") { value,_ in
                                    guard let string = value as? String, let encoded = string.split(separator:",",maxSplits:1).last, let bytes = Data(base64Encoded:String(encoded)) else { return }
                                    try? bytes.write(to:ArchiveStore.documents.appendingPathComponent("diagnostic-frame.png"),options:.atomic)
                                }
                            }
                        }
                    }
                }
                #endif
                recordRuntimeEvent("Offline runtime prepared: "+game.profileID)
                runtimeURL = url
                // The currently mounted representable loads this published URL.
            } catch {
                guard run==launchRun else{return}
                recordRuntimeEvent("[launch-failed] \(launchPercent)% \(launchStage): \(error.localizedDescription)")
                if handleSan11StartupFailure(error.localizedDescription) { return }
                await nativeRuntime?.stop();nativeRuntime=nil;reportError("\(error.localizedDescription)\n启动阶段：\(launchStage)（\(launchPercent)%）");running=false
            }
        }
    }
    func stop() {
        guard !exiting else {return}
        exiting=true
        clearSan11Startup()
        if let arcade {arcade.stop();self.arcade=nil;running=false;gameReady=false;exiting=false;NukeDiagnostics.shared.checkpoint("arcade ended",game:"none");return}
        if let nativeRuntime {diagnosticTask?.cancel();diagnosticTask=nil;Task {await nativeRuntime.stop();self.nativeRuntime=nil;running=false;gameReady=false;exiting=false;NukeDiagnostics.shared.checkpoint("native game ended",game:"none")};return}
        NukeDiagnostics.shared.checkpoint("user ended game",game:"none")
        music.stop()
        setDirections([])
        Task {
            if let webView {
                _ = try? await webView.callAsyncJavaScript("await window.FJTX4Save?.();", arguments:[:], in:nil, contentWorld:.page)
            }
            diagnosticTask?.cancel();diagnosticTask = nil
            try? await Task.sleep(nanoseconds:450_000_000)
            _ = try? await webView?.callAsyncJavaScript("window.FJTX4Dispose?.();",arguments:[:],in:nil,contentWorld:.page)
            webView?.stopLoading(); webView = nil
            running = false; runtimeURL = nil
            server?.stop(); server = nil
            exiting=false
        }
    }
    func save() { arcade?.save();webView?.evaluateJavaScript("window.FJTX4Save?.();",completionHandler:nil) }
    func key(_ name:String, _ code:Int) {
        if let nativeRuntime {nativeRuntime.send(["type":"key","code":code,"down":true]);nativeRuntime.send(["type":"key","code":code,"down":false]);return}
        webView?.becomeFirstResponder()
        webView?.evaluateJavaScript("window.FJTX4Input?.key(\(String(data:try! JSONEncoder().encode(name),encoding:.utf8)!),\(code))")
    }
}

@main struct FJTX4LauncherApp: App {
    @StateObject private var model = LauncherModel()
    init() {NukeDiagnostics.shared.start();RuntimeLogs.record("Application launched; build "+(Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "unknown"))}
    var body: some Scene { WindowGroup { NukeBoyBootRoot { LibraryRoot() }.environmentObject(model) } }
}

struct LibraryRoot:View {
    @EnvironmentObject private var model:LauncherModel
    var body:some View {LauncherView().defaultAppStorage(model.preferencesStore).id(model.game?.id ?? "library")}
}

struct RuntimePreferences: Codable, Equatable {
    var aspect: String
    var volume: Double
    var muted: Bool
    var showPerformance: Bool
    var resolution: String = "native"
    var powerMode: String = "auto"
    var thermalLevel: Int = 0
    var lowPower: Bool = false
    var json: String { String(data:(try? JSONEncoder().encode(self)) ?? Data("{}".utf8),encoding:.utf8) ?? "{}" }
}

private enum LauncherTab: String, CaseIterable {
    case home = "首页", resources = "资源", guide = "指南", settings = "设置"
    var icon: String { switch self { case .home: return "house.fill"; case .resources: return "archivebox.fill"; case .guide: return "map.fill"; case .settings: return "gearshape.fill" } }
}

struct LauncherView: View {
    @AppStorage("powerMode") private var powerMode="auto"
    @State private var thermalLevel=ProcessInfo.processInfo.thermalState.rawValue
    @State private var lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled
    @AppStorage("homePresentation",store:.standard) private var homePresentation="posters"
    @EnvironmentObject var model: LauncherModel
    @Environment(\.scenePhase) private var scenePhase
    @State private var picker = false
    @State private var selectedTab: LauncherTab = .home
    @State private var browsingID:String?
    @State private var controlsVisible = false
    @State private var settingsPresented = false
    @State private var diagnosticGame: GameArchive?

    private func openStartupDiagnostics(_ game: GameArchive, source: String) {
        guard game.profileID == "san11pk", diagnosticGame == nil else { return }
        let event = "[startup-diagnostics] source=\(source) archive=\(game.id) progress=\(model.launchPercent)% stage=\(model.launchStage)"
        RuntimeLogs.record(event)
        NukeDiagnostics.shared.checkpoint(event, game: game.profileID)
        model.cancelSan11StartupForDiagnostics()
        diagnosticGame = game
    }
    @State private var settingsPage = "general"
    @State private var settingsInitialCategory = "appearance"
    @AppStorage("launcherTheme",store: .standard) private var launcherTheme = "dark"
    @AppStorage("interfaceSoundsEnabled",store: .standard) private var interfaceSoundsEnabled = true
    private var launcherLight: Bool { !model.running && launcherTheme == "light" }
    @State private var confirmHome = false
    @AppStorage("showChineseButtonLabels") private var showChineseButtonLabels=false
    @AppStorage("manualPortraitHeight",store:.standard) private var manualPortraitHeight=true
    @AppStorage("portraitUpperFraction",store:.standard) private var portraitUpperFraction=0.50
    @AppStorage("dividerAdjustmentEnabled",store:.standard) private var dividerAdjustmentEnabled=false
    @State private var dividerDragStart:Double?
    @State private var dividerLiveFraction:Double?
    @State private var mediaNotice:String?
    @State private var viewportPortrait = false
    
    @State private var editingControls = false
    @State private var editOriginalPositions = ""
    @State private var editOriginalEnabled = false
    @State private var editOriginalHandheld = true
    @State private var gameMenuPresented = false
    @State private var displayModePresented = false
    @State private var gearSuppressTapUntil = Date.distantPast
    @AppStorage("customControlsEnabled") private var customControlsEnabled = false
    @AppStorage("customControlsPhone") private var customControlsPhone = ""
    @AppStorage("customControlsTablet") private var customControlsTablet = ""
    private var customPositions: Binding<String> { compactControls ? $customControlsPhone : $customControlsTablet }
    @AppStorage("joystickMode") private var joystickMode = "cursor"
    @AppStorage("confirmAction") private var confirmAction = "click"
    @AppStorage("cursorSpeed") private var cursorSpeed = 1.0
    @AppStorage("buttonLayout") private var buttonLayout = "slanted"
    @AppStorage("handheldTheme") private var handheldTheme = "graphite"
    @AppStorage("showMouseModule") private var showMouseModule = false
    @AppStorage("controlLighting") private var controlLighting = true
    @State private var fcPicker=false
    private var fcSkin:FCSkin {FCSkin(rawValue:handheldTheme) ?? .classic}
    private var isFC:Bool {model.game?.profile.gba == true || model.game?.profile.fc == true || model.game?.profile.arcade == true}
    private var consoleTheme: ConsoleTheme { isFC ? fcSkin.theme : ConsoleTheme(ivory:handheldTheme == "ivory") }
    @AppStorage("handheldArrangement") private var handheldArrangement = "auto"
    @AppStorage("controlDeckMode") private var controlDeckMode="gamepad"
    @AppStorage("portraitScreenFillV1") private var portraitScreenFill=true
    @AppStorage("handheldScreenFill") private var handheldScreenFill = true
    @AppStorage("handheldLayout") private var handheldLayout = true
    @AppStorage("outputResolution") private var outputResolution = "native"
    @AppStorage("displayAspect") private var displayAspect = "original"
    @AppStorage("gameVolume") private var gameVolume = 1.0
    #if targetEnvironment(simulator)
    @AppStorage("gameMuted") private var gameMuted = true
    #else
    @AppStorage("gameMuted") private var gameMuted = false
    #endif
    @AppStorage("showPerformance") private var showPerformance = false
    @AppStorage("defaultControls") private var defaultControls = false
    private var preferences: RuntimePreferences {
        #if targetEnvironment(simulator)
        let effectiveMute = true
        #else
        let effectiveMute = gameMuted
        #endif
        return RuntimePreferences(aspect:handheldLayout ? (handheldScreenFill ? "screen" : "original") : displayAspect,volume:gameVolume,muted:effectiveMute,showPerformance:showPerformance,resolution:outputResolution,powerMode:powerMode,thermalLevel:thermalLevel,lowPower:lowPower)
    }
    private var displayLabel: String { ["original":"4:3","wide":"16:9","classicWide":"16:10","ultrawide":"21:9","screen":"拉伸","crop":"裁切"][displayAspect] ?? "4:3" }
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var compactControls: Bool {horizontalSizeClass == .compact}
    private var ink: Color { launcherLight ? Color(white:0.12) : Color(white:0.94) }
    private var jade: Color { launcherLight ? Color(red:0.10,green:0.48,blue:0.38) : Color(white:0.78) }
    private var vermilion: Color { jade }
    private var gold: Color { Color(white:launcherLight ? 0.80 : 0.30) }
    private var paper: Color { launcherLight ? Color(red:0.925,green:0.925,blue:0.91) : Color(red:0.075,green:0.085,blue:0.10) }
    private var artwork: UIImage? {
        guard let url = Bundle.main.url(forResource:"launcher-landscape",withExtension:"png",subdirectory:"Web/art") else { return nil }
        return UIImage(contentsOfFile:url.path)
    }
    var body: some View {
        GeometryReader { viewport in
        ZStack {
            if model.running {
                gameView.allowsHitTesting(model.gameReady)
                if !model.gameReady, !model.exiting, model.launchPercent == 88,
                   let game = model.game, game.profileID == "san11pk" {
                    TimelineView(.periodic(from: .now, by: 1)) { clock in
                        if clock.date.timeIntervalSince(model.launchStageSince) >= 30 {
                            VStack(spacing: 6) {
                                Text("等待游戏首帧已超过 30 秒").font(.footnote)
                                Button("启动诊断") { openStartupDiagnostics(game, source: "timeout") }
                                    .buttonStyle(.borderedProminent).accessibilityIdentifier("startupTimeoutDiagnostics")
                            }.padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        }
                    }.frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 8)
                }
            }
            else if homePresentation == "desktop" && viewport.size.width < viewport.size.height {
                NukeBookDesktopHome(games:model.games,light:launcherTheme == "light",split:Binding(get:{portraitUpperFraction},set:{portraitUpperFraction=$0;manualPortraitHeight=true}),showHandheld:{controlDeckMode="gamepad";homePresentation="posters"},settings:{settingsInitialCategory="appearance";settingsPresented=true},launch:{game in
                    let store=ArchiveStore.preferences(for:game)
                    if store.object(forKey:"controlDeckMode") == nil {store.set("keyboard",forKey:"controlDeckMode")}
                    model.select(game);model.start()
                })
            } else {
                GeometryReader { geometry in
                    let portrait=geometry.size.width < geometry.size.height
                    let compact=geometry.size.height < 480
                    let preferredDeck=min(320,max(220,geometry.size.height*0.36))
                    let upperLimit=portraitUpperLimit(in:geometry).map {max(1,min(geometry.size.height-180,$0))}
                    let deckHeight=portrait ? max(180,(upperLimit.map {geometry.size.height-$0} ?? preferredDeck)-22) : 0
                    VStack(spacing:0) {
                        VStack(spacing:compact ? 10 : 18) {
                            if !portrait {navigation(compact:compact,showBrand:true)}
                            home(compact:compact,dense:geometry.size.height < 330).frame(maxWidth:.infinity,maxHeight:.infinity)
                        }.padding(.horizontal,portrait ? 12 : compact ? 18 : 40)
                            .padding(.vertical,compact ? 10 : 20)
                            .frame(maxHeight:.infinity)
                        if portrait {MechanicalHinge(ivory:true).frame(height:44);libraryControllerDeck(height:deckHeight)}
                    }.frame(width:geometry.size.width,height:geometry.size.height)
                        .background {
                            DeckModeSwipe(regions:[CGRect(x:0,y:geometry.size.height-deckHeight,width:geometry.size.width,height:deckHeight)],enabled:portrait && !settingsPresented) {_ in
                                controlDeckMode="keyboard";homePresentation="desktop"
                            }
                        }
                        .overlay(alignment:.top) {
                            if portrait {
                                portraitDivider(height:geometry.size.height,boundary:geometry.size.height-deckHeight-22)
                                    .offset(y:geometry.size.height-deckHeight-22-15)
                            }
                        }
                }
                .background {
                    GeometryReader {g in
                        ZStack {
                            if launcherLight {SilkWhiteSurface()} else {SilkBlackSurface()}
                            if g.size.width < g.size.height {
                                VStack {Spacer(minLength:0);ConsoleTheme(ivory:true).surface.frame(height:100)}
                                    .ignoresSafeArea(.container,edges:.bottom)
                            }
                        }
                    }
                }
            }
        }
        .background {
            GeometryReader {g in
                if g.size.width < g.size.height {
                    VStack {Spacer(minLength:0);ConsoleTheme(ivory:true).surface.frame(height:100)}
                } else {
                    ConsoleMaterial(ivory:consoleTheme.ivory)
                        .frame(width:g.size.width,height:g.size.height).clipped()
                        .overlay(LinearGradient(colors:[Color.white.opacity(consoleTheme.ivory ? 0.15 : 0.06),.clear,Color.black.opacity(0.10)],startPoint:.topLeading,endPoint:.bottomTrailing))
                }
            }.ignoresSafeArea(.container).allowsHitTesting(false)
        }
        .frame(width:viewport.size.width,height:viewport.size.height)
        .onAppear {viewportPortrait=viewport.size.width<viewport.size.height}
        .onChange(of:viewport.size) {_,size in viewportPortrait=size.width<size.height}
        }
        .overlay(alignment:.bottom) {if let mediaNotice {Text(mediaNotice).font(.system(size:13,weight:.medium)).padding(10).background(.regularMaterial,in:Capsule()).padding(.bottom,20)}}
        .onReceive(NotificationCenter.default.publisher(for:UIApplication.userDidTakeScreenshotNotification)) {_ in saveEmulatorScreenshot()}
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("NukeGodotExited"))) {_ in if model.nativeRuntime != nil {model.recordRuntimeEvent("Native game requested exit; returning home");model.stop()}}
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("NukeThreeFingerScreenshot"))) {_ in if model.gameReady {saveEmulatorScreenshot()}}
        .overlay {if model.exiting {NukeHourTransition().ignoresSafeArea().transition(.opacity)}}
        .alert("结束当前游戏？",isPresented:$confirmHome) {
            Button("继续游戏",role:.cancel) {}
            Button("结束并返回首页",role:.destructive) {editingControls=false;model.stop()}
        } message: {Text("返回前会同步已有存档，请先在游戏内保存进度。")}
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(launcherLight ? .light : .dark)
        .tint(vermilion)
        .fileImporter(isPresented:$picker,allowedContentTypes:[.folder,.zip,UTType(importedAs:"com.nukehour.nukeboy.gba",conformingTo:.data),UTType(importedAs:"com.nukehour.nukeboy.nes",conformingTo:.data)],allowsMultipleSelection:true) { result in
            switch result { case .success(let urls): selectedTab = .home; model.importGames(urls); case .failure(let error): model.error = error.localizedDescription }
        }
        .alert("暂时无法完成",isPresented:Binding(get:{model.error != nil},set:{if !$0 {model.error = nil}})) {
            if let game = model.startupFailureGame {
                Button("启动诊断") { openStartupDiagnostics(game, source: "failure") }
                    .accessibilityIdentifier("startupFailureDiagnostics")
            }
            Button("知道了",role:.cancel) { model.error = nil }
        } message: { Text(model.error ?? "") }
        .fullScreenCover(item: $diagnosticGame) { game in
            NukeLogViewer(games: model.games, selectedGameID: game.id, light: launcherLight, autoStartGame: game)
        }
        .sheet(isPresented:$displayModePresented) {
            displayModeMenu.presentationDetents([.height(290)]).presentationDragIndicator(.visible)
        }
        .fullScreenCover(isPresented:$settingsPresented) {
            NukeSettingsView(model:model,theme:$launcherTheme,prefs:NukeSettingsBindings(
                aspect:$displayAspect,resolution:$outputResolution,handheld:$handheldLayout,arrangement:$handheldArrangement,
                deck:Binding(get:{controlDeckMode},set:{value in
                    controlDeckMode=value
                    if !model.running {homePresentation=value == "keyboard" ? "desktop" : "posters"}
                }),volume:$gameVolume,muted:$gameMuted,performance:$showPerformance,
                joystick:$joystickMode,cursorSpeed:$cursorSpeed,confirm:$confirmAction,
                layout:$buttonLayout,panel:$handheldTheme,lighting:$controlLighting,custom:$customControlsEnabled,mouseModule:$showMouseModule),
                initial:settingsInitialCategory,
                close:{settingsPresented=false},importGames:showImporter,
                editControls:beginControlEditing,
                selectGame:{game,section in
                    guard game.id != model.game?.id else {return}
                    model.destinationSettingsCategory=section;model.destinationTab=LauncherTab.settings.rawValue;model.select(game)
                })
        }
        .onChange(of:model.running) { _, running in UIApplication.shared.isIdleTimerDisabled=running;if !running {confirmHome=false;settingsPresented=false;gameMenuPresented=false;displayModePresented=false;editingControls=false} }
        .onChange(of:model.error) {_,value in if let value {model.recordRuntimeEvent("Error: "+value)}}
        #if DEBUG || INTERNAL_DIAGNOSTICS || targetEnvironment(simulator)
        .onReceive(NotificationCenter.default.publisher(for:Notification.Name("NukeQADisplayMenu"))) {note in
            if let mode=note.userInfo?["mode"] as? String {applyQuickDisplayMode(mode)}
            if let menu=note.userInfo?["menu"] as? String {
                if menu=="gear" {gameMenuPresented=true}
                else {gameMenuPresented=false;DispatchQueue.main.asyncAfter(deadline:.now()+0.35) {displayModePresented=true}}
            }
        }
        #endif

        .onChange(of:model.gameReady) { _, ready in
            if ready {NukeDiagnostics.shared.checkpoint("game screen ready");model.recordRuntimeEvent("Game screen ready")}
            #if targetEnvironment(simulator)
            if ready && ProcessInfo.processInfo.arguments.contains("--qa-home-confirm") {confirmHome=true}
            #endif
        }
        .modifier(RuntimePowerObserver(thermal:$thermalLevel,lowPower:$lowPower))
        .onChange(of:scenePhase) { _, phase in model.arcade?.pause(phase != .active);model.music.setSuspended(phase != .active);if model.nativeRuntime != nil {NukeGodot.setSuspended(phase != .active)};if phase != .active { model.setDirections([]) } }
        .onChange(of:buttonLayout) { _, _ in customControlsEnabled = false }
        .onChange(of:editingControls) { _, _ in model.setDirections([]) }
        .onChange(of:joystickMode) { _, _ in model.setDirections([]) }
        .onChange(of:settingsPresented) { _, presented in if presented {model.setDirections([])} }
        .onChange(of:handheldLayout) { _, _ in model.setDirections([]) }
        .onChange(of:controlDeckMode) {_,_ in
            model.setDirections([]);model.webView?.evaluateJavaScript("window.FJTX4Input?.stop()")
            handheldLayout=true
            if !model.running && !isFC {homePresentation=controlDeckMode == "keyboard" ? "desktop" : "posters"}
        }
        .onChange(of:dividerAdjustmentEnabled) {_,enabled in if !enabled {dividerLiveFraction=nil;dividerDragStart=nil}}
        .onChange(of:handheldArrangement) { _, _ in model.setDirections([]) }
        .onChange(of:model.running) { _, running in if running { controlsVisible = defaultControls } else { editingControls = false } }
        .onAppear {
            controlsVisible = defaultControls
            if !model.preferencesStore.bool(forKey:"portraitFillDefaultsV2") {
                handheldScreenFill=true
                if model.game?.profileID == "rich4" {controlDeckMode="gamepad";handheldLayout=true}
                model.preferencesStore.set(true,forKey:"portraitFillDefaultsV2")
            }
            if !UserDefaults.standard.bool(forKey:"portraitSplit50UnifiedV1") {
                portraitUpperFraction=0.50;manualPortraitHeight=true
                UserDefaults.standard.set(true,forKey:"portraitSplit50UnifiedV1")
            }
            if !UserDefaults.standard.bool(forKey:"portraitHeightDefault50Migrated") {
                if abs(portraitUpperFraction-0.42)<0.0001 {portraitUpperFraction=0.50}
                UserDefaults.standard.set(true,forKey:"portraitHeightDefault50Migrated")
            }
            if let page=model.destinationTab,let tab=LauncherTab(rawValue:page) {
                if tab == .settings {
                    selectedTab = .home;settingsInitialCategory=model.destinationSettingsCategory ?? "display"
                    DispatchQueue.main.asyncAfter(deadline:.now()+0.35) {settingsPresented=true}
                    model.destinationSettingsCategory=nil
                } else {selectedTab=tab}
                model.destinationTab=nil
            }
            guard !model.launchHandled else {return};model.launchHandled=true
            homePresentation="posters"
            if ActiveDiagnostics.shared.needsResume {settingsInitialCategory="help";settingsPresented=true;return}
            if model.resumeSan11Startup() { return }
            if let flag = ProcessInfo.processInfo.arguments.first(where:{$0.hasPrefix("--game=")}),let game=model.games.first(where:{$0.profileID==String(flag.dropFirst(7))}) {model.select(game)}
            #if INTERNAL_DIAGNOSTICS
            if ProcessInfo.processInfo.arguments.contains("--active-probes") {
                settingsInitialCategory="help"; settingsPresented=true
                return
            }
            if let sequence=ProcessInfo.processInfo.arguments.first(where:{$0.hasPrefix("--test-sequence=")}) {
                Task { @MainActor in
                    for profile in sequence.dropFirst("--test-sequence=".count).split(separator:",").map(String.init) {
                        guard let game=model.games.first(where:{$0.profileID==profile}) else {model.recordRuntimeEvent("[sequence] missing "+profile);return}
                        model.select(game);model.start()
                        for _ in 0..<600 {
                            try? await Task.sleep(nanoseconds:100_000_000)
                            if model.gameReady || model.error != nil {break}
                        }
                        guard model.gameReady else {model.recordRuntimeEvent("[sequence] FAILED "+profile);model.stop();return}
                        try? await Task.sleep(nanoseconds:2_000_000_000)
                        if let runtime=model.nativeRuntime {
                            runtime.send(["type":"tap","x":640,"y":360])
                            try? await Task.sleep(nanoseconds:8_000_000_000)
                            runtime.send(["type":"tap","x":640,"y":360])
                            try? await Task.sleep(nanoseconds:3_000_000_000)
                            if let image=try? await runtime.captureFrame(),let data=image.pngData() {try? data.write(to:ArchiveStore.documents.appendingPathComponent("qa-"+profile+".png"))}
                        }
                        model.recordRuntimeEvent("[sequence] PASS "+profile)
                        model.stop()
                        for _ in 0..<100 {
                            try? await Task.sleep(nanoseconds:100_000_000)
                            if !model.running && !model.exiting {break}
                        }
                        guard !model.running else {model.recordRuntimeEvent("[sequence] exit timed out");return}
                    }
                    model.recordRuntimeEvent("[sequence] COMPLETE")
                }
            }
            #endif
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.arguments.contains("--theme=light") {launcherTheme="light"}
            if ProcessInfo.processInfo.arguments.contains("--theme=dark") {launcherTheme="dark"}
            if let flag=ProcessInfo.processInfo.arguments.first(where:{$0.hasPrefix("--library-settings=")}) {let page=String(flag.dropFirst("--library-settings=".count));settingsInitialCategory=page=="resources" ? "games" : page=="guide" ? "help" : "appearance";settingsPresented=true}
            if ProcessInfo.processInfo.arguments.contains("--import-library") {
                let directory=ArchiveStore.documents.appendingPathComponent("Imports")
                model.importGames([directory])
            }
            if let flag = ProcessInfo.processInfo.arguments.first(where:{$0.hasPrefix("--launcher-tab=")}) {
                selectedTab = flag.hasSuffix("resources") ? .resources : flag.hasSuffix("guide") ? .guide : flag.hasSuffix("settings") ? .settings : .home
            }
            if let flag = ProcessInfo.processInfo.arguments.first(where:{$0.hasPrefix("--settings-page=")}) {settingsPage=String(flag.dropFirst("--settings-page=".count))}
            if ProcessInfo.processInfo.arguments.contains("--show-game-menu") {DispatchQueue.main.asyncAfter(deadline:.now()+0.5) {settingsPresented=true}}
            if ProcessInfo.processInfo.arguments.contains("--import-fixture") {
                model.importGame(ArchiveStore.documents.appendingPathComponent("Fixture.zip"))
            } else if ProcessInfo.processInfo.arguments.contains("--autostart"), model.game != nil { DispatchQueue.main.asyncAfter(deadline:.now()+1) { model.start() } }
            #else
            if ProcessInfo.processInfo.arguments.contains("--autostart"), model.game != nil { DispatchQueue.main.asyncAfter(deadline:.now()+1) { model.start() } }
            #endif
        }
    }
    private func showImporter() {
        if settingsPresented {
            settingsPresented=false
            DispatchQueue.main.asyncAfter(deadline:.now()+0.35) {picker=true}
        } else {picker=true}
    }
    private func navigation(compact:Bool,showBrand:Bool=true)->some View {
        HStack {
            if showBrand {NukeBoyBrandLockup(markHeight:24,fontSize:14,ivory:launcherLight)}
            Spacer()
            Button {settingsInitialCategory="appearance";settingsPresented=true} label: {
                Image(systemName:"gearshape").font(.system(size:20,weight:.medium)).frame(width:46,height:44)
            }.buttonStyle(.plain).foregroundStyle(ink.opacity(0.75))
                .background(ink.opacity(0.045),in:Circle()).accessibilityLabel("设置")
        }
    }
    private var startupScreen: some View {
        GameLoadingScreen(title:model.game?.profile.title ?? "NUKE BOY",light:launcherLight,percent:model.launchPercent,stage:model.launchStage,since:model.launchStageSince)
            .ignoresSafeArea().transition(.opacity).accessibilityIdentifier("startupScreen")
    }
    private func home(compact:Bool,dense:Bool) -> some View {
        GamePosterWall(games:model.games,selectedID:model.game?.id,importing:model.importing,progress:model.progress,progressText:model.progressText,launch:{game in model.select(game);model.start()},add:{picker=true},focused:{browsingID=$0.id},diagnose:{openStartupDiagnostics($0, source:"detail")},light:launcherLight)
    }
    private func portraitDivider(height:CGFloat,boundary:CGFloat)->some View {
        Group {
        if dividerAdjustmentEnabled {
        ZStack {
            Rectangle().fill(Color(white:0.15).opacity(0.5)).frame(height:2)
            Capsule().fill(LinearGradient(colors:[Color(white:0.7),Color(white:0.25)],startPoint:.top,endPoint:.bottom))
                .frame(width:64,height:7).shadow(color:.black.opacity(0.22),radius:2,y:1)
        }.frame(maxWidth:.infinity).frame(height:30).contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance:3,coordinateSpace:.global).onChanged {value in
                if dividerDragStart == nil {dividerDragStart=boundary/max(1,height);model.setDirections([])}
                manualPortraitHeight=true
                dividerLiveFraction=min(0.60,max(0.25,(dividerDragStart ?? 0.5)+value.translation.height/max(1,height)))
            }.onEnded {_ in
                if let fraction=dividerLiveFraction {portraitUpperFraction=fraction}
                dividerLiveFraction=nil;dividerDragStart=nil
            })
            .accessibilityElement(children:.ignore).accessibilityLabel("调整屏幕与手柄分界线")
            .accessibilityIdentifier("portraitDivider")
            .accessibilityAdjustableAction {direction in
                manualPortraitHeight=true
                portraitUpperFraction=min(0.60,max(0.25,portraitUpperFraction+(direction == .increment ? 0.01 : -0.01)))
            }
        } else {
            Rectangle().fill(Color(white:0.25).opacity(0.4)).frame(height:1).frame(height:30)
                .allowsHitTesting(false).accessibilityHidden(true)
        }
        }
    }
    private func portraitUpperLimit(in geometry:GeometryProxy) -> CGFloat? {
        guard geometry.size.width < geometry.size.height else {return nil}
        if manualPortraitHeight {return geometry.size.height*min(0.6,max(0.25,dividerLiveFraction ?? portraitUpperFraction))}
        return divisionTop(in:geometry)
    }
    private func divisionTop(in geometry:GeometryProxy) -> CGFloat? {
        guard geometry.size.width < geometry.size.height else {return nil}
        if #available(iOS 27.1,*) {
            // Regions are already in this GeometryReader's local coordinates.
            // Include the flat-screen crease so folding does not move controls abruptly.
            return geometry.reservedRegions(kind:.division,options:[.includeInactive])
                .filter {$0.frame.width > $0.frame.height && $0.frame.maxX>0 && $0.frame.minX<geometry.size.width && $0.frame.minY>0 && $0.frame.minY<geometry.size.height}
                .map {max(0,$0.frame.minY-60)}.min()
        }
        return nil
    }
    private func libraryControllerDeck(height:CGFloat) -> some View {
        ZStack {
            Color.clear.background {RetroControllerDeck().ignoresSafeArea(.container,edges:.bottom)}
            HStack {
                GameJoystick(diameter:100,theme:ConsoleTheme(ivory:true),lighting:controlLighting) {offset in
                    NotificationCenter.default.post(name:Notification.Name("NukeLibraryStick"),object:Double(offset.width))
                }
                Spacer(minLength:24)
                ZStack {
                    consoleButton("X","",color:jade,size:52) {}.offset(x:-36,y:-26)
                    consoleButton("A","进入",color:jade,size:52) {
                        if let game=model.games.first(where:{$0.id == browsingID}) ?? model.game {model.select(game);model.start()}
                    }.offset(x:36,y:-42)
                    consoleButton("Y","",color:jade,size:52) {}.offset(x:-36,y:46)
                    consoleButton("B","设置",color:ink,size:52) {
                        settingsInitialCategory="appearance";settingsPresented=true
                    }.offset(x:36,y:30)
                }.frame(width:140,height:156)
            }.padding(.horizontal,38).padding(.bottom,24)
            NukeBoyBrandLockup(fontSize:11,ivory:true).frame(maxHeight:.infinity,alignment:.bottom).padding(.bottom,height*0.043)
        }.frame(height:height)
            .overlay(alignment:.topTrailing) {
                Button {settingsInitialCategory="appearance";settingsPresented=true} label: {
                    Image(systemName:"gearshape.fill").frame(width:44,height:40)
                }.buttonStyle(ConsoleAuxStyle(tint:consoleTheme.light,enabled:controlLighting))
                    .foregroundStyle(Color(white:0.2)).padding(12).accessibilityLabel("设置")
            }
    }
    private func beginControlEditing() {
        guard !editingControls else {return}
        editOriginalPositions=customPositions.wrappedValue;editOriginalEnabled=customControlsEnabled;editOriginalHandheld=handheldLayout
        model.setDirections([]);controlDeckMode="gamepad";handheldLayout=true;customControlsEnabled=true;gameMenuPresented=false;settingsPresented=false;editingControls=true
    }
    private func saveEmulatorScreenshot() {
        mediaNotice=nil
        Task {
            await Task.yield()
            do {
                if let frame=model.arcade?.view.image {try await BookMediaLibrary.shared.capture(webView:nil,nativeImage:frame)}
                else if let runtime=model.nativeRuntime {let image=try await runtime.captureFrame();try await BookMediaLibrary.shared.capture(webView:nil,nativeView:runtime.controller?.view,nativeImage:image)}
                else {try await BookMediaLibrary.shared.capture(webView:model.webView)}
                mediaNotice="截图已保存到相册"
            }
            catch {mediaNotice="截图保存失败"}
            try? await Task.sleep(nanoseconds:2_000_000_000);mediaNotice=nil
        }
    }
    private func gameGear(theme:ConsoleTheme) -> some View {
        Button {
            if Date() > gearSuppressTapUntil { model.setDirections([]);gameMenuPresented=true }
        } label: {
            Image(systemName:"gearshape.fill").font(.system(size:19,weight:.semibold)).frame(width:44,height:40)
        }.buttonStyle(ConsoleAuxStyle(tint:theme.light,enabled:controlLighting))
            .foregroundStyle(theme.label).accessibilityLabel("设置与返回主页")
            .accessibilityHint("长按编辑虚拟按键").accessibilityIdentifier("gameSettingsMenu")
            .simultaneousGesture(LongPressGesture(minimumDuration:0.6).onEnded { _ in
                gearSuppressTapUntil=Date().addingTimeInterval(0.5);beginControlEditing()
            })
            .sheet(isPresented:$fcPicker) {
                NavigationStack {
                    FCSkinPicker(selection:$handheldTheme).navigationTitle("按键面板皮肤").navigationBarTitleDisplayMode(.inline)
                        .toolbar {Button("完成") {fcPicker=false}.accessibilityIdentifier("fcSkinDone")}
                }.presentationDetents([.medium,.large])
            }
            .confirmationDialog("游戏菜单",isPresented:$gameMenuPresented,titleVisibility:.hidden) {
                if viewportPortrait {
                Button(controlDeckMode == "keyboard" ? "切换为手柄" : (isFC ? "切换为游戏键盘":"切换为 NUKE DESK")) {
                    model.setDirections([]);model.webView?.evaluateJavaScript("window.FJTX4Input?.stop()")
                    handheldLayout=true;controlDeckMode = controlDeckMode == "keyboard" ? "gamepad" : "keyboard"
                }
                }
                Button("显示方式") {model.setDirections([]);displayModePresented=true}
                if isFC {Button("按键面板皮肤") {fcPicker=true}}
                Button("编辑按键布局",action:beginControlEditing)
                Button("设置") {settingsInitialCategory="display";settingsPresented=true}
                Button("返回主页",role:.destructive) {confirmHome=true}
                Button("取消",role:.cancel) {}
            }
    }
    private var quickDisplayMode:String {
        if viewportPortrait {return portraitScreenFill ? "stretch":"window"}
        if handheldLayout {return handheldScreenFill ? "stretch" : "window"}
        return displayAspect == "screen" ? "stretch" : "full"
    }
    private func applyQuickDisplayMode(_ mode:String) {
        model.setDirections([])
        if viewportPortrait {
            portraitScreenFill = mode=="stretch"
            displayModePresented=false
            return
        }
        switch mode {
        case "full":handheldLayout=false;handheldScreenFill=false;displayAspect="original"
        case "window":handheldLayout=true;handheldScreenFill=false;displayAspect="original"
        default:handheldScreenFill=true;displayAspect="screen"
        }
        displayModePresented=false
    }
    private var displayModeMenu:some View {
        VStack(alignment:.leading,spacing:10) {
            Text("显示方式").font(.headline).padding(.bottom,4)
            ForEach(viewportPortrait ? ["window","stretch"]:["full","window","stretch"],id:\.self) { mode in
                Button {applyQuickDisplayMode(mode)} label: {
                    HStack(spacing:14) {
                        Image(systemName:mode == "full" ? "arrow.up.left.and.arrow.down.right" : mode == "window" ? "rectangle.inset.filled" : "arrow.left.and.right.righttriangle.left.righttriangle.right")
                            .font(.system(size:19)).frame(width:28)
                        VStack(alignment:.leading,spacing:3) {
                            Text(mode == "full" ? "全屏" : mode == "window" ? "窗口" : "拉伸").font(.system(size:16,weight:.semibold))
                            Text(mode == "full" ? "保持游戏比例，充分利用显示区域" : mode == "window" ? "保留掌机面板与原始画面比例" : "铺满当前游戏显示区域")
                                .font(.system(size:12)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength:0)
                        Image(systemName:quickDisplayMode == mode ? "checkmark.circle.fill" : "circle").foregroundStyle(quickDisplayMode == mode ? Color.accentColor : Color.secondary.opacity(0.4))
                    }.padding(.horizontal,12).frame(height:56).contentShape(Rectangle())
                }.buttonStyle(.plain).background(Color.primary.opacity(0.045),in:RoundedRectangle(cornerRadius:12))
                    .accessibilityIdentifier("quickDisplay_\(mode)")
            }
        }.padding(20).tint(consoleTheme.light).preferredColorScheme(handheldTheme == "ivory" ? .light : .dark)
    }
    var gameView: some View {
        GeometryReader { geometry in
            let size=geometry.size
            let portrait=size.width<size.height
            let keyboardActive=portrait && controlDeckMode == "keyboard"
            let panelEnabled=handheldLayout || portrait
            let fillScreen=portrait ? portraitScreenFill:handheldScreenFill
            let canvasPreferences=RuntimePreferences(aspect:panelEnabled ? (fillScreen ? "screen" : "original") : displayAspect,volume:preferences.volume,muted:preferences.muted,showPerformance:preferences.showPerformance,resolution:preferences.resolution,powerMode:preferences.powerMode,thermalLevel:thermalLevel,lowPower:lowPower)
            let docked=panelEnabled && (portrait || (keyboardActive || handheldArrangement == "stacked" || (handheldArrangement == "auto" && size.width < size.height*1.1)))
            let bezel:CGFloat=portrait && fillScreen ? 0:(panelEnabled ? 2 : 0)
            let sideMinimum:CGFloat=compactControls ? 132 : 160
            let gameRatio=model.game?.profileID=="pacman" ? CGFloat(224.0/288.0) : model.game?.profile.nativeGodot == true ? CGFloat(16.0/9.0) : CGFloat(4.0/3.0)
            let divisionY=docked ? min(size.height-180,(portraitUpperLimit(in:geometry) ?? size.height*(keyboardActive && size.height<480 ? 0.35 : 0.5))) : size.height
            let hingeHeight:CGFloat=docked ? (portrait ? 44 : 20) : 0
            let screenRegionHeight=docked ? max(1,divisionY-hingeHeight/2) : size.height
            let controlTop=docked ? divisionY+hingeHeight/2 : 0
            let gameHeight=panelEnabled ? (docked ? (fillScreen ? max(1,screenRegionHeight-bezel*2) : min(size.width/gameRatio,max(1,screenRegionHeight-bezel*2))) : min(size.height-bezel*2,max(120,(size.width-sideMinimum*2-bezel*2)/gameRatio))) : size.height
            let gameWidth=panelEnabled ? (docked && fillScreen ? size.width-bezel*2 : min(size.width-bezel*2,gameHeight*gameRatio)) : size.width
            let railHeight=docked ? max(0,size.height-controlTop) : size.height
            let remaining=panelEnabled ? max(0,size.width-gameWidth-bezel*2) : 0
            let rightWidth=docked ? size.width*0.58 : (panelEnabled ? remaining/2 : 0)
            let leftWidth=docked ? size.width-rightWidth : remaining-rightWidth
            let railY=docked ? controlTop+railHeight/2 : size.height/2
            // Keep this representable at the same structural identity when a fold resizes the scene.
            ZStack(alignment:.topLeading) {
                if isFC && panelEnabled && !keyboardActive {
                    FCShell(skin:fcSkin).frame(width:size.width,height:size.height).ignoresSafeArea()
                } else if docked {
                    ConsoleMaterial(ivory:keyboardActive ? consoleTheme.ivory : true)
                        .frame(width:size.width,height:screenRegionHeight).clipped().allowsHitTesting(false)
                }
                if panelEnabled && !docked {
                    RoundedRectangle(cornerRadius:9)
                        .fill(LinearGradient(colors:consoleTheme.ivory ? [Color(white:0.57),Color(white:0.88),Color(white:0.69)] : [Color(white:0.24),Color(white:0.07),Color(white:0.18)],startPoint:.topLeading,endPoint:.bottomTrailing))
                        .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(Color.white.opacity(0.24),lineWidth:0.7))
                        .shadow(color:.black.opacity(0.30),radius:3,y:2)
                        .frame(width:gameWidth+bezel*2+10,height:gameHeight+bezel*2+10)
                        .position(x:size.width/2,y:size.height/2).allowsHitTesting(false)
                }
                if docked && !keyboardActive {
                    Color.clear.frame(width:size.width,height:railHeight)
                        .background {if isFC {FCShell(skin:fcSkin).ignoresSafeArea(.container,edges:.bottom)} else {RetroControllerDeck().ignoresSafeArea(.container,edges:.bottom)}}
                        .position(x:size.width/2,y:railY)
                    NukeBoyBrandLockup(markHeight:19,fontSize:11,ivory:isFC ? fcSkin.pale:true)
                        .position(x:size.width/2,y:controlTop+railHeight*0.957-7)
                        .allowsHitTesting(false)

                }
                if panelEnabled && !keyboardActive {
                    consoleRail(left:true,width:leftWidth,height:railHeight,retro:docked).frame(width:leftWidth,height:railHeight)
                        .position(x:leftWidth/2,y:railY)
                }
                Group {
                    if model.game?.profile.arcade == true {
                        if let machine=model.arcade {
                            ArcadeScreen(runtime:machine,prefs:canvasPreferences)
                                .overlay(alignment:.topLeading) {if canvasPreferences.showPerformance {Text(String(format:"%.0f FPS · 街机",model.nativeFPS)).font(.caption2).padding(4).background(.black.opacity(0.65)).foregroundStyle(.white)}}
                        } else {Color.black}
                    } else if model.game?.profile.nativeGodot == true {NativeGodotView(model:model,preferences:canvasPreferences).id(model.nativeRuntime?.directory.path ?? "preparing").overlay(alignment:.topLeading) {if canvasPreferences.showPerformance {Text(String(format:"%.0f FPS · Godot",model.nativeFPS)).font(.system(size:10,design:.monospaced)).padding(6).background(.black.opacity(0.65)).foregroundStyle(.white).allowsHitTesting(false)}}}
                    else {GameWebView(model:model,preferences:canvasPreferences)}
                }.frame(width:gameWidth,height:gameHeight)
                    .background(.black).clipped().allowsHitTesting(!editingControls && dividerDragStart == nil).padding(bezel)
                    .background(LinearGradient(colors:[Color(white:0.29),Color(white:0.035),Color(white:0.12)],startPoint:.topLeading,endPoint:.bottomTrailing))
                    .overlay(Rectangle().strokeBorder(.white.opacity(bezel>0 ? 0.22 : 0),lineWidth:0.5).allowsHitTesting(false))
                    .position(x:docked ? size.width/2 : leftWidth+gameWidth/2+bezel,y:docked ? (fillScreen ? gameHeight/2+bezel : screenRegionHeight/2) : size.height/2)
                if panelEnabled && !keyboardActive {
                    consoleRail(left:false,width:rightWidth,height:railHeight,retro:docked).frame(width:rightWidth,height:railHeight)
                        .position(x:size.width-rightWidth/2,y:railY)
                }
                if panelEnabled && keyboardActive {
                    Group {
                        if isFC,let profile=model.game?.profileID {
                            ConsoleKeyboard(profile:profile,key:model.setVirtualKey,skin:fcSkin)
                        } else {
                        LaptopKeyboardDeck(ivory:consoleTheme.ivory,key:{name,code,down in
                            if name == "Escape" {if down {model.setDirections([]);confirmHome=true}} else {model.setVirtualKey(name,code,down)}
                        },move:model.movePointer,click:model.mouseClick,wheel:model.mouseWheel)
                        }
                    }
                        .frame(width:size.width,height:railHeight)
                        .position(x:size.width/2,y:railY)
                }
                if panelEnabled && !docked && railHeight >= 430 {
                    NukeBoyBrandLockup(fontSize:11,ivory:consoleTheme.ivory)
                        .position(x:size.width/2,y:size.height-(size.height-gameHeight)/4)
                        .allowsHitTesting(false)
                }
                if docked {
                    MechanicalHinge(ivory:keyboardActive || isFC ? consoleTheme.ivory : true)
                        .frame(width:size.width,height:hingeHeight).position(x:size.width/2,y:divisionY)
                }
                if docked && !editingControls {
                    portraitDivider(height:size.height,boundary:divisionY)
                        .position(x:size.width/2,y:divisionY)
                }
                if !editingControls {
                    gameGear(theme:docked && !isFC ? ConsoleTheme(ivory:true) : consoleTheme)
                        .position(x:size.width-36,y:docked && !keyboardActive ? controlTop+30 : 30)
                }
                if !model.gameReady {
                    Color(white:launcherLight ? 0.94 : 0.055).ignoresSafeArea()
                    GameLoadingScreen(title:model.game?.profile.title ?? "NUKE BOY",light:launcherLight,percent:model.launchPercent,stage:model.launchStage,since:model.launchStageSince)
                        .frame(width:size.width,height:screenRegionHeight)
                        .position(x:size.width/2,y:screenRegionHeight/2)
                        .allowsHitTesting(false).accessibilityIdentifier("startupScreen")
                }
            }.frame(width:size.width,height:size.height)
                .background {
                    DeckModeSwipe(regions:docked ? [CGRect(x:0,y:controlTop,width:size.width,height:railHeight)] : [CGRect(x:0,y:0,width:leftWidth,height:size.height),CGRect(x:size.width-rightWidth,y:0,width:rightWidth,height:size.height)],enabled:portrait && panelEnabled && model.gameReady && !editingControls) {right in
                        controlDeckMode=controlDeckMode == "keyboard" ? "gamepad" : "keyboard"
                    }
                }
                .onChange(of:size) {_,_ in model.setDirections([]);dividerLiveFraction=nil;dividerDragStart=nil}
        }
        .background {
            GeometryReader {g in
                if g.size.width < g.size.height {ConsoleTheme(ivory:true).surface.ignoresSafeArea()}
            }
        }
        .ignoresSafeArea(.container)
        .defersSystemGestures(on:.all)
        .overlay(alignment:.top) {
            if editingControls {
                VStack(spacing:8) {
                    Text("按键编辑").font(.headline)
                    Text("拖动按键或摇杆 · 点选后调整大小").font(.caption)
                    HStack {
                        Button("恢复默认位置") { customPositions.wrappedValue = "" }.accessibilityIdentifier("resetControlPositions")
                        Button("取消") {
                            customPositions.wrappedValue=editOriginalPositions;customControlsEnabled=editOriginalEnabled
                            handheldLayout=editOriginalHandheld;editingControls=false
                        }.accessibilityIdentifier("cancelControlEditing")
                        Button("保存布局") {editingControls=false}.accessibilityIdentifier("finishControlEditing")
                    }.buttonStyle(.borderedProminent)
                }.padding(12).foregroundStyle(.white).background(.black.opacity(0.85),in:RoundedRectangle(cornerRadius:14)).padding(.top,12)
            }
        }
    }

    private func consoleRail(left:Bool,width:CGFloat,height:CGFloat,retro:Bool=false) -> some View {
        let railTheme=retro ? ConsoleTheme(ivory:true) : consoleTheme
        let leading:CGFloat = 12
        let trailing:CGFloat = 12
        let diameter=min(112,max(60,width-leading-trailing))
        return VStack(spacing:0) {
          if left && model.game?.profileID == "mm7" {
            HStack(spacing:6) {
                Button("跳跃") {model.key("x",88)}
                Button("暂停") {model.key("Escape",27)}
            }.font(.system(size:10,weight:.semibold)).buttonStyle(.bordered).padding(.top,46)
          }
          Group {
          if model.game?.profile.gba == true || model.game?.profile.fc == true || model.game?.profile.arcade == true {
              FCConsoleRail(arcade:(model.game?.profile.gba == true || model.game?.profile.arcade == true) ? model.game?.profileID:nil,left:left,width:width,height:height,skin:fcSkin,lighting:controlLighting,editing:editingControls,positions:customPositions,joystick:model.moveJoystick,button:model.fcButton)
          } else if customControlsEnabled {
            VStack(spacing:left ? 0 : 16) {
            EditableConsoleRail(left:left,width:width,height:left ? height : height-(showMouseModule ? 100 : 0),leading:leading,trailing:trailing,theme:railTheme,lighting:controlLighting,rpg:model.game?.profileID == "mm7",primaryLabel:model.game?.profileID == "mm7" ? "法术" : model.game?.profile.primaryAction == "portrait" ? "掷骰" : "左键",editing:editingControls,positions:customPositions,joystickChange:model.moveJoystick,action:{ id in
                guard !editingControls else { return }
                switch id {
                case "A": model.confirm()
                case "X": model.rollDice()
                case "B": model.cancelGameAction()
                case "Y": model.alternateGameAction()
                case "settings": model.setDirections([]);settingsInitialCategory="display";settingsPresented = true
                case "home": model.setDirections([]);confirmHome=true
                default: model.rightClick.toggle();model.webView?.evaluateJavaScript("window.FJTX4Input?.right(\(model.rightClick))")
                }
            })
            if !left && showMouseModule { mouseModule.frame(height:64).padding(.horizontal,12).padding(.bottom,20) }
            }
          } else {
          VStack(spacing:8) {
            if left {
                Color.clear.frame(height:32)
                Spacer(minLength:2)
                GameJoystick(diameter:diameter,theme:railTheme,lighting:controlLighting,change:model.moveJoystick)
                Text(model.game?.profileID == "mm7" ? "移动 / 转向" : joystickMode == "cursor" ? "光标" : "地图 / 方向").font(.system(size:10,weight:.medium)).foregroundStyle(railTheme.label.opacity(0.45))
                Spacer(minLength:2)
                Color.clear.frame(height:40)
            } else {
                if buttonLayout != "column" {Color.clear.frame(height:24)}
                let d = min(compactControls ? 56.0 : 66.0,max(44,(width-24)/3.04))
                let gap = d*1.02
                ZStack {
                    consoleButton("X",model.game?.profileID == "mm7" ? "法术" : model.game?.profile.primaryAction == "portrait" ? "掷骰" : "左键",color:vermilion,size:d) { model.rollDice() }.offset(controlOffset(0,size:d,gap:gap))
                    consoleButton("A",model.game?.profileID == "mm7" ? "攻击" : "确认",color:jade,size:d) { model.confirm() }.offset(controlOffset(1,size:d,gap:gap))
                    consoleButton("B",model.game?.profileID == "mm7" ? "互动" : "返回",color:ink,size:d) { model.cancelGameAction() }.offset(controlOffset(2,size:d,gap:gap))
                    consoleButton("Y",model.game?.profileID == "mm7" ? "回合" : "切换",color:jade,size:d) { model.alternateGameAction() }.offset(controlOffset(3,size:d,gap:gap))
                }.frame(maxWidth:.infinity).frame(maxHeight:.infinity)
                if showMouseModule {mouseModule.frame(height:64)}
            }
          }.padding(.leading,leading).padding(.trailing,trailing).padding(.vertical,12)
          }
          }
        }.frame(width:width,height:height)
            .overlay(alignment:.top) {
                if left && !retro && height < 430 {
                    NukeBoyBrandLockup(markHeight:19,fontSize:9,ivory:railTheme.ivory)
                        .padding(.top,11).padding(.leading,leading).padding(.trailing,trailing)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment:.bottom) {
                if !retro {HandheldSpeakerGrille(ivory:railTheme.ivory).padding(.bottom,showMouseModule && !left ? 5 : 22)}
            }
            .contentShape(Rectangle())

    }
    private var mouseModule: some View {
        ConsoleMouseModule(theme:consoleTheme,lighting:controlLighting,click:model.mouseClick,wheel:model.mouseWheel)
            .allowsHitTesting(!editingControls)
    }
    private func controlOffset(_ index:Int,size:CGFloat,gap:CGFloat) -> CGSize {
        switch buttonLayout {
        case "slanted":
            // Keep legends upright; lift the right column by 24pt along the thumb's natural sweep.
            let half=(size+20)/2
            return [CGSize(width:-half,height:-half+12),CGSize(width:half,height:-half-12),CGSize(width:half,height:half-12),CGSize(width:-half,height:half+12)][index]
        case "grid":
            // X / A, Y / B. Explicit 20pt spacing between separate touch targets.
            let positions=[CGSize(width:-(size+20)/2,height:-(size+20)/2),CGSize(width:(size+20)/2,height:-(size+20)/2),CGSize(width:(size+20)/2,height:(size+20)/2),CGSize(width:-(size+20)/2,height:(size+20)/2)]
            return positions[index]
        case "column": return CGSize(width:0,height:(CGFloat(index)-1.5)*(size+16))
        default: return [CGSize(width:0,height:-gap),CGSize(width:gap,height:0),CGSize(width:0,height:gap),CGSize(width:-gap,height:0)][index]
        }
    }
    private func consoleButton(_ letter:String,_ title:String,color:Color,size:CGFloat,action:@escaping()->Void) -> some View {
        Button(action:action) {
            VStack(spacing:0) {
                Text(letter).font(.system(size:size*0.39,weight:.black,design:.rounded))
                if showChineseButtonLabels && !title.isEmpty {Text(title).font(.system(size:10,weight:.semibold))}
            }.foregroundStyle(.white.opacity(0.92)).frame(width:size,height:size).contentShape(Circle())
                .background(LinearGradient(colors:[Color(white:0.24),Color(white:0.08)],startPoint:.topLeading,endPoint:.bottomTrailing),in:Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.22),lineWidth:1))
                .shadow(color:.black.opacity(0.35),radius:2,y:3)
        }.buttonStyle(ConsoleFaceStyle(tint:consoleTheme.light,enabled:controlLighting)).accessibilityLabel(title.isEmpty ? letter : title).accessibilityIdentifier("console_\(letter)")
    }
    func keyButton(_ title:String,_ key:String,_ code:Int) -> some View { Button(title) { model.key(key,code) }.accessibilityIdentifier("key\(code)") }
}

// FC input uses held edges, unlike PC mouse-click actions. X/Y are Select/Start.
private enum FCSkin:String,CaseIterable {
    case carbon,polar,indigo,classic,split,night,ice,rally
    var name:String {
        switch self {
        case .carbon:return "曜石黑 · Xbox"
        case .polar:return "极地白 · PS5"
        case .indigo:return "晶透紫 · GBA"
        case .classic:return "红白机 · 经典"
        case .split:return "霓虹双色 · Switch"
        case .night:return "午夜街机"
        case .ice:return "冰川晶透"
        case .rally:return "竞速黄"
        }
    }
    var pale:Bool {[.classic,.polar,.rally,.ice].contains(self)}
    func rgb(_ value:Int)->Color {
        Color(red:Double(value>>16)/255,green:Double(value>>8 & 255)/255,blue:Double(value & 255)/255)
    }
    var colors:[Color] {
        let values:[Int]
        switch self {
        case .carbon:values=[0x33363b,0x191c1f,0x0d1013]
        case .polar:values=[0xffffff,0xe6eaf1,0xaeb6c3]
        case .indigo:values=[0x7564dc,0x403690,0x25205c]
        case .split:values=[0x34363c,0x17191d,0x101115]
        case .classic:values=[0xfff5db,0xece0c5,0xdac9aa]
        case .night:values=[0x343447,0x151321,0x252239]
        case .ice:values=[0xd9f9ff,0x86cce1,0x5997c5]
        case .rally:values=[0xffdb55,0xffb11f,0xe8800b]
        }
        return values.map(rgb)
    }
    var accent:Color {
        switch self {
        case .carbon:return rgb(0x93ed49)
        case .polar:return rgb(0x096bfd)
        case .indigo:return rgb(0xbac0ff)
        case .split:return rgb(0x4cdef6)
        case .classic:return rgb(0x9b1634)
        case .night:return rgb(0xff4076)
        case .ice:return rgb(0x1462aa)
        case .rally:return rgb(0x20242b)
        }
    }
    var glow:Color {
        switch self {
        case .classic:return rgb(0xff502c)
        case .night:return rgb(0x57ffef)
        case .ice:return .white
        case .rally:return rgb(0xfff39d)
        case .indigo:return rgb(0x8efbff)
        case .polar:return rgb(0x218cff)
        default:return accent
        }
    }
    func cap(_ key:String)->Color {
        let action=["A","B","C"].contains(key)
        switch self {
        case .carbon,.split:return rgb(0x202328)
        case .polar:return key.count>1 ? rgb(0x222733):rgb(0xe5eaf4)
        case .indigo:return action ? rgb(0xd22475):rgb(0xc3c7dc)
        case .classic:return action ? rgb(0xb31232):rgb(0x272326)
        case .ice:return key=="B" ? rgb(0x138696):rgb(0x34678d)
        case .night:return key=="B" ? rgb(0x684ce3):key.count>1 ? rgb(0x323136):accent
        case .rally:return key=="B" ? rgb(0xb73214):accent
        }
    }
    func ink(_ key:String)->Color {
        if self == .carbon {
            switch key {case "A":return rgb(0x96eb53);case "B":return rgb(0xff6257);case "C":return rgb(0x5fb5ff);default:break}
        }
        if self == .polar && key.count==1 {return rgb(0x384255)}
        if self == .indigo && !["A","B","C"].contains(key) {return rgb(0x302b58)}
        return .white
    }
    var theme:ConsoleTheme {ConsoleTheme(highlight:glow,ivory:pale)}
}

private struct DeckInset:Shape {
    func path(in r:CGRect)->Path {
        var p=Path()
        p.move(to:CGPoint(x:r.width*0.28,y:0))
        p.addCurve(to:CGPoint(x:r.width*0.48,y:r.height*0.36),control1:CGPoint(x:r.width*0.37,y:r.height*0.03),control2:CGPoint(x:r.width*0.37,y:r.height*0.36))
        p.addLine(to:CGPoint(x:r.width*0.52,y:r.height*0.36))
        p.addCurve(to:CGPoint(x:r.width*0.72,y:0),control1:CGPoint(x:r.width*0.63,y:r.height*0.36),control2:CGPoint(x:r.width*0.63,y:r.height*0.03))
        p.closeSubpath()
        return p
    }
}

private struct DeckCap:View {
    let skin:FCSkin
    let label:String
    let w:CGFloat
    let h:CGFloat
    let pressed:Bool
    let lighting:Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var action:Bool {["A","B","C"].contains(label)}
    private var arrow:Bool {["←","↑","↓","→"].contains(label)}
    private var lamp:Color {
        if skin == .carbon && action {return skin.ink(label)}
        if skin == .split && (action || label=="R") {return skin.rgb(0xff644c)}
        return skin.glow
    }
    var body:some View {
        let pill=action || (skin == .split && arrow) || label.count>1
        let form=RoundedRectangle(cornerRadius:pill ? h/2 : h*0.24,style:.continuous)
        let lit=pressed && lighting
        let depth=min(h*0.083,5)
        ZStack {
            form.fill(.black.opacity(0.83))
                .overlay(form.strokeBorder(.white.opacity(0.22),lineWidth:1))
                .shadow(color:.white.opacity(0.35),radius:0.6,y:1)
            form.strokeBorder(lit ? lamp:Color.clear,lineWidth:2)
                .shadow(color:lit ? lamp:.clear,radius:6)
                .shadow(color:lit ? lamp:.clear,radius:12)
            ZStack {
                form.fill(skin.cap(label)).shadow(color:.black.opacity(0.76),radius:pressed ? 0:1,y:pressed ? 0:depth)
                form.fill(LinearGradient(colors:[.white.opacity(0.28),.white.opacity(0.025),.clear,.black.opacity(0.19)],startPoint:.topLeading,endPoint:.bottom))
                form.strokeBorder(LinearGradient(colors:[.white.opacity(0.53),.white.opacity(0.05),.black.opacity(0.4)],startPoint:.top,endPoint:.bottom),lineWidth:1)
                Text(label).font(.system(size:min(label.count>1 ? 16:30,h*(label.count>1 ? 0.37:0.45)),weight:.bold,design:skin == .classic ? .default:.rounded))
                    .foregroundStyle(skin.ink(label)).lineLimit(1).minimumScaleFactor(0.55).padding(.horizontal,3)
                    .shadow(color:lit ? lamp:.clear,radius:4)
            }
            .padding(max(2,h*0.063))
            .scaleEffect(pressed && !reduce ? 0.94:1)
            .offset(y:pressed || reduce ? 0:-depth*0.65)
        }
        .frame(width:w,height:h)
        .animation(reduce ? nil:pressed ? .easeOut(duration:0.055):.spring(response:0.24,dampingFraction:0.64),value:pressed)
    }
}

private struct FCShell:View {
    private static let indigo:UIImage? = Bundle.main.url(forResource:"indigo-shell",withExtension:"png",subdirectory:"Web/art").flatMap {UIImage(contentsOfFile:$0.path)}
    let skin:FCSkin
    var body:some View {
        ZStack {
            LinearGradient(colors:skin.colors,startPoint:.topLeading,endPoint:.bottomTrailing)
            switch skin {
            case .carbon:
                LinearGradient(colors:[.clear,.black.opacity(0.28),.clear],startPoint:.leading,endPoint:.trailing)
                VStack {
                    Capsule().fill(skin.accent.opacity(0.82)).frame(width:54,height:2).shadow(color:skin.accent,radius:5)
                    Spacer()
                }
            case .polar:
                DeckInset().fill(Color(white:0.1))
                    .overlay(DeckInset().stroke(skin.glow,lineWidth:2).shadow(color:skin.glow,radius:4))
            case .indigo:
                if let texture=Self.indigo {
                    Image(uiImage:texture).resizable().opacity(0.84)
                        .frame(maxWidth:.infinity,maxHeight:.infinity)
                }
            case .split:
                LinearGradient(colors:[0x04c8e5,0x159aca,0x496eab,0x93679b,0xef5264,0xff493d].map(skin.rgb),
                               startPoint:UnitPoint(x:0.04,y:0.35),endPoint:UnitPoint(x:0.96,y:0.65))
                EllipticalGradient(colors:[.white.opacity(0.14),.clear],center:.topLeading,endRadiusFraction:0.86)
            case .classic:
                VStack(spacing:3) {
                    Rectangle().fill(skin.accent).frame(height:14)
                    Rectangle().fill(skin.accent).frame(height:2)
                    Spacer(minLength:0)
                    Rectangle().fill(skin.accent).frame(height:6)
                }
            case .night:
                EllipticalGradient(colors:[skin.accent.opacity(0.16),.clear],center:.bottomTrailing,endRadiusFraction:0.78)
            case .ice:
                ForEach(0..<3,id:\.self) {i in
                    RoundedRectangle(cornerRadius:CGFloat(26-i*4)).strokeBorder(.white.opacity(0.32),lineWidth:i==0 ? 3:1).padding(CGFloat(5+i*5))
                }
                LinearGradient(colors:[.white.opacity(0.36),.clear,.white.opacity(0.2),.clear],startPoint:.topLeading,endPoint:.bottom)
            case .rally:
                EllipticalGradient(colors:[skin.rgb(0xffed94),skin.rgb(0xffcb32),skin.rgb(0xf3990e)],center:UnitPoint(x:0.38,y:0.16),endRadiusFraction:0.91)
                LinearGradient(colors:[.white.opacity(0.12),.clear,.orange.opacity(0.18)],startPoint:.topLeading,endPoint:.bottomTrailing)
            }
        }.clipped().overlay(LinearGradient(colors:[.white.opacity(0.24),.clear,.clear,.black.opacity(0.15)],startPoint:.top,endPoint:.bottom))
        .allowsHitTesting(false)
    }
}

private struct FCSkinPicker:View {
    @Binding var selection:String
    var body:some View {
        ScrollView {
            LazyVGrid(columns:[GridItem(.adaptive(minimum:142),spacing:12)],spacing:14) {
                ForEach(FCSkin.allCases,id:\.self) {skin in
                    let active=(FCSkin(rawValue:selection) ?? .classic)==skin
                    Button {
                        selection=skin.rawValue
                    } label:{
                        VStack(spacing:7) {
                            ZStack {
                                FCShell(skin:skin)
                                HStack {
                                    Image(systemName:"plus").font(.system(size:36,weight:.black)).foregroundStyle(Color(white:0.16)).shadow(radius:2,y:2)
                                    Spacer()
                                    ForEach(["B","A"],id:\.self) {key in
                                        DeckCap(skin:skin,label:key,w:25,h:25,pressed:false,lighting:false).offset(y:key=="A" ? -5:5)
                                    }
                                }.padding(.horizontal,16)
                            }.frame(height:80).clipShape(RoundedRectangle(cornerRadius:14))
                            HStack {Text(skin.name);Spacer();Image(systemName:active ? "checkmark.circle.fill":"circle").opacity(active ? 1:0.3)}
                                .font(.subheadline.bold())
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityValue(active ? "selected":"idle").accessibilityIdentifier("fcSkin_"+skin.rawValue)
                }
            }.padding(16)
        }
    }
}

private struct FCArrowPad:View {
    let size:CGFloat
    let skin:FCSkin
    let lighting:Bool
    let change:(CGSize)->Void
    @State private var vector=CGSize.zero
    @Environment(\.scenePhase) private var phase
    private func send(_ v:CGSize) {
        guard v != vector else {return}
        if v != .zero {KeyFeedback.tap()}
        vector=v;change(v)
    }
    var body:some View {
        ZStack {
            Circle().fill(.black.opacity(0.16)).overlay(Circle().strokeBorder(.white.opacity(0.26),lineWidth:2))
            Image(systemName:"plus").resizable().fontWeight(.black).foregroundStyle(LinearGradient(colors:[Color(white:0.31),Color(white:0.07)],startPoint:.top,endPoint:.bottom)).padding(size*0.055).shadow(color:.black.opacity(0.55),radius:2,y:4)
            ForEach(0..<4,id:\.self) {i in
                let on=[-vector.height,vector.width,vector.height,-vector.width][i]>0
                Image(systemName:"triangle.fill").font(.system(size:size*0.084)).foregroundStyle(on && lighting ? skin.glow:.white.opacity(0.52))
                    .offset(y:-size*0.32).rotationEffect(.degrees(Double(i)*90))
            }
            Circle().fill(.black.opacity(0.28)).frame(width:size*0.15,height:size*0.15)
        }.frame(width:size,height:size)
        .overlay(Circle().strokeBorder(vector != .zero && lighting ? skin.glow:.clear,lineWidth:2).shadow(color:skin.glow,radius:5))
        .scaleEffect(vector == .zero ? 1:0.965).animation(.easeOut(duration:0.09),value:vector)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance:0).onChanged {v in
            let x=v.location.x-size/2,y=v.location.y-size/2
            let limit=max(size*0.08,max(abs(x),abs(y))*0.42)
            send(CGSize(width:abs(x)<limit ? 0:(x>0 ? 1:-1),height:abs(y)<limit ? 0:(y>0 ? 1:-1)))
        }.onEnded {_ in send(.zero)})
        .onChange(of:phase){_,p in if p != .active {send(.zero)}}.onDisappear {send(.zero)}
        .accessibilityElement(children:.ignore).accessibilityLabel("FC 十字方向键")
    }
}
private struct FCConsoleRail:View {
    let arcade:String?
    let left:Bool
    let width:CGFloat
    let height:CGFloat
    let skin:FCSkin
    private var theme:ConsoleTheme {skin.theme}
    let lighting:Bool
    let editing:Bool
    @Binding var positions:String
    let joystick:(CGSize)->Void
    let button:(String,Bool)->Void
    @State private var selected:String?
    @State private var origins:[String:CGPoint]=[:]
    private var controls:[String] {
        if arcade=="gba" {return left ? ["joystick","L"]:["A","B","R","Select","Start"]}
        if left {return ["joystick"]}
        if let arcade {
            switch arcade {
            case "pacman":return ["投币","开始"]
            case "dino","wof","wofa":return ["A","B","投币","开始"]
            default:return ["A","B","C","投币","开始"]
            }
        }
        return ["A","B","Select","Start"]
    }
    private var saved:[String:ControlPosition] {(try? JSONDecoder().decode([String:ControlPosition].self,from:Data(positions.utf8))) ?? [:]}
    private func fallback(_ id:String)->ControlPosition {
        if arcade=="gba" {
            switch id {
            case "L","R":return ControlPosition(x:0.5,y:0.13)
            case "A":return ControlPosition(x:0.72,y:0.42)
            case "B":return ControlPosition(x:0.28,y:0.53)
            case "joystick":return ControlPosition(x:0.5,y:0.59)
            default:return ControlPosition(x:id=="Select" ? 0.28:0.72,y:0.84)
            }
        }
        switch id {case "joystick":return ControlPosition(x:0.5,y:0.5)
        case "A":return ControlPosition(x:0.72,y:arcade == nil ? 0.34:0.29)
        case "B":return ControlPosition(x:0.28,y:arcade == nil ? 0.49:0.44)
        case "C":return ControlPosition(x:0.72,y:0.55)
        case "投币","Select":return ControlPosition(x:0.28,y:arcade=="pacman" ? 0.57:0.79)
        default:return ControlPosition(x:0.72,y:arcade=="pacman" ? 0.43:0.79)}
    }
    private func diameter(_ id:String)->CGFloat {min(max(38,width-12),max(32,(id == "joystick" ? min(100,width-24):min(58,width*0.36))*(saved[id]?.scale ?? 1)))}
    private func point(_ id:String)->CGPoint {let p=saved[id] ?? fallback(id),r=diameter(id)/2+6;return CGPoint(x:min(max(r,width-r),max(r,p.x*width)),y:min(max(r,height-r),max(r,p.y*height)))}
    private func save(_ id:String,_ p:ControlPosition) {var all=saved;all[id]=p;if let data=try? JSONEncoder().encode(all),let text=String(data:data,encoding:.utf8){positions=text}}
    var body:some View {
        ZStack {
            ForEach(controls,id:\.self) {id in
                Group {
                    if id == "joystick" && (skin == .classic || skin == .indigo || skin == .rally) {
                        FCArrowPad(size:diameter(id),skin:skin,lighting:lighting,change:joystick)
                    } else if id == "joystick" {GameJoystick(diameter:diameter(id),theme:theme,lighting:lighting,change:joystick)}
                    else {FCHeldButton(name:id,diameter:diameter(id),skin:skin,lighting:lighting,change:{button(id,$0)})}
                }.allowsHitTesting(!editing)
                    .overlay {if editing {Circle().strokeBorder(theme.light,lineWidth:1).contentShape(Circle()).gesture(DragGesture(minimumDistance:0).onChanged {value in
                        selected=id;let origin=origins[id] ?? point(id);origins[id]=origin
                        let r=diameter(id)/2+6,x=min(max(r,width-r),max(r,origin.x+value.translation.width)),y=min(max(r,height-r),max(r,origin.y+value.translation.height))
                        save(id,ControlPosition(x:x/max(1,width),y:y/max(1,height),scale:saved[id]?.scale))
                    }.onEnded {_ in origins[id]=nil})}}
                    .frame(width:diameter(id),height:diameter(id)).position(point(id))
            }
            if editing,let selected {Slider(value:Binding(get:{saved[selected]?.scale ?? 1},set:{value in var p=saved[selected] ?? fallback(selected);p.scale=value;save(selected,p)}),in:0.65...1.5).frame(width:max(40,width-24)).position(x:width/2,y:height-18)}
        }.frame(width:width,height:height)
    }
}
private struct FCHeldButton:View {
    let name:String
    let diameter:CGFloat
    let skin:FCSkin
    let lighting:Bool
    let change:(Bool)->Void
    @State private var held=false
    @Environment(\.scenePhase) private var phase
    private func set(_ value:Bool) {guard value != held else{return};held=value;change(value);if value {KeyFeedback.tap()}}
    var body:some View {
        let aux=name.count>1
        let h=aux ? max(24,diameter*0.48):diameter
        DeckCap(skin:skin,label:name,w:diameter,h:h,pressed:held,lighting:lighting)
            .background(Color.clear)
            .frame(width:diameter,height:diameter).contentShape(Circle())
            .gesture(DragGesture(minimumDistance:0).onChanged {_ in set(true)}.onEnded {_ in set(false)})
            .onChange(of:phase) {_,p in if p != .active {set(false)}}.onDisappear {set(false)}
            .accessibilityElement(children:.ignore).accessibilityLabel("FC "+name).accessibilityValue(skin.name).accessibilityIdentifier("fc_"+name).accessibilityAddTraits(.isButton)
            .accessibilityAction {set(true);DispatchQueue.main.asyncAfter(deadline:.now()+0.12){set(false)}}
    }
}

private enum PosterArtwork {
    // Every supported game needs its own original generated cover; never borrow another game's art.
    static let coverNames = [
        "pacman":"poster-arcade-pacman",
        "mslug":"poster-arcade-mslug",
        "dino":"poster-arcade-dino",
        "dynwar":"poster-arcade-dynwar",
        "wof":"poster-arcade-wof",
        "wofa":"poster-arcade-wof",
        "gba":"poster-gba-platform-v1",
        "fc":"poster-fc-platform-v1",
        "fjtx4":"poster-fjtx4-v1",
        "rich4":"poster-rich4-v1",
        "san11pk":"poster-san11pk-v4",
        "san9pk":"poster-san9pk-v1",
        "m3k4196":"poster-m3k4196-v1",
        "m3k41hd":"poster-m3k41hd-v1",
        "mm7":"poster-mm7-v1"
    ]
    private static let covers = coverNames.compactMapValues { load($0) }
    static let universalSpine=load("spine-nuke-boy-v1")
    private static func load(_ name:String)->UIImage? {
        guard let url=Bundle.main.url(forResource:name,withExtension:"png",subdirectory:"Web/art") else {return nil}
        return UIImage(contentsOfFile:url.path)
    }
    static func image(_ id:String)->UIImage? { covers[id] }
    static func spine(_ id:String)->UIImage? {universalSpine}
}
private final class ScenePackageView:SCNView {
    private func updateDisplayRate() {
        guard let screen=window?.windowScene?.screen else {return}
        if preferredFramesPerSecond != screen.maximumFramesPerSecond {preferredFramesPerSecond=screen.maximumFramesPerSecond}
    }
    override func didMoveToWindow() {super.didMoveToWindow();updateDisplayRate()}
    override func layoutSubviews() {super.layoutSubviews();updateDisplayRate()}
}

private struct GamePackageArtwork:UIViewRepresentable,Animatable {
    let profileID:String
    let title:String
    var yaw:Double
    var pitch:Double = 0
    var roll:Double = 0
    let selected:Bool
    var animatableData:AnimatablePair<Double,AnimatablePair<Double,Double>> {get {AnimatablePair(yaw,AnimatablePair(pitch,roll))} set {yaw=newValue.first;pitch=newValue.second.first;roll=newValue.second.second}}
    final class Coordinator {
        let package=SCNNode()
        let plastic=SCNMaterial()
        var artwork:SCNMaterial?
        var profileID:String?
    }
    func makeCoordinator()->Coordinator {Coordinator()}
    private func lettering(_ text:String,width:Float,height:Float)->SCNNode {
        let shape=SCNText(string:text,extrusionDepth:0.0002)
        shape.font=UIFont.systemFont(ofSize:1,weight:.heavy);shape.flatness=0.1
        let material=SCNMaterial();material.diffuse.contents=UIColor.white;material.lightingModel = .constant;shape.materials=[material]
        let node=SCNNode(geometry:shape)
        let bounds=shape.boundingBox,scale=min(width/max(0.001,bounds.max.x-bounds.min.x),height/max(0.001,bounds.max.y-bounds.min.y))
        node.scale=SCNVector3(scale,scale,scale)
        node.pivot=SCNMatrix4MakeTranslation((bounds.min.x+bounds.max.x)/2,(bounds.min.y+bounds.max.y)/2,0)
        return node
    }
    func makeUIView(context:Context)->SCNView {
        let view=ScenePackageView();view.backgroundColor = .clear;view.isOpaque=false
        view.allowsCameraControl=false;view.autoenablesDefaultLighting=false
        view.antialiasingMode = .multisampling4X;view.rendersContinuously=false
        view.isUserInteractionEnabled=false;view.accessibilityElementsHidden=true
        let scene=SCNScene();scene.background.contents=UIColor.clear
        let camera=SCNNode();camera.camera=SCNCamera();camera.camera?.usesOrthographicProjection=false
        camera.camera?.fieldOfView=27;camera.camera?.zNear=0.1;camera.camera?.zFar=20
        camera.position=SCNVector3(0,0,4);camera.look(at:SCNVector3(0,0,0));scene.rootNode.addChildNode(camera);view.pointOfView=camera
        let ambient=SCNNode();ambient.light=SCNLight();ambient.light?.type = .ambient;ambient.light?.intensity=380;scene.rootNode.addChildNode(ambient)
        let light=SCNNode();light.light=SCNLight();light.light?.type = .omni;light.light?.intensity=950;light.position=SCNVector3(-2,3,4);scene.rootNode.addChildNode(light)
        let rim=SCNNode();rim.light=SCNLight();rim.light?.type = .omni;rim.light?.intensity=650
        rim.light?.color=UIColor(red:0.68,green:0.85,blue:1,alpha:1);rim.position=SCNVector3(2,1,-2);scene.rootNode.addChildNode(rim)
        let plastic=context.coordinator.plastic;plastic.lightingModel = .blinn;plastic.specular.contents=UIColor.white.withAlphaComponent(0.5);plastic.shininess=0.45
        let box=SCNBox(width:1.04,height:1.54,length:0.30,chamferRadius:0.025);box.materials=[plastic]
        context.coordinator.package.geometry=box
        let front=SCNPlane(width:0.97,height:1.47);front.cornerRadius=0.025
        let art=SCNMaterial();art.diffuse.contents=PosterArtwork.image(profileID);art.lightingModel = .blinn;art.specular.contents=UIColor(white:0.3,alpha:1);art.shininess=0.65;art.isDoubleSided=false;front.materials=[art]
        context.coordinator.artwork=art;context.coordinator.profileID=profileID
        let face=SCNNode(geometry:front);face.position.z=0.1505;context.coordinator.package.addChildNode(face)
        for side:Float in [-1,1] {
            let geometry=SCNPlane(width:0.24,height:1.46);geometry.cornerRadius=0.012;let material=SCNMaterial()
            material.diffuse.contents=PosterArtwork.spine(profileID)
            material.lightingModel = .blinn;material.specular.contents=UIColor.white.withAlphaComponent(0.25);geometry.materials=[material]
            let node=SCNNode(geometry:geometry);node.position.x=side*0.5205;node.eulerAngles.y=side*Float.pi/2
            context.coordinator.package.addChildNode(node)
        }
        scene.rootNode.addChildNode(context.coordinator.package);view.scene=scene
        updateUIView(view,context:context);return view
    }
    func updateUIView(_ view:SCNView,context:Context) {
        SCNTransaction.begin();SCNTransaction.disableActions=true
        context.coordinator.package.eulerAngles.y=Float(yaw*Double.pi/180)
        context.coordinator.package.eulerAngles.x=Float(pitch*Double.pi/180)
        context.coordinator.package.eulerAngles.z=Float(roll*Double.pi/180)
        if context.coordinator.profileID != profileID {
            context.coordinator.artwork?.diffuse.contents=PosterArtwork.image(profileID)
            context.coordinator.profileID=profileID
        }
        context.coordinator.plastic.diffuse.contents=selected ? UIColor(red:0.10,green:0.19,blue:0.17,alpha:1) : UIColor(white:0.09,alpha:1)
        SCNTransaction.commit();view.setNeedsDisplay()
    }
    static func dismantleUIView(_ view:SCNView,coordinator:Coordinator) {view.isPlaying=false;view.scene=nil;view.pointOfView=nil}
}

/// Continuous card-space physics; display-linked, time-based friction is independent of refresh rate.
private enum CarouselPhysics {
    static func index(_ position: Double, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return ((Int(position.rounded()) % count) + count) % count
    }
    static func integrate(position: inout Double, velocity: inout Double, snapTarget: inout Double?, dt: Double) {
        let dt = min(1.0 / 20, max(0, dt))
        if snapTarget == nil && abs(velocity) > 0.18 {
            let decay = exp(-2.25 * dt)
            position += velocity * (1 - decay) / 2.25
            velocity *= decay
        } else {
            if snapTarget == nil { snapTarget = position.rounded() }
            let target = snapTarget!, omega = 5.5
            // Exact critically damped spring: carry the existing velocity into docking.
            // No resetting velocity or teleporting to an exponential position curve.
            let offset = position - target, c = velocity + omega * offset
            let decay = exp(-omega * dt)
            position = target + (offset + c * dt) * decay
            velocity = (velocity - omega * c * dt) * decay
            if abs(target - position) < 0.0001 && abs(velocity) < 0.0005 {
                position = target; velocity = 0
            }
        }
    }
}

@MainActor private final class PosterMotion: NSObject, ObservableObject {
    @Published var position: Double
    private var velocity: Double = 0
    private var snapTarget: Double?
    private var dockingSoundPending = false
    private var dragging = false
    private var stick: Double = 0
    private var origin: Double = 0
    private var link: CADisplayLink?
    private var previousTime: CFTimeInterval = 0
    init(position: Double) { self.position = position }
    func start(reduceMotion: Bool) {
        guard link == nil else { return }
        previousTime = 0
        let display = CADisplayLink(target: self, selector: #selector(tick(_:)))
        display.preferredFrameRateRange = .default
        display.add(to: .main, forMode: .common); link = display

    }
    func stop() {
        link?.invalidate(); link = nil; previousTime = 0
        velocity = 0; snapTarget = nil; dragging = false; stick = 0
        position = position.rounded()
    }
    func beginDrag() { dragging = true; velocity = 0; snapTarget = nil; origin = position }
    func drag(_ translation: Double, step: Double) { position = origin - translation / max(1, step) }
    func release(predictedRemainder: Double, step: Double, reduceMotion: Bool) {
        dragging = false; snapTarget = nil; dockingSoundPending = true
        velocity = reduceMotion ? 0 : max(-16, min(16, -predictedRemainder / max(1, step) / 0.30))
        if reduceMotion { position = position.rounded() }
    }
    func setStick(_ value: Double) {
        // One step per deflection; require a return to center before rearming.
        if abs(value) < 0.2 {stick = 0; return}
        guard abs(value) >= 0.45, stick == 0 else {return}
        stick = value > 0 ? 1 : -1
        move(value > 0 ? -1 : 1)
    }
    func move(_ delta: Int) { dragging = false; snapTarget = (snapTarget ?? position.rounded()) + Double(delta); dockingSoundPending = true }
    @objc private func tick(_ sender: CADisplayLink) {
        let dt = previousTime == 0 ? 1.0 / 60 : sender.timestamp - previousTime
        previousTime = sender.timestamp
        if !dragging {
            var p = position, v = velocity
            CarouselPhysics.integrate(position: &p, velocity: &v, snapTarget: &snapTarget, dt: dt)
            velocity = v
            if p != position { position = p }
            if dockingSoundPending, let target = snapTarget, abs(p-target)<0.006, abs(v)<0.025 {
                dockingSoundPending = false; NukeBoySounds.shared.play("settle")
            }
        }

    }
}

private enum ArcadeNames {
    static let english=["pacman":"Pac-Man","mslug":"Metal Slug","dino":"Cadillacs and Dinosaurs","dynwar":"Dynasty Wars","wofa":"Warriors of Fate · Asia","wof":"Warriors of Fate"]
}
private struct PlatformBadge:View {
    let platform:GamePlatform
    var compact=false
    private var tint:Color {
        switch platform {
        case .pc:return Color(red:0.15,green:0.32,blue:0.52)
        case .gba:return Color.indigo
        case .fc:return Color(red:0.62,green:0.16,blue:0.21)
        case .arcade:return Color(red:0.42,green:0.23,blue:0.64)
        case .other:return Color(white:0.32)
        }
    }
    var body:some View {
        HStack(spacing:4) {
            if !compact {Image(systemName:platform.symbol)}
            Text(platform.rawValue)
        }.font(.system(size:compact ? 9:10,weight:.bold,design:.rounded))
            .foregroundStyle(.white).fixedSize().padding(.horizontal,compact ? 5:8).padding(.vertical,3)
            .background(tint.gradient,in:Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.32),lineWidth:0.6))
            .allowsHitTesting(false).accessibilityElement(children:.ignore).accessibilityLabel(platform.rawValue+" 平台")
    }
}

private struct GamePosterWall: View {
    let games: [GameArchive]
    let importing: Bool
    let progress: Double
    let progressText: String
    let launch: (GameArchive) -> Void
    let add: () -> Void
    let focused: (GameArchive) -> Void
    let diagnose: (GameArchive) -> Void
    let light: Bool
    private var label: Color { light ? Color(white:0.12) : .white }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var motion: PosterMotion
    @State private var dragging = false
    @AppStorage("launcherMotionReduced",store:.standard) private var userReducedMotion=false
    @AppStorage("showCoverReflection",store:.standard) private var showReflection=true
    private var effectiveReduceMotion:Bool {reduceMotion || userReducedMotion}
    private var mint: Color { light ? Color(red:0.10,green:0.48,blue:0.38) : Color(white:0.78) }
    init(games: [GameArchive], selectedID: String?, importing: Bool, progress: Double, progressText: String, launch: @escaping (GameArchive) -> Void, add: @escaping () -> Void, focused: @escaping (GameArchive) -> Void, diagnose: @escaping (GameArchive) -> Void, light: Bool = false) {
        self.games = games; self.importing = importing; self.progress = progress; self.progressText = progressText
        self.launch = launch; self.add = add; self.focused = focused; self.diagnose = diagnose; self.light = light
        _motion = StateObject(wrappedValue: PosterMotion(position: Double(games.firstIndex { $0.id == selectedID } ?? 0)))
    }
    private var focus: Int { CarouselPhysics.index(motion.position, count: games.count) }
    private var visibleIndicators:Range<Int> {
        let start=max(0,min(focus-4,games.count-9))
        return start..<min(games.count,start+9)
    }
    private var selected: GameArchive? { games.indices.contains(focus) ? games[focus] : nil }
    var body: some View {
        GeometryReader { geometry in
            let shelf = max(100, geometry.size.height - 64)
            // Fit the center box plus two neighbors on each side at rest.
            let portrait=geometry.size.width < geometry.size.height*1.6
            let height = min(shelf * 0.92, geometry.size.width / (0.72 * (portrait ? 2.9 : 5.05)), geometry.size.width < 1100 ? 390 : 620)
            let width = height * 0.72, step = width * (portrait ? (geometry.size.width < 560 ? 0.78 : 0.46) : 1.02)
            VStack(spacing: 6) {
                if games.isEmpty {
                    VStack(spacing: 18) {
                        Image(systemName: "gamecontroller").font(.system(size: 48, weight: .light)).foregroundStyle(mint)
                        Text("从设置导入游戏").font(.subheadline).foregroundStyle(label.opacity(0.55))
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    let center = Int(floor(motion.position))
                    ZStack {
                        ForEach(games.count == 1 ? [0] : Array((center-3)...(center+3)), id: \.self) { virtual in
                            let slot = virtual - center
                            let index = ((virtual % games.count) + games.count) % games.count
                            let item = games[index]
                            let distance = games.count == 1 ? 0 : Double(virtual) - motion.position
                            let angle = max(-20, min(20, -distance * 20))
                            let active = abs(distance) < 0.5
                            Button {
                                guard !dragging else { return }
                                launch(item)
                            } label: {
                                GamePackageArtwork(profileID: item.profileID, title: item.profile.title, yaw: angle, pitch: 0, roll: 0, selected: active)
                                    .frame(width: width, height: height)
                                    .overlay(alignment: .bottom) {
                                        Ellipse().fill(Color.black.opacity(light ? 0.13 : 0.30))
                                            .frame(width:width*0.72,height:height*0.025)
                                            .blur(radius:4).offset(y:-height*0.075)
                                            .allowsHitTesting(false)
                                    }
                                    .overlay(alignment: .bottom) {
                                        if showReflection {
                                        GamePackageArtwork(profileID:item.profileID,title:item.profile.title,yaw:angle,pitch:0,roll:0,selected:active)
                                            .frame(width:width,height:height).scaleEffect(x:1,y:-1)
                                            // Crop the empty SceneKit camera margin so the reflection starts at the box foot.
                                            .offset(y:-height*0.095)
                                            .saturation(0.68).blur(radius:0.65)
                                            .mask(LinearGradient(stops:[
                                                .init(color:.white.opacity(light ? 0.34 : 0.37),location:0),
                                                .init(color:.white.opacity(light ? 0.22 : 0.24),location:0.065),
                                                .init(color:.white.opacity(0.055),location:0.15),
                                                .init(color:.clear,location:0.23),
                                                .init(color:.clear,location:1)
                                            ],startPoint:.top,endPoint:.bottom))
                                            .frame(height:height*0.28,alignment:.top).clipped()
                                            .offset(y:height*0.05)
                                            .allowsHitTesting(false).accessibilityHidden(true)
                                        }
                                    }
                                    .overlay(alignment:.bottom) {
                                        PlatformBadge(platform:item.profile.platform,compact:width<95)
                                            .offset(y:height*0.042)
                                    }
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).disabled(importing)
                                .scaleEffect(1 - min(abs(distance), 2) * 0.06)
                                .offset(x: CGFloat(distance) * step, y: -height * 0.045)
                                .opacity(min(1, max(0, 2.8 - abs(distance))))
                                .zIndex(10 - abs(distance))
                                .accessibilityIdentifier("poster_\(item.profileID)_\(slot)")
                                .accessibilityLabel(item.profile.platform.rawValue+" · "+item.profile.title)
                                .accessibilityValue(active ? "已选中" : "")
                                .accessibilityHint("启动游戏")
                        }
                    }.frame(maxWidth: .infinity).frame(height: shelf).contentShape(Rectangle()).clipped()
                        .highPriorityGesture(DragGesture(minimumDistance: 10).onChanged { value in
                            guard games.count > 1, abs(value.translation.width) > abs(value.translation.height) else { return }
                            if !dragging { dragging = true; motion.beginDrag() }
                            motion.drag(value.translation.width, step: step)
                        }.onEnded { value in
                            guard dragging else { return }; dragging = false
                            motion.release(predictedRemainder: value.predictedEndTranslation.width - value.translation.width, step: step, reduceMotion: effectiveReduceMotion)
                        })
                        .accessibilityElement(children: .contain).accessibilityIdentifier("posterWall")
                        .accessibilityAdjustableAction { direction in motion.move(direction == .increment ? 1 : -1) }
                    HStack(spacing: 18) {
                        Button { motion.move(1) } label: { Image(systemName: "chevron.left").frame(width: 36, height: 30) }.disabled(games.count < 2).accessibilityLabel("上一款游戏")
                        VStack(spacing: 4) {
                            if let selected {
                                HStack(spacing: 8) {
                                    Text(selected.profile.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(label)
                                    if selected.profileID == "san11pk" {
                                        Button("启动诊断") { diagnose(selected) }
                                            .font(.subheadline).buttonStyle(.bordered).disabled(importing)
                                            .accessibilityIdentifier("gameDetailDiagnostics")
                                    }
                                }
                                Text(ArcadeNames.english[selected.profileID] ?? (selected.profileID == "gba" ? "Game Boy Advance" : selected.profileID == "fc" ? "FC / NES · NTSC" : selected.profileID == "m3k41hd" ? "The Millionaire of Three Kingdoms 4.1 HD" : selected.profileID == "m3k4196" ? "The Millionaire of Three Kingdoms IV HD" : selected.profileID == "fjtx4" ? "The Millionaire of 3 Kingdoms IV" : selected.profileID == "san11pk" ? "Romance of the Three Kingdoms XI PK" : selected.profileID == "san9pk" ? "Romance of the Three Kingdoms IX PK" : selected.profileID == "mm7" ? "Might and Magic VII: For Blood and Honor" : selected.profileID == "rich4" ? "Richman 4" : selected.profile.platform.rawValue)).font(.system(size: 11, weight: .medium)).foregroundStyle(label.opacity(0.5))
                            }
                            HStack(spacing: 7) { ForEach(visibleIndicators, id: \.self) { index in Capsule().fill(index == focus ? mint : label.opacity(0.18)).frame(width: index == focus ? 18 : 5, height: 4) } }.accessibilityHidden(true)
                        }.frame(maxWidth:240).lineLimit(1).minimumScaleFactor(0.7)
                        Button { motion.move(-1) } label: { Image(systemName: "chevron.right").frame(width: 36, height: 30) }.disabled(games.count < 2).accessibilityLabel("下一款游戏")
                    }.buttonStyle(.plain).foregroundStyle(label.opacity(0.8)).frame(height: 58)
                }
            }.frame(width: geometry.size.width, height: geometry.size.height)
                .overlay(alignment: .top) { if importing { HStack(spacing: 12) { Text(progressText).font(.caption); ProgressView(value: progress).frame(width: 120) }.padding(10).background(.ultraThinMaterial, in: Capsule()) } }
                .onAppear { motion.start(reduceMotion: effectiveReduceMotion); if let selected { focused(selected) } }
                .onDisappear { motion.stop() }
                .onReceive(NotificationCenter.default.publisher(for:Notification.Name("NukeLibraryStep"))) {event in
                    if let step=event.object as? Int,games.count>1 {motion.move(-step)}
                }
                .onReceive(NotificationCenter.default.publisher(for:Notification.Name("NukeLibraryStick"))) {event in
                    if let value=event.object as? Double,games.count>1 {motion.setStick(value)}
                }
                .onChange(of: focus) { _, _ in NukeBoySounds.shared.play("turn"); if let selected { focused(selected) } }
                .onChange(of: games.count) { _, count in motion.position = Double(CarouselPhysics.index(motion.position, count: count)) }
                .onChange(of: effectiveReduceMotion) { _, _ in motion.stop(); motion.start(reduceMotion: effectiveReduceMotion) }
                .onChange(of: scenePhase) { _, phase in if phase == .active { motion.start(reduceMotion: effectiveReduceMotion) } else { motion.stop() } }
        }
    }
}

private struct ConsoleMouseModule: View {
    let theme: ConsoleTheme
    let lighting: Bool
    let click: (Bool) -> Void
    let wheel: (Int) -> Void
    @State private var lastTranslation:CGFloat = 0
    @State private var remainder:CGFloat = 0
    @State private var phase:CGFloat = 0
    @State private var scrolling = false
    private var well:Color {theme.ivory ? Color(white:0.78) : Color(white:0.055)}
    var body: some View {
        HStack(spacing:0) {
            mouseKey("L",right:false).accessibilityIdentifier("mouseLeft")
            ZStack {
                RoundedRectangle(cornerRadius:12).fill(LinearGradient(colors:[theme.label.opacity(0.05),theme.label.opacity(0.16),theme.label.opacity(0.04)],startPoint:.leading,endPoint:.trailing))
                VStack(spacing:5) {
                    ForEach(0..<11) { _ in
                        Capsule().fill(theme.label.opacity(scrolling ? 0.40 : 0.20)).frame(width:20,height:1)
                    }
                }.offset(y:phase.truncatingRemainder(dividingBy:6)-3)
                RoundedRectangle(cornerRadius:12).fill(LinearGradient(colors:[well,.clear,.clear,well],startPoint:.top,endPoint:.bottom))
                RoundedRectangle(cornerRadius:12).strokeBorder(scrolling && lighting ? theme.light.opacity(0.9) : theme.label.opacity(0.12),lineWidth:1)
            }.frame(width:34,height:44).clipped().shadow(color:scrolling && lighting ? theme.light.opacity(0.25) : .clear,radius:5)
                .frame(minWidth:48,maxHeight:.infinity).contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance:1).onChanged { value in
                    let delta=value.translation.height-lastTranslation;lastTranslation=value.translation.height
                    scrolling=true;phase+=delta;remainder+=delta
                    let steps=Int(remainder/10)
                    if steps != 0 {wheel(steps);remainder-=CGFloat(steps)*10;UISelectionFeedbackGenerator().selectionChanged()}
                }.onEnded {_ in scrolling=false;lastTranslation=0;remainder=0})
                .accessibilityLabel("鼠标滚轮").accessibilityHint("向上拖动向上滚动，向下拖动向下滚动")
                .accessibilityAdjustableAction {direction in wheel(direction == .increment ? -1 : 1)}
                .accessibilityIdentifier("mouseWheel")
            mouseKey("R",right:true).accessibilityIdentifier("mouseRight")
        }.padding(5)
            .background(LinearGradient(colors:[theme.label.opacity(0.15),well,well],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:22))
            .overlay(RoundedRectangle(cornerRadius:22).strokeBorder(theme.label.opacity(0.14),lineWidth:0.7).allowsHitTesting(false))
            .shadow(color:.black.opacity(theme.ivory ? 0.1 : 0.3),radius:5,y:3)
            .onDisappear {scrolling=false;lastTranslation=0;remainder=0}
    }
    private func mouseKey(_ label:String,right:Bool) -> some View {
        Button {click(right)} label: {
            VStack(spacing:9) {
                Capsule().fill(theme.label.opacity(0.30)).frame(width:17,height:2)
                Text(label).font(.system(size:13,weight:.medium,design:.rounded)).foregroundStyle(theme.label.opacity(0.72))
            }.frame(maxWidth:.infinity,maxHeight:.infinity).frame(minWidth:44)
                .contentShape(RoundedRectangle(cornerRadius:15))
        }.buttonStyle(MouseKeyStyle(theme:theme,lighting:lighting)).accessibilityLabel(right ? "鼠标右键" : "鼠标左键")
    }
}
private struct MouseKeyStyle:ButtonStyle {
    let theme:ConsoleTheme
    let lighting:Bool
    func makeBody(configuration:Configuration) -> some View {
        configuration.label
            .background(LinearGradient(colors:[theme.label.opacity(configuration.isPressed ? 0.03 : 0.08),theme.label.opacity(0.015)],startPoint:.top,endPoint:.bottom),in:RoundedRectangle(cornerRadius:15))
            .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(configuration.isPressed && lighting ? theme.light.opacity(0.8) : theme.label.opacity(0.04),lineWidth:1))
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration:0.12),value:configuration.isPressed)
    }
}

private struct ControlPosition: Codable {
    var x: Double
    var y: Double
    var scale: Double? = nil
}

private struct EditableConsoleRail: View {
    @AppStorage("showChineseButtonLabels") private var showChineseButtonLabels=false
    let left: Bool
    let width: CGFloat
    let height: CGFloat
    let leading: CGFloat
    let trailing: CGFloat
    let theme: ConsoleTheme
    let lighting: Bool
    let rpg:Bool
    let primaryLabel:String
    let editing: Bool
    @Binding var positions: String
    let joystickChange: (CGSize) -> Void
    let action: (String) -> Void
    @State private var selectedControl: String?
    @State private var dragging: [String:CGPoint] = [:]
    @State private var origins: [String:CGPoint] = [:]
    private var ids: [String] { left ? ["joystick"] : ["X","A","Y","B"] }
    private var stored: [String:ControlPosition] {
        guard let data=positions.data(using:.utf8),let value=try? JSONDecoder().decode([String:ControlPosition].self,from:data) else { return [:] }
        return value
    }
    private func controlName(_ id:String) -> String { ["joystick":"摇杆","right":"右键","menu":"设置"][id] ?? id }
    private func size(_ id:String) -> CGSize {
        let raw=stored[id]?.scale ?? 1
        let scale=raw.isFinite ? min(1.65,max(0.65,raw)) : 1
        let base:CGFloat=id == "joystick" ? min(100,max(60,width-leading-trailing)) : 56
        let d=min(max(24,min(width-leading-trailing,height-24)),base*scale)
        return CGSize(width:d,height:d)
    }
    private func save(_ updated:[String:ControlPosition]) {
        if let data=try? JSONEncoder().encode(updated),let string=String(data:data,encoding:.utf8) {positions=string}
    }
    private func scaleBinding(_ id:String) -> Binding<Double> {
        Binding(get:{stored[id]?.scale ?? 1},set:{value in
            var updated=stored;var p=updated[id] ?? defaultPoint(id);p.scale=value;updated[id]=p;save(updated)
        })
    }
    private func defaultPoint(_ id:String) -> ControlPosition {
        switch id {
        case "right": return ControlPosition(x:0.5,y:0.12)
        case "joystick": return ControlPosition(x:0.5,y:0.50)
        case "menu": return ControlPosition(x:0.5,y:0.88)
        case "X": return ControlPosition(x:0.28,y:0.43)
        case "A": return ControlPosition(x:0.72,y:0.37)
        case "Y": return ControlPosition(x:0.28,y:0.66)
        default: return ControlPosition(x:0.72,y:0.60)
        }
    }
    private func bounded(_ point:CGPoint,_ id:String) -> CGPoint {
        let d=size(id)
        let minX=leading+d.width/2,maxX=max(minX,width-trailing-d.width/2)
        let minY=12+d.height/2,maxY=max(minY,height-12-d.height/2)
        return CGPoint(x:min(maxX,max(minX,point.x)),y:min(maxY,max(minY,point.y)))
    }
    private func center(_ id:String) -> CGPoint {
        if let p=dragging[id] { return bounded(p,id) }
        let p=stored[id] ?? defaultPoint(id)
        return bounded(CGPoint(x:(p.x.isFinite ? p.x : 0.5)*width,y:(p.y.isFinite ? p.y : 0.5)*height),id)
    }
    private func overlaps(_ point:CGPoint,_ id:String) -> Bool {
        let d=size(id)
        return ids.filter{$0 != id}.contains { other in
            let q=center(other),s=size(other)
            return abs(point.x-q.x)<(d.width+s.width)/2+8 && abs(point.y-q.y)<(d.height+s.height)/2+8
        }
    }
    private func drag(_ id:String) -> some Gesture {
        DragGesture(minimumDistance:0,coordinateSpace:.named(left ? "customLeftRail" : "customRightRail"))
            .onChanged { value in
                guard editing else { return }
                selectedControl=id
                let origin=origins[id] ?? center(id);origins[id]=origin
                dragging[id]=bounded(CGPoint(x:origin.x+value.translation.width,y:origin.y+value.translation.height),id)
            }.onEnded { _ in
                if let p=dragging[id],!overlaps(p,id) {
                    var updated=stored;updated[id]=ControlPosition(x:p.x/max(1,width),y:p.y/max(1,height),scale:stored[id]?.scale)
                    save(updated)
                }
                dragging[id]=nil;origins[id]=nil
            }
    }
    var body: some View {
        ZStack {
            if editing {
                RoundedRectangle(cornerRadius:12).strokeBorder(theme.light.opacity(0.6),style:StrokeStyle(lineWidth:1,dash:[5,5]))
                    .padding(6).allowsHitTesting(false)
            }
            ForEach(ids,id:\.self) { id in
                control(id).allowsHitTesting(!editing)
                    .frame(width:size(id).width,height:size(id).height)
                    .overlay { if editing { RoundedRectangle(cornerRadius:12).strokeBorder(theme.light,lineWidth:1.5).allowsHitTesting(false) } }
                    .contentShape(Rectangle())
                    .gesture(drag(id),including:editing ? .all : .none)
                    .position(center(id))
                    .accessibilityElement(children:.ignore)
                    .accessibilityLabel(editing ? "拖动\(controlName(id))" : controlName(id))
                    .accessibilityIdentifier(editing ? "edit_\(id)" : "console_\(id)")
                    .accessibilityValue(String(format:"%.0f,%.0f",center(id).x,center(id).y))
            }
        }.frame(width:width,height:height).contentShape(Rectangle())
            .overlay(alignment:.bottom) {
                if editing,let id=selectedControl {
                    VStack(spacing:4) {
                        Text("\(controlName(id)) · \(Int((stored[id]?.scale ?? 1)*100))% ").font(.caption)
                        Slider(value:scaleBinding(id),in:0.65...1.65).accessibilityLabel("\(controlName(id))大小")
                    }.padding(10).foregroundStyle(theme.label)
                        .background(theme.surface.opacity(0.95),in:RoundedRectangle(cornerRadius:12)).padding(8)
                }
            }
            .coordinateSpace(name:left ? "customLeftRail" : "customRightRail")
            .onChange(of:editing) { _, _ in dragging.removeAll();origins.removeAll() }
            .onChange(of:positions) { _, _ in if origins.isEmpty { dragging.removeAll() } }
    }
    @ViewBuilder private func control(_ id:String) -> some View {
        if id == "joystick" {
            GameJoystick(diameter:size(id).width,theme:theme,lighting:lighting,change:joystickChange)
        } else if id == "menu" {
            Menu {
                Button {action("settings")} label: {Label("设置",systemImage:"gearshape")}
                Button(role:.destructive) {action("home")} label: {Label("返回主页",systemImage:"house")}
            } label: {
                Image(systemName:"gearshape.fill").font(.system(size:19,weight:.semibold)).frame(width:size(id).width,height:40)
            }.buttonStyle(ConsoleAuxStyle(tint:theme.light,enabled:lighting)).foregroundStyle(theme.label)
        } else if id == "right" {
            Button {action(id)} label: {Label("右键",systemImage:"cursorarrow.click.2").font(.system(size:11,weight:.semibold)).frame(width:size(id).width,height:40)}
                .buttonStyle(ConsoleAuxStyle(tint:theme.light,enabled:lighting)).foregroundStyle(theme.label)
        } else {
            Button { action(id) } label: {
                VStack(spacing:0) {
                    Text(id).font(.system(size:size(id).width*0.39,weight:.black,design:.rounded))
                    if showChineseButtonLabels {Text((rpg ? ["A":"攻击","B":"互动","X":primaryLabel,"Y":"回合"] : ["A":"确认","B":"返回","X":primaryLabel,"Y":"切换"])[id] ?? id).font(.system(size:10,weight:.semibold))}
                }.foregroundStyle(.white.opacity(0.92)).frame(width:size(id).width,height:size(id).height)
                    .contentShape(Circle())
                    .background(LinearGradient(colors:[Color(white:0.24),Color(white:0.08)],startPoint:.topLeading,endPoint:.bottomTrailing),in:Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.22),lineWidth:1))
            }.buttonStyle(ConsoleFaceStyle(tint:theme.light,enabled:lighting))
        }
    }
}

private struct GameLoadingScreen:View {
    let title:String
    let light:Bool
    let percent:Int
    let stage:String
    let since:Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visiblePercent=1.0
    @State private var targetPercent=1.0
    var body:some View {
        TimelineView(.periodic(from:.now,by:reduceMotion ? 1 : 1.0/30)) {context in
            let phase=reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            let ink=Color(white:light ? 0.18 : 0.90)
            GeometryReader {g in
                ZStack {
                    Color(white:light ? 0.94 : 0.055)
                    RadialGradient(colors:[Color.white.opacity(light ? 0.85 : 0.075),.clear],center:.init(x:0.42,y:0.32),startRadius:0,endRadius:max(g.size.width,g.size.height)*0.65)
                    VStack(spacing:18) {
                        ZStack {
                            Circle().fill(LinearGradient(colors:light ? [.white.opacity(0.7),Color(white:0.88)] : [Color(white:0.16),Color(white:0.08)],startPoint:.topLeading,endPoint:.bottomTrailing))
                                .frame(width:76,height:76)
                                .overlay(Circle().strokeBorder(.white.opacity(light ? 0.85 : 0.15),lineWidth:0.7))
                                .shadow(color:.black.opacity(light ? 0.08 : 0.3),radius:16,y:8)
                            HStack(spacing:5) {
                                ForEach(0..<4) {i in
                                    Capsule().fill(ink.opacity(0.55+0.35*(0.5+0.5*sin(phase*2.5-Double(i)*0.75))))
                                        .frame(width:4,height:reduceMotion ? 15 : 10+14*(0.5+0.5*sin(phase*2.5-Double(i)*0.75)))
                                }
                            }
                            Circle().strokeBorder(ink.opacity(0.09),lineWidth:1).frame(width:104,height:104)
                            Circle().trim(from:0,to:0.20).stroke(ink.opacity(0.65),style:StrokeStyle(lineWidth:1.5,lineCap:.round))
                                .frame(width:104,height:104).rotationEffect(.degrees(phase*65))
                        }.frame(width:112,height:112)
                        Text(title).font(.system(size:min(24,max(18,g.size.width*0.025)),weight:.medium))
                            .tracking(1).foregroundStyle(ink).multilineTextAlignment(.center).lineLimit(2).padding(.horizontal,30)
                        VStack(spacing:8) {
                            HStack {Text(stage).lineLimit(2);Spacer(minLength:8);Text("\(Int(visiblePercent))%").monospacedDigit()}
                                .font(.system(size:13,weight:.medium))
                            ProgressView(value:visiblePercent,total:100).tint(ink.opacity(0.8))
                        }.foregroundStyle(ink.opacity(0.8)).frame(maxWidth:320).padding(.horizontal,30)
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                }.frame(width:g.size.width,height:g.size.height)
            }
        }.task {
            visiblePercent=1
            targetPercent=Double(max(1,min(100,percent)))
            try? await Task.sleep(nanoseconds:200_000_000)
            while !Task.isCancelled {
                let target=targetPercent
                if target>visiblePercent {
                    visiblePercent=min(target,visiblePercent+max(0.5,(target-visiblePercent)*0.12))
                }
                do {try await Task.sleep(nanoseconds:33_000_000)} catch {return}
            }
        }.onChange(of:percent) {_,value in targetPercent=Double(max(1,min(100,value)))}
        .accessibilityElement(children:.ignore).accessibilityLabel("正在载入"+title+"，"+stage+"，百分之"+String(percent))
    }
}
private struct HandheldSpeakerGrille:View {
    let ivory:Bool
    var body:some View {
        HStack(spacing:5) {
            ForEach(0..<6) {_ in
                Capsule().fill(Color.black.opacity(ivory ? 0.50 : 0.70)).frame(width:2.5,height:14)
                    .overlay(Capsule().strokeBorder(Color.black.opacity(0.25),lineWidth:0.5))
                    .shadow(color:.white.opacity(ivory ? 0.75 : 0.18),radius:0,x:0.5,y:0.8)
            }
        }.frame(width:48,height:20).allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct ConsoleTheme {
    var highlight:Color? = nil
    let ivory: Bool
    var surface: Color { ivory ? Color(red:0.91,green:0.89,blue:0.85) : Color(white:0.105) }
    var label: Color { ivory ? Color(white:0.16) : Color(white:0.9) }
    var light: Color { if let highlight {return highlight};return ivory ? Color(red:0.12,green:0.76,blue:0.86) : Color(red:0.25,green:0.69,blue:1) }
}
struct ConsoleMaterial: View {
    let ivory: Bool
    // Decode each generated texture once, rather than on every joystick update.
    private static let dark = load("handheld-graphite")
    private static let light = load("handheld-ivory")
    private static func load(_ name:String) -> UIImage? {
        Bundle.main.url(forResource:name,withExtension:"png",subdirectory:"Web/art").flatMap { UIImage(contentsOfFile:$0.path) }
    }
    var body: some View {
        if let image = ivory ? Self.light : Self.dark {
            Image(uiImage:image).resizable().scaledToFill()
        } else { ConsoleTheme(ivory:ivory).surface }
    }
}
struct ConsoleFaceStyle: ButtonStyle {
    let tint: Color
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration:Configuration) -> some View {
        let lit = enabled && configuration.isPressed
        configuration.label
            .overlay {
                Circle().strokeBorder(tint.opacity(lit ? 1 : 0),lineWidth:2)
                    .shadow(color:tint.opacity(lit ? 0.85 : 0),radius:6)
                    .shadow(color:tint.opacity(lit ? 0.4 : 0),radius:12)
                    .allowsHitTesting(false)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration:configuration.isPressed ? 0.07 : 0.28),value:configuration.isPressed)
    }
}
struct ConsoleAuxStyle: ButtonStyle {
    let tint: Color
    let enabled: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration:Configuration) -> some View {
        configuration.label.padding(.horizontal,7)
            .background(.black.opacity(configuration.isPressed ? 0.12 : 0.04),in:Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(enabled && configuration.isPressed ? 0.9 : 0),lineWidth:1.5)
                .shadow(color:tint.opacity(enabled && configuration.isPressed ? 0.7 : 0),radius:6).allowsHitTesting(false))
            .animation(reduceMotion ? nil : .easeOut(duration:0.22),value:configuration.isPressed)
    }
}

struct GameJoystick: View {
    let diameter: CGFloat
    let theme: ConsoleTheme
    let lighting: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var touching = false
    @Environment(\.scenePhase) private var scenePhase
    let change: (CGSize)->Void
    @State private var offset: CGSize = .zero
    var body: some View {
        ZStack {
            Circle().fill(LinearGradient(colors:[Color.black.opacity(0.65),Color.white.opacity(0.04)],startPoint:.topLeading,endPoint:.bottomTrailing))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.12),lineWidth:2))
            VStack { Image(systemName:"chevron.up");Spacer();Image(systemName:"chevron.down") }
                .font(.system(size:10,weight:.black)).foregroundStyle(.white.opacity(0.24)).padding(8)
            HStack { Image(systemName:"chevron.left");Spacer();Image(systemName:"chevron.right") }
                .font(.system(size:10,weight:.black)).foregroundStyle(.white.opacity(0.24)).padding(8)
            Circle().fill(LinearGradient(colors:[Color(white:0.27),Color(white:0.08)],startPoint:.topLeading,endPoint:.bottomTrailing))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.25),lineWidth:2))
                .shadow(color:.black.opacity(0.5),radius:5,y:5).frame(width:diameter*0.48,height:diameter*0.48).offset(offset)
        }.frame(width:diameter,height:diameter)
            .overlay {
                Circle().strokeBorder(theme.light.opacity(touching && lighting ? 0.9 : 0),lineWidth:2)
                    .shadow(color:theme.light.opacity(touching && lighting ? 0.7 : 0),radius:7)
                Circle().trim(from:0,to:0.28).stroke(theme.light.opacity(touching && lighting ? 1 : 0),style:StrokeStyle(lineWidth:3,lineCap:.round))
                    .rotationEffect(.degrees(atan2(Double(offset.height),Double(offset.width))*180 / .pi - 50))
                    .padding(1).shadow(color:theme.light.opacity(touching && lighting ? 0.8 : 0),radius:5)
            }
            .animation(reduceMotion ? nil : .easeOut(duration:0.18),value:touching)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance:0).onChanged { value in
                if !touching && theme.highlight != nil {KeyFeedback.tap()}
                touching = true
                let radius=diameter*0.26,x=value.location.x-diameter/2,y=value.location.y-diameter/2
                let length=max(1,sqrt(x*x+y*y)),factor=min(1,radius/length)
                offset=CGSize(width:x*factor,height:y*factor)
                change(length < radius*0.12 ? .zero : CGSize(width:x*factor/radius,height:y*factor/radius))
            }.onEnded { _ in touching = false;withAnimation(reduceMotion ? nil : .easeOut(duration:0.12)){offset = .zero};change(.zero) })
            .onChange(of:scenePhase) { _, phase in if phase != .active {touching = false;offset = .zero;change(.zero)} }
            .onDisappear { touching = false;offset = .zero;change(.zero) }.accessibilityElement(children:.ignore).accessibilityLabel("地图方向摇杆").accessibilityIdentifier("console_joystick")
            .accessibilityAdjustableAction { direction in
                let vector=CGSize(width:direction == .increment ? 1 : -1,height:0);change(vector);DispatchQueue.main.asyncAfter(deadline:.now()+0.15){change(.zero)}
            }
    }
}

struct GameWebView: UIViewRepresentable {
    @ObservedObject var model: LauncherModel
    let preferences: RuntimePreferences
    func makeCoordinator() -> Coordinator { Coordinator(model:model,preferences:preferences) }
    func makeUIView(context:Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true; configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.setURLSchemeHandler(context.coordinator.router,forURLScheme:OfflineAssetHandler.scheme)
        configuration.userContentController.addScriptMessageHandler(context.coordinator,contentWorld:.page,name:"offlineAPI")
        configuration.userContentController.addUserScript(WKUserScript(source:OfflineNetworkGuard.source,injectionTime:.atDocumentStart,forMainFrameOnly:false))
        configuration.userContentController.add(context.coordinator,name:"launcher")
        configuration.userContentController.addUserScript(WKUserScript(source:"window.__NukeHourQuietTest=\(ProcessInfo.processInfo.arguments.contains("--quiet-test") ? "true" : "false");window.__FJTX4Preferences=\(preferences.json);",injectionTime:.atDocumentStart,forMainFrameOnly:true))
        if model.game?.profileID == "san11pk" {
            configuration.userContentController.addUserScript(WKUserScript(source:model.san11RuntimeScript,injectionTime:.atDocumentStart,forMainFrameOnly:true))
        }
        let videoMode=model.preferencesStore.string(forKey:"san11VideoMode") ?? "auto"
        var san11VideoCompat=San11VideoCompatibility.shouldSkip(mode:videoMode,hardware:DeviceHardware.identifier)
        #if INTERNAL_DIAGNOSTICS
        if ProcessInfo.processInfo.arguments.contains("--san11-video-compat") {san11VideoCompat=true}
        #endif
        model.recordRuntimeEvent("[video-policy] hardware=\(DeviceHardware.identifier) mode=\(videoMode) skipVideo=\(san11VideoCompat)")
        configuration.userContentController.addUserScript(WKUserScript(source:"window.__NukeSan11VideoCompat=\(san11VideoCompat ? "true" : "false");",injectionTime:.atDocumentStart,forMainFrameOnly:true))
        #if INTERNAL_DIAGNOSTICS
        configuration.userContentController.addUserScript(WKUserScript(source:"window.__NukeWineTrace=\(ProcessInfo.processInfo.arguments.contains("--wine-trace") ? "true" : "false");",injectionTime:.atDocumentStart,forMainFrameOnly:true))
        configuration.userContentController.addUserScript(WKUserScript(source:"window.__NukeLegacyMPEG2=\(ProcessInfo.processInfo.arguments.contains("--legacy-mpeg2") ? "true" : "false");",injectionTime:.atDocumentStart,forMainFrameOnly:true))
        #endif
        let web = GameCanvasWebView(frame:.zero,configuration:configuration)
        web.isOpaque = false; web.backgroundColor = .black; web.scrollView.isScrollEnabled = false
        web.navigationDelegate = context.coordinator
        #if DEBUG
        web.isInspectable = true
        #endif
        model.webView = web
        if let assets=model.server?.assets { _ = context.coordinator.router.bind(assets) }
        if let url = model.runtimeURL,context.coordinator.router.permits(url) {context.coordinator.loadedURL=url;web.load(URLRequest(url:url))}
        return web
    }
    static func dismantleUIView(_ view:WKWebView,coordinator:Coordinator) {
        view.evaluateJavaScript("window.FJTX4Dispose?.()",completionHandler:nil)
        coordinator.router.invalidate(for:view)
        view.stopLoading();view.configuration.userContentController.removeScriptMessageHandler(forName:"launcher");view.configuration.userContentController.removeScriptMessageHandler(forName:"offlineAPI",contentWorld:.page);view.navigationDelegate=nil
        if coordinator.model.webView === view {coordinator.model.webView=nil}
    }
    func updateUIView(_ view:WKWebView,context:Context) {
        model.webView=view
        if let assets=model.server?.assets { _ = context.coordinator.router.bind(assets) }
        if let url=model.runtimeURL,context.coordinator.loadedURL != url,context.coordinator.router.permits(url) {
            context.coordinator.loadedURL=url;view.load(URLRequest(url:url))
        }
        context.coordinator.preferences = preferences
        context.coordinator.applyPreferences(view)
    }
    final class Coordinator:NSObject,WKScriptMessageHandler,WKScriptMessageHandlerWithReply,WKNavigationDelegate {
        let router=OfflineAssetRouter()
        private let apiQueue=DispatchQueue(label:"NukeHour.offline-api",qos:.userInitiated)
        let model:LauncherModel
        var preferences: RuntimePreferences
        var lastApplied: RuntimePreferences?
        var loadedURL:URL?
        init(model:LauncherModel,preferences:RuntimePreferences) { self.model = model;self.preferences = preferences }
        func applyPreferences(_ webView:WKWebView,force:Bool = false) {
            guard force || lastApplied != preferences else { return }
            model.music.apply(preferences)
            lastApplied = preferences
            webView.evaluateJavaScript("window.__NukeHourQuietTest=\(ProcessInfo.processInfo.arguments.contains("--quiet-test") ? "true" : "false");window.__FJTX4Preferences=\(preferences.json);window.FJTX4ApplySettings?.(window.__FJTX4Preferences);")
        }
        func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) { applyPreferences(webView,force:true) }
        func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage) {
            guard message.webView === model.webView,message.frameInfo.isMainFrame,router.permits(message.frameInfo.request.url),let value = message.body as? [String:Any] else { return }
            if let lines=value["diagnosticLog"] as? String,lines.utf8.count<=65536,let game=model.game {
                let file=ArchiveStore.root(for:game).appendingPathComponent("runtime.log")
                let data=Data(lines.utf8)
                NukeDiagnostics.shared.runtimeReceived(lines)
                if lines.contains("[boot-stage]") {NukeDiagnostics.shared.checkpoint(String(lines.suffix(1000)))}
                apiQueue.async {RuntimeLogs.append(data,to:file)}
                return
            }
            if model.running,model.game?.profileID == "san9pk",let event=value["wma"] as? [String:Any] {
                model.music.wmaFeedback = { [weak model] state in
                    guard let data=try? JSONSerialization.data(withJSONObject:state),let json=String(data:data,encoding:.utf8) else {return}
                    model?.webView?.evaluateJavaScript("window.__NukeWmaState?.(\(json));",completionHandler:nil)
                }
                model.music.handleWMA(event)
            }
            if model.running, let midi=value["midi"] as? [String:String], let path=midi["path"], path.lowercased().hasSuffix(".mid"),let encoded=midi["data"],let data=Data(base64Encoded:encoded) {model.music.play(path:path,data:data)}
            if value["screenshot"] as? Bool == true,model.running,model.gameReady {
                NotificationCenter.default.post(name:Notification.Name("NukeThreeFingerScreenshot"),object:nil)
            }
            if value["gameExited"] as? Bool == true,model.running,!model.exiting {
                model.recordRuntimeEvent("Guest exited: \(value["exitCode"] ?? 0)")
                if model.game?.profileID == "san11pk", !model.gameReady {
                    model.handleSan11StartupFailure("游戏程序在首帧前退出，退出码 \(value["exitCode"] ?? 0)。")
                } else { model.stop() }
                return
            }
            if let progress=value["launchProgress"] as? Double,let stage=value["launchStage"] as? String,stage.count<=160 {model.launchUpdate(progress,stage)}
            if let failure=value["launchFailure"] as? String,model.running,!model.gameReady {
                model.recordRuntimeEvent("[launch-failed] \(model.launchPercent)% \(model.launchStage): \(failure)")
                let message = "\(failure)\n启动阶段：\(model.launchStage)（\(model.launchPercent)%）"
                if !model.handleSan11StartupFailure(message) { model.reportError(message); model.stop() }
                return
            }
            if value["gameReady"] as? Bool == true, !model.gameReady {model.launchUpdate(1,"载入完成");model.finishSan11Startup()}
            if value["gameReady"] as? Bool == true { withAnimation(.easeOut(duration:0.4)) {model.gameReady = true} }
            if let status = value["status"] as? String { model.status = status }
            if let error = value["error"] as? String {
                if !model.handleSan11StartupFailure(error) { model.reportError(error); model.status = error }
            }
            if value["rightConsumed"] != nil { model.rightClick = false }
        }
        func userContentController(_ userContentController:WKUserContentController,didReceive message:WKScriptMessage,replyHandler:@escaping(Any?,String?)->Void) {
            guard message.webView === model.webView,message.frameInfo.isMainFrame,
                  message.frameInfo.securityOrigin.protocol == OfflineAssetHandler.scheme,
                  message.frameInfo.securityOrigin.host == "localhost",router.permits(message.frameInfo.request.url),
                  let assets=router.assets,let value=message.body as? [String:Any],
                  let name=value["name"] as? String,["saves","log"].contains(name),
                  let text=value["text"] as? String,text.utf8.count <= 20*1024*1024 else {
                replyHandler(nil,"Rejected offline API message origin, name or body");return
            }
            let body=Data(text.utf8)
            apiQueue.async {
                let response=assets.handleAPI(name:name,body:body)
                let value:[String:Any]=["status":response.status,"mimeType":response.mimeType,"text":String(data:response.data,encoding:.utf8) ?? ""]
                DispatchQueue.main.async {replyHandler(value,nil)}
            }
        }
        func webView(_ webView:WKWebView,decidePolicyFor navigationAction:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
            let url = navigationAction.request.url
            decisionHandler(router.permits(url) ? .allow : .cancel)
        }
        private func navigationFailed(_ webView:WKWebView,_ error:Error) {
            guard model.webView === webView,model.running,(error as NSError).code != NSURLErrorCancelled else {return}
            model.recordRuntimeEvent("[navigation-error] domain=\((error as NSError).domain) code=\((error as NSError).code) detail=\(error.localizedDescription)")
            let message="运行环境载入失败："+error.localizedDescription+"。请返回首页后重试。"
            if model.handleSan11StartupFailure(message) { return }
            model.recordRuntimeEvent(message);model.status=message;model.reportError(message)
            model.music.stop();model.gameReady=false;model.running=false;model.runtimeURL=nil
            model.server?.stop();model.server=nil
        }
        func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {navigationFailed(webView,error)}
        func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {navigationFailed(webView,error)}
        #if INTERNAL_DIAGNOSTICS
        @objc(_webView:webContentProcessDidTerminateWithReason:)
        func diagnosticWebContentTermination(_ webView:WKWebView,reason:Int) {
            model.recordRuntimeEvent("QA WebContent termination reason: \(reason) (0=memory,1=CPU,2=client,3=crash)")
            webViewWebContentProcessDidTerminate(webView)
        }
        #endif
        func webViewWebContentProcessDidTerminate(_ webView:WKWebView) {
            guard model.webView === webView else { return }
            model.music.stop()
            NukeDiagnostics.shared.webContentExited(ready:model.gameReady)
            model.recordRuntimeEvent("WebContent process terminated")
            let message = "游戏运行进程意外退出，已保留运行日志。"
            if model.handleSan11StartupFailure(message) { return }
            model.reportError(message)
            model.server?.stop();model.server=nil
            // A dead WebContent process can never dismiss the startup cover.
            // Leave the runtime immediately; do not await JavaScript save calls.
            model.gameReady = false
            model.running = false
            model.runtimeURL = nil
            model.webView = nil
            model.status = "运行进程已退出，请返回后重试。"
        }
    }
}


/// Defense in depth: WebKit CSP blocks subresources; this guard rejects socket
/// constructors and explicit fetch/XHR before they can leave the process.
enum OfflineNetworkGuard {
    static let source = #"""
    (()=>{
      const scheme='nuke-hour:', host='localhost';
      const token=location.pathname.split('/')[1]||'';
      const permitted=(input)=>{let u;try{u=new URL(String(input),location.href);}catch{return false;}
        return u.protocol==='blob:'||u.protocol==='data:'||(u.protocol===scheme&&u.hostname===host&&!u.username&&!u.password&&!u.port&&u.pathname.startsWith('/'+token+'/'));
      };
      const blocked=()=>new DOMException('Network access is disabled for this offline game','SecurityError');
      const originalFetch=window.fetch.bind(window);
      window.fetch=async(input,init={})=>{
        const raw=typeof input==='string'||input instanceof URL?String(input):input.url;
        if(!permitted(raw))throw blocked();
        const u=new URL(raw,location.href),method=(init.method||input?.method||'GET').toUpperCase();
        if(u.protocol===scheme&&method==='POST'){
          const prefix='/'+token+'/api/',name=u.pathname.startsWith(prefix)?u.pathname.slice(prefix.length):'';
          if(!['saves','log'].includes(name)||typeof init.body!=='string')throw new TypeError('Invalid offline API request');
          const reply=await window.webkit.messageHandlers.offlineAPI.postMessage({name,text:init.body});
          return new Response(reply.text,{status:reply.status,headers:{'Content-Type':reply.mimeType}});
        }
        return originalFetch(input,init);
      };
      const open=XMLHttpRequest.prototype.open;
      XMLHttpRequest.prototype.open=function(method,url,...rest){if(!permitted(url))throw blocked();return open.call(this,method,url,...rest);};
      for(const name of ['WebSocket','RTCPeerConnection','webkitRTCPeerConnection']){
        if(name in window){const deny=class{constructor(){throw blocked();}};Object.assign(deny,{CONNECTING:0,OPEN:1,CLOSING:2,CLOSED:3});window[name]=deny;}
      }
      for(const name of ['Worker','SharedWorker','EventSource']){
        const Original=window[name];if(!Original)continue;
        window[name]=class extends Original{constructor(url,options){if(!permitted(url))throw blocked();super(url,options);}};
      }
      if(navigator.sendBeacon)navigator.sendBeacon=()=>false;
      window.__NukeHourOfflineTransport={scheme,host,socketFree:true,externalNetworkBlocked:true};
    })();
    """#
}

// NUKE BOY brand presentation. Bitmap identity generated with imagegen.
private struct NukeBoyBrandLockup: View {
    var markHeight: CGFloat = 100
    var fontSize: CGFloat = 20
    var ivory = false
    var body: some View {
        Text("NUKE BOY")
            .font(.system(size:fontSize,weight:.semibold,design:.rounded))
            .tracking(fontSize*0.22)
            .foregroundStyle(ivory ? Color(white:0.18) : Color(white:0.90))
            .fixedSize()
        .accessibilityElement(children: .ignore).accessibilityLabel("NUKE BOY")
    }
}

private struct NukeBoyBootRoot<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = true
    private let content: Content
    private let preview = ProcessInfo.processInfo.arguments.contains("--brand-preview")
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        ZStack {
            content
            if visible {
                NukeBoyBootScreen(reduceMotion: reduceMotion, preview: preview)
                    .transition(.opacity).zIndex(100)
            }
        }
        .task {
            guard !preview else { return }
            NukeBoySounds.shared.play("startup")
            do { try await Task.sleep(nanoseconds: reduceMotion ? 450_000_000 : 1_850_000_000) }
            catch { return }
            withAnimation(.easeOut(duration: reduceMotion ? 0.12 : 0.35)) { visible = false }
        }
    }
}

private struct NukeBoyBootScreen: View {
    var reduceMotion: Bool
    var preview = false
    @State private var start = Date()
    private let mint = Color(white:0.82)
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: reduceMotion || preview)) { context in
            let t = preview ? 1.05 : (reduceMotion ? 1.4 : max(0, context.date.timeIntervalSince(start)))
            let appear = min(1, t / 0.55)
            let light = min(1, max(0, (t - 0.30) / 0.75))
            GeometryReader { geometry in
                let markHeight = min(136.0, max(70.0, geometry.size.height * 0.29))
                ZStack {
                    Color(red: 0.035, green: 0.043, blue: 0.048)
                    RadialGradient(colors: [mint.opacity(0.075 * light), .clear], center: .center, startRadius: 8, endRadius: min(geometry.size.width, geometry.size.height) * 0.8)
                    VStack(spacing: 28) {
                        NukeBoyBrandLockup(markHeight: markHeight, fontSize: markHeight * 0.20)
                            .shadow(color: mint.opacity(0.18 * light), radius: 20)
                            .overlay {
                                // One soft light pass over the original raster mark and name.
                                LinearGradient(colors: [.clear, .white.opacity(0.48), .clear], startPoint: .leading, endPoint: .trailing)
                                    .frame(width: 36).rotationEffect(.degrees(18))
                                    .offset(x: -190 + 430 * min(1, max(0, (t - 0.45) / 0.9)))
                                    .mask(NukeBoyBrandLockup(markHeight: markHeight, fontSize: markHeight * 0.20))
                                    .opacity(reduceMotion || t > 1.4 ? 0 : 1)
                            }
                            .scaleEffect(0.96 + 0.04 * appear).opacity(appear)
                        Capsule().fill(mint.opacity(0.80)).frame(width: 52 * light, height: 2)
                            .shadow(color: mint.opacity(0.6), radius: 7).opacity(appear)
                    }
                }.frame(width: geometry.size.width, height: geometry.size.height)
            }
        }
        .ignoresSafeArea().allowsHitTesting(true)
        .accessibilityElement(children: .ignore).accessibilityLabel("NUKE BOY")
    }
}

@MainActor private enum KeyFeedback {
    static let generator=UIImpactFeedbackGenerator(style:.soft)
    static func tap() {
        guard !ProcessInfo.processInfo.arguments.contains("--quiet-test"),
              UserDefaults.standard.object(forKey:"keyHaptics") as? Bool ?? true else {return}
        generator.impactOccurred(intensity:0.35)
        generator.prepare()
    }
}

@MainActor private final class NukeBoySounds {
    static let shared = NukeBoySounds()
    private var players: [String:AVAudioPlayer] = [:]
    private var lastTurn = -Double.infinity
    private init() {
        // Shared defaults for startup, cover switching and docking sounds.
        UserDefaults.standard.register(defaults:["interfaceSoundsEnabled":true,"interfaceSoundVolume":1.0])
        for name in ["startup","turn","settle"] {
            if let url=Bundle.main.url(forResource:"interface-"+name,withExtension:"wav",subdirectory:"Web/audio"),let player=try? AVAudioPlayer(contentsOf:url) {
                player.volume = name == "startup" ? 0.85 : name == "turn" ? 0.40 : 0.48
                players[name]=player
            }
        }
    }
    func play(_ name:String) {
        #if targetEnvironment(simulator)
        let quiet = true
        #else
        let quiet = ProcessInfo.processInfo.arguments.contains("--quiet-test")
        #endif
        guard !quiet,UserDefaults.standard.object(forKey:"interfaceSoundsEnabled") == nil || UserDefaults.standard.bool(forKey:"interfaceSoundsEnabled") else {return}
        guard let player=players[name] else {return}
        let now=ProcessInfo.processInfo.systemUptime
        if name == "turn" {guard now-lastTurn>=0.085 else {return};lastTurn=now}
        let session=AVAudioSession.sharedInstance()
        if session.category != .ambient {try? session.setCategory(.ambient,options:.mixWithOthers)}
        try? session.setActive(true)
        let volume=UserDefaults.standard.object(forKey:"interfaceSoundVolume") == nil ? 1 : UserDefaults.standard.double(forKey:"interfaceSoundVolume")
        player.volume=Float(max(0,min(1,volume)))*(name == "startup" ? 0.85 : name == "turn" ? 0.40 : 0.48)
        player.currentTime=0;player.play()
    }
}

/// Soft pearl/silk lighting rather than a pure-white page.
private struct SilkWhiteSurface: View {
    var body: some View {
        GeometryReader { geometry in
            let w=geometry.size.width, h=geometry.size.height
            ZStack {
                LinearGradient(colors:[Color(red:0.88,green:0.89,blue:0.88),Color(red:0.96,green:0.95,blue:0.92),Color(red:0.89,green:0.90,blue:0.90)],startPoint:.topLeading,endPoint:.bottomTrailing)
                Ellipse().fill(Color.white.opacity(0.64)).frame(width:w*1.25,height:h*0.47)
                    .rotationEffect(.degrees(-17)).blur(radius:32).position(x:w*0.48,y:h*0.32)
                Ellipse().fill(Color(red:0.65,green:0.66,blue:0.64).opacity(0.12)).frame(width:w*1.25,height:h*0.16)
                    .rotationEffect(.degrees(-17)).blur(radius:26).position(x:w*0.50,y:h*0.57)
                Ellipse().fill(Color.white.opacity(0.47)).frame(width:w*1.38,height:h*0.25)
                    .rotationEffect(.degrees(-17)).blur(radius:23).position(x:w*0.57,y:h*0.74)
                LinearGradient(colors:[Color.white.opacity(0.09),.clear,Color.black.opacity(0.035)],startPoint:.top,endPoint:.bottom)
            }.frame(width:w,height:h).clipped()
        }.drawingGroup(opaque:true).ignoresSafeArea().allowsHitTesting(false)
    }
}

private struct NukeSettingsBindings {
    var aspect:Binding<String>; var resolution:Binding<String>; var handheld:Binding<Bool>; var arrangement:Binding<String>
    var deck:Binding<String>
    var volume:Binding<Double>; var muted:Binding<Bool>; var performance:Binding<Bool>
    var joystick:Binding<String>; var cursorSpeed:Binding<Double>; var confirm:Binding<String>
    var layout:Binding<String>; var panel:Binding<String>; var lighting:Binding<Bool>
    var custom:Binding<Bool>; var mouseModule:Binding<Bool>
}
private enum NukeSettingsCategory:String,CaseIterable {
    case appearance,display,audio,controls,games,help
    var title:String {switch self {case .appearance:return "首页外观";case .display:return "画面与性能";case .audio:return "声音";case .controls:return "操控";case .games:return "游戏管理";case .help:return "帮助与关于"}}
    var icon:String {switch self {case .appearance:return "house";case .display:return "display";case .audio:return "speaker.wave.2";case .controls:return "gamecontroller";case .games:return "square.3.layers.3d";case .help:return "info.circle"}}
    var shortTitle:String {switch self {case .appearance:return "外观";case .display:return "画面";case .audio:return "声音";case .controls:return "操控";case .games:return "游戏";case .help:return "帮助"}}
    var perGame:Bool {self == .display || self == .audio || self == .controls}
}
private struct SatinControlStyle:ButtonStyle {
    let light:Bool
    var primary=false
    func makeBody(configuration:Configuration)->some View {
        configuration.label.font(.system(size:14,weight:.semibold))
            .padding(.horizontal,18).frame(minHeight:36)
            .foregroundStyle(primary ? (light ? Color.white : Color(white:0.12)) : (light ? Color(white:0.20) : Color(white:0.86)))
            .background {
                RoundedRectangle(cornerRadius:11).fill(LinearGradient(colors:primary ? (light ? [Color(red:0.22,green:0.48,blue:0.40),Color(red:0.06,green:0.29,blue:0.23)] : [Color(white:0.89),Color(white:0.63)]) : (light ? [Color.white.opacity(0.65),Color.white.opacity(0.12)] : [Color.white.opacity(0.09),Color.white.opacity(0.025)]),startPoint:.topLeading,endPoint:.bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(light ? Color.black.opacity(0.09) : Color.white.opacity(primary ? 0.45 : 0.16),lineWidth:0.6))
            }.opacity(configuration.isPressed ? 0.7 : 1)
    }
}

private struct NukeSettingsView:View {
    @AppStorage("keyHaptics") private var keyHaptics=true
    @AppStorage("san11VideoMode") private var san11VideoMode="auto"
    @State private var guideTopic="start"
    @AppStorage("powerMode") private var powerMode="auto"
    @AppStorage("showTrackpadButtons",store:.standard) private var showTrackpadButtons=false
    @AppStorage("homePresentation",store:.standard) private var homePresentation="posters"
    private var controlDeckMode:String {
        get {prefs.deck.wrappedValue}
        nonmutating set {prefs.deck.wrappedValue=newValue}
    }
    @AppStorage("portraitScreenFillV1") private var portraitScreenFill=true
    @AppStorage("handheldScreenFill") private var handheldScreenFill=true
    @AppStorage("dividerAdjustmentEnabled",store:.standard) private var dividerAdjustmentEnabled=false
    @AppStorage("manualPortraitHeight",store:.standard) private var manualPortraitHeight=true
    @AppStorage("portraitUpperFraction",store:.standard) private var portraitUpperFraction=0.50

    @AppStorage("showChineseButtonLabels") private var showChineseButtonLabels=false
    @ObservedObject var model:LauncherModel
    @Binding var theme:String
    let prefs:NukeSettingsBindings
    let close:()->Void
    let importGames:()->Void
    let editControls:()->Void
    let selectGame:(GameArchive,String)->Void
    @State private var previewImage:UIImage?
    @State private var settingsPortrait=false
    @State private var narrowLayout=false
    @State private var category:NukeSettingsCategory
    @State private var gamePage=0
    @State private var pendingDeletion:GameArchive?
    @State private var gameSizes:[String:Int64]=[:]
    @State private var legalPresented=false
    @State private var logsPresented=false
    @AppStorage("interfaceSoundsEnabled",store:.standard) private var sounds=true
    @AppStorage("interfaceSoundVolume",store:.standard) private var interfaceVolume=1.0
    @AppStorage("launcherMotionReduced",store:.standard) private var reducedMotion=false
    @AppStorage("showCoverReflection",store:.standard) private var reflection=true
    private var light:Bool {theme == "light"}
    private var ink:Color {Color(white:light ? 0.14 : 0.90)}
    private var secondary:Color {ink.opacity(0.57)}
    private var accent:Color {light ? Color(red:0.08,green:0.37,blue:0.28) : Color(white:0.77)}
    init(model:LauncherModel,theme:Binding<String>,prefs:NukeSettingsBindings,initial:String,close:@escaping()->Void,importGames:@escaping()->Void,editControls:@escaping()->Void,selectGame:@escaping(GameArchive,String)->Void) {
        self.model=model;_theme=theme;self.prefs=prefs;self.close=close;self.importGames=importGames;self.editControls=editControls;self.selectGame=selectGame
        var section=NukeSettingsCategory(rawValue:initial) ?? .appearance
        #if targetEnvironment(simulator)
        if let flag=ProcessInfo.processInfo.arguments.first(where:{$0.hasPrefix("--settings-section=")}),let value=NukeSettingsCategory(rawValue:String(flag.dropFirst("--settings-section=".count))) {section=value}
        #endif
        _category=State(initialValue:section)
    }
    var body:some View {
        GeometryReader { geometry in
            let narrow=geometry.size.width<700 || geometry.size.width<geometry.size.height
            let compact=geometry.size.height<600 || narrow
            let sidebar=min(235.0,max(150.0,geometry.size.width*0.205))
            Group {
            if category == .help {
                NukeGuideExperience(light:light,selected:$guideTopic,close:close,backToSettings:{category = .appearance},showLicenses:{legalPresented=true},showLogs:{logsPresented=true})
            } else if geometry.size.width < geometry.size.height {
                thumbSettings(size:geometry.size)
            } else {
            HStack(spacing:0) {
                if !narrow {
                VStack(alignment:.leading,spacing:compact ? 8 : 18) {
                    Text("设置").font(.system(size:compact ? 24 : 32,weight:.bold)).padding(.bottom,compact ? 8 : 20)
                    ForEach(NukeSettingsCategory.allCases,id:\.self) { item in
                        Button {category=item} label: {
                            HStack(spacing:12) {
                                Image(systemName:item.icon).font(.system(size:19,weight:.regular)).frame(width:24)
                                Text(item.title).font(.system(size:compact ? 14 : 18,weight:category==item ? .semibold : .medium))
                                Spacer(minLength:0)
                            }.padding(.horizontal,12).frame(height:compact ? 38 : 50)
                                .foregroundStyle(category==item ? accent : ink.opacity(0.85))
                                .background {
                                    if category==item {
                                        RoundedRectangle(cornerRadius:11).fill(LinearGradient(colors:light ? [accent.opacity(0.15),accent.opacity(0.09)] : [Color.white.opacity(0.17),Color.white.opacity(0.065)],startPoint:.topLeading,endPoint:.bottomTrailing))
                                            .overlay(RoundedRectangle(cornerRadius:11).strokeBorder(Color.white.opacity(light ? 0.25 : 0.15),lineWidth:0.6))
                                            .shadow(color:.black.opacity(light ? 0 : 0.18),radius:5,y:3)
                                    }
                                }
                        }.buttonStyle(.plain).accessibilityIdentifier("settings_\(item.rawValue)")
                    }
                    Spacer(minLength:0)
                    Rectangle().fill(ink.opacity(0.12)).frame(height:0.5)
                    Text("NUKE BOY").font(.system(size:13,weight:.bold)).tracking(1.2).foregroundStyle(secondary).padding(.top,6)
                }.padding(.horizontal,14).padding(.vertical,compact ? 16 : 28).frame(width:sidebar)
                    .background(light ? Color.white.opacity(0.12) : Color.white.opacity(0.025))
                Rectangle().fill(ink.opacity(0.12)).frame(width:0.5)
                }
                VStack(alignment:.leading,spacing:compact ? 12 : 22) {
                    HStack(spacing:12) {
                        Group {
                            if narrow {
                                Menu {ForEach(NukeSettingsCategory.allCases,id:\.self) {item in Button {category=item} label: {Label(item.title,systemImage:item.icon)}}} label: {
                                    Label(category.title,systemImage:"chevron.down").font(.system(size:20,weight:.bold))
                                }.accessibilityIdentifier("settingsCategoryMenu")
                            } else {Text(category.title).font(.system(size:31,weight:.bold))}
                        }.lineLimit(1).minimumScaleFactor(0.75)
                        if category.perGame,let game=model.game {
                            Menu {
                                ForEach(model.games) {item in Button(item.profile.platform.rawValue+" · "+item.profile.title) {selectGame(item,category.rawValue)} }
                            } label: {
                                HStack(spacing:7) {Text(game.profile.title).lineLimit(1);Image(systemName:"chevron.down").font(.system(size:10,weight:.semibold))}
                                    .font(.system(size:12,weight:.medium)).padding(.horizontal,11).frame(height:32)
                                    .background(ink.opacity(0.045),in:RoundedRectangle(cornerRadius:9))
                                    .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(ink.opacity(0.12),lineWidth:0.6))
                            }.frame(maxWidth:narrow ? 100 : 240).disabled(model.running).accessibilityLabel("当前游戏")
                        } else if category == .appearance {
                            Text("全局").font(.system(size:12,weight:.semibold)).foregroundStyle(accent).padding(.horizontal,11).padding(.vertical,5).background(accent.opacity(0.10),in:Capsule())
                        }
                        Spacer(minLength:0)
                        Button(model.running ? "继续" : "完成",action:close).buttonStyle(SatinControlStyle(light:light,primary:true)).accessibilityIdentifier("settingsDone")
                    }.frame(minHeight:38)
                    Rectangle().fill(ink.opacity(0.10)).frame(height:0.5)
                    Group {
                        if geometry.size.height<520 {portraitCards} else {content(compact:compact)}
                    }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.topLeading)
                    HStack(spacing:12) {
                        if model.running && narrow {
                            Menu("更多") {
                                Button("同步存档") {model.save()}
                                ForEach([("Esc","Escape",27),("回车","Enter",13),("空格"," ",32),("Tab","Tab",9)],id:\.0) {item in Button(item.0) {model.key(item.1,item.2)}}
                                Button("退出游戏",role:.destructive) {close();model.stop()}
                            }
                        }
                        if model.running && !narrow {
                            Button {model.save()} label: {Label("同步存档",systemImage:"externaldrive")}
                            Menu {
                                ForEach([("Esc","Escape",27),("回车","Enter",13),("空格"," ",32),("Tab","Tab",9),("←","ArrowLeft",37),("↑","ArrowUp",38),("↓","ArrowDown",40),("→","ArrowRight",39)],id:\.0) {item in Button(item.0) {model.key(item.1,item.2)}}
                            } label: {Label("快捷键",systemImage:"keyboard")}
                            Button("退出游戏",role:.destructive) {close();model.stop()}
                        }
                        Spacer(minLength:0)
                        if category != .games && category != .help {
                            Button("恢复本页默认",action:resetPage).foregroundStyle(secondary)
                        }
                    }.font(.system(size:12,weight:.medium)).buttonStyle(.plain).frame(height:26)
                }.padding(compact ? 18 : 30)
            }
            }
            }.frame(width:geometry.size.width,height:geometry.size.height)
                .onAppear {narrowLayout=narrow;settingsPortrait=geometry.size.width<geometry.size.height}
                .onChange(of:narrow) {_,value in narrowLayout=value}
                .onChange(of:geometry.size) {_,size in settingsPortrait=size.width<size.height}
        }.background {if light {SilkWhiteSurface()} else {SilkBlackSurface()}}
            .foregroundStyle(ink).tint(accent).preferredColorScheme(light ? .light : .dark)
            .statusBarHidden(true).persistentSystemOverlays(.hidden)
            .alert("删除已导入的游戏？",isPresented:Binding(get:{pendingDeletion != nil},set:{if !$0 {pendingDeletion=nil}})) {
                Button("取消",role:.cancel) {pendingDeletion=nil}
                Button("删除游戏及本地数据",role:.destructive) {
                    if let game=pendingDeletion {model.deleteGame(game)}
                    pendingDeletion=nil;gamePage=min(gamePage,max(0,(model.games.count-1)/3))
                }
            } message: {Text("将删除“\(pendingDeletion?.profile.title ?? "")”的游戏文件、缓存和本地存档。原始导入 ZIP 不受影响；需要保留存档时请先导出。")}
            .task(id:model.games.map(\.id)) {
                let games=model.games
                gameSizes=await Task.detached(priority:.utility) {
                    Dictionary(uniqueKeysWithValues:games.map {($0.id,ArchiveStore.diskUsage(for:$0))})
                }.value
            }
            .sheet(isPresented:$legalPresented) {NukeLegalView().tint(accent)}
            .onAppear {
                #if INTERNAL_DIAGNOSTICS
                if ProcessInfo.processInfo.arguments.contains("--active-probes") {logsPresented=true}
                #endif
                if ActiveDiagnostics.shared.needsResume {logsPresented=true}
            }
            .fullScreenCover(isPresented:$logsPresented) {NukeLogViewer(games:model.games,selectedGameID:model.game?.id,light:light)}
            .task {
                if model.running,let web=model.webView {
                    web.takeSnapshot(with:nil) {image,_ in previewImage=image}
                }
                #if targetEnvironment(simulator)
                if let flag=ProcessInfo.processInfo.arguments.first(where:{$0.hasPrefix("--qa-settings-game=")}),let game=model.games.first(where:{$0.profileID==String(flag.dropFirst("--qa-settings-game=".count))}),game.id != model.game?.id {
                    try? await Task.sleep(nanoseconds:400_000_000)
                    selectGame(game,category.rawValue)
                }
                #endif
            }
    }
    @ViewBuilder private var portraitCards:some View {
        switch category {
        case .display:
            TabView {
                ScrollView { group("画面") {
                row("画面比例") {
                    Picker("画面比例",selection:prefs.aspect) {Text("原始").tag("original");Text("16:9").tag("wide");Text("16:10").tag("classicWide");Text("21:9").tag("ultrawide");Text("铺满").tag("screen");Text("裁切").tag("crop")}.pickerStyle(.menu).disabled(prefs.handheld.wrappedValue)
                };line
                row(settingsPortrait ? "竖屏铺满上屏":"横屏掌机铺满") {Toggle("铺满",isOn:settingsPortrait ? $portraitScreenFill:$handheldScreenFill).labelsHidden().disabled(!settingsPortrait && !prefs.handheld.wrappedValue)};line
                row("输出分辨率") {Picker("输出分辨率",selection:prefs.resolution) {Text("\(model.game?.profile.width ?? 640) × \(model.game?.profile.height ?? 480) · 原生").tag("native");Text("960 × 720").tag("960x720");Text("1280 × 960").tag("1280x960");Text("随设备").tag("device")}.pickerStyle(.menu)};line
                row("显示方式") {displayModePicker}
            }
            if model.game?.profileID == "san11pk" {
                group("游戏视频") {
                    row("视频播放") {
                        if San11VideoCompatibility.requiresSkip(hardware:DeviceHardware.identifier) {
                            Text("跳过 · iPad Air 7")
                        } else {
                            Picker("视频播放",selection:$san11VideoMode) {Text("自动").tag("auto");Text("播放").tag("play");Text("跳过").tag("skip")}.pickerStyle(.menu)
                        }
                    }
                    Text("iPad Air 7 启动前固定跳过视频，其他机型自动模式保留视频。跳过也会关闭过场；下次启动生效。").font(.system(size:11)).foregroundStyle(secondary).padding(.horizontal,15).padding(.bottom,12)
                }
            } }.scrollBounceBehavior(.basedOnSize).padding(.bottom,24)

                ScrollView { group("性能") {
                row("性能策略") {Picker("性能策略",selection:$powerMode) {Text("自动").tag("auto");Text("优先流畅").tag("performance");Text("省电降温").tag("cool")}.pickerStyle(.menu).accessibilityIdentifier("powerModePicker")};line
                row("显示性能参数") {Toggle("显示性能参数",isOn:prefs.performance).labelsHidden()}
                Text("自动随系统温度调整；省电降温以帧率换取更低负载。性能参数可显示帧率与运行占用。").font(.system(size:11)).foregroundStyle(secondary).padding(.horizontal,15).padding(.bottom,12)
            } }.scrollBounceBehavior(.basedOnSize).padding(.bottom,24)
            }.tabViewStyle(.page(indexDisplayMode:.always)).accessibilityIdentifier("settingsCardPages").id(category)
        case .audio:
            TabView {
                ScrollView { group("当前游戏") {
                row("游戏音量") {Slider(value:prefs.volume,in:0...1).frame(maxWidth:240);Text("\(Int(prefs.volume.wrappedValue*100))%").monospacedDigit().frame(width:40)};line
                row("静音") {Toggle("静音",isOn:prefs.muted).labelsHidden()}
            } }.scrollBounceBehavior(.basedOnSize).padding(.bottom,24)
                ScrollView { group("全局界面音效") {
                row("深空能量 · B") {Toggle("界面音效",isOn:$sounds).labelsHidden()};line
                row("界面音量") {Slider(value:$interfaceVolume,in:0...1).frame(maxWidth:240);Text("\(Int(interfaceVolume*100))%").monospacedDigit().frame(width:40)}
            } }.scrollBounceBehavior(.basedOnSize).padding(.bottom,24)
            }.tabViewStyle(.page(indexDisplayMode:.always)).accessibilityIdentifier("settingsCardPages").id(category)
        case .controls:
            TabView {
                ScrollView {group("掌机面板") {
                    row("调整分界线") {Toggle("调整分界线",isOn:$dividerAdjustmentEnabled).labelsHidden().accessibilityIdentifier("dividerAdjustmentEnabled")};line
                    row("控制面板") {Picker("控制面板",selection:Binding(get:{controlDeckMode},set:{controlDeckMode=$0;prefs.handheld.wrappedValue=true})) {Text("手柄").tag("gamepad");Text(model.game?.profile.platform == .pc ? "NUKE DESK · 仅竖屏":"游戏键盘 · 仅竖屏").tag("keyboard").disabled(!settingsPortrait)}.pickerStyle(.menu)};line
                    row("掌机布局") {Picker("掌机布局",selection:prefs.arrangement) {Text("自动").tag("auto");Text("左右握持").tag("sides");Text("上下屏").tag("stacked")}.pickerStyle(.menu)};line
                    if model.game?.profile.gba == true || model.game?.profile.fc == true || model.game?.profile.arcade == true {
                    row("按键面板皮肤") {Picker("掌机手柄皮肤",selection:Binding(get:{FCSkin(rawValue:prefs.panel.wrappedValue) ?? .classic},set:{prefs.panel.wrappedValue=$0.rawValue})) {ForEach(FCSkin.allCases,id:\.self) {skin in Text(skin.name).tag(skin)}}.pickerStyle(.menu)}
                } else {row("面板材质") {Picker("面板材质",selection:prefs.panel) {Text("石墨黑").tag("graphite");Text("暖瓷白").tag("ivory")}.pickerStyle(.menu)}}
                }}.scrollBounceBehavior(.basedOnSize).padding(.bottom,24)
                ScrollView {group("摇杆") {
                    row("摇杆用途") {Picker("摇杆用途",selection:prefs.joystick) {Text("光标").tag("cursor");Text("视角").tag("camera")}.pickerStyle(.menu)};line
                    row("光标速度") {Text(String(format:"%.1f×",prefs.cursorSpeed.wrappedValue)).monospacedDigit()}
                    Slider(value:prefs.cursorSpeed,in:0.5...2,step:0.1).disabled(prefs.joystick.wrappedValue != "cursor").padding(.horizontal,15).padding(.bottom,12)
                }}.scrollBounceBehavior(.basedOnSize).padding(.bottom,24)
                ScrollView {group("按键") {
                    row("确认键") {Picker("确认键",selection:prefs.confirm) {Text("鼠标左键").tag("click");Text("回车").tag("enter")}.pickerStyle(.menu)};line
                    row("按键排列") {Picker("按键排列",selection:prefs.layout) {Text("斜列").tag("slanted");Text("菱形").tag("diamond");Text("两列").tag("grid");Text("纵向").tag("column")}.pickerStyle(.menu)};line
                    row("触摸板左右键") {Toggle("显示触摸板左右键",isOn:$showTrackpadButtons).labelsHidden().accessibilityIdentifier("showTrackpadButtons")};line
                    row("按键中文标注") {Toggle("按键中文标注",isOn:$showChineseButtonLabels).labelsHidden().accessibilityIdentifier("showChineseButtonLabels")}
                }}.scrollBounceBehavior(.basedOnSize).padding(.bottom,24)
                ScrollView {group("触摸与自定义") {
                    row("鼠标按键模块") {Toggle("鼠标按键模块",isOn:prefs.mouseModule).labelsHidden()};line
                    row("触摸光效") {Toggle("触摸光效",isOn:prefs.lighting).labelsHidden()};line
                row("按键轻震") {Toggle("按键轻震",isOn:$keyHaptics).labelsHidden().accessibilityIdentifier("keyHaptics")};line
                    row("自定义位置") {Toggle("自定义位置",isOn:prefs.custom).labelsHidden()}
                    Button("编辑按键位置",action:editControls).buttonStyle(SatinControlStyle(light:light)).disabled(!model.running || !prefs.handheld.wrappedValue).padding(.horizontal,12).padding(.bottom,12)
                }}.scrollBounceBehavior(.basedOnSize).padding(.bottom,24)
            }.tabViewStyle(.page(indexDisplayMode:.always)).accessibilityIdentifier("settingsCardPages").id(category)
        case .help:
            NukeGuideView(light:light,selected:$guideTopic,showIllustration:!settingsPortrait,showLicenses:{legalPresented=true},showLogs:{logsPresented=true})
        case .appearance: appearance
        case .games: ScrollView {games}.scrollBounceBehavior(.basedOnSize)
        }
    }
    private func thumbSettings(size:CGSize)->some View {
        let top=max(100,size.height*min(0.60,max(0.25,portraitUpperFraction)))
        return VStack(spacing:0) {
            VStack(spacing:12) {
                Label(category.title,systemImage:category.icon).font(.system(size:22,weight:.semibold))
                Group {
                    if category == .help {NukeGuideDiagram(kind:guideTopic,light:light)}
                    else if let image=previewImage {Image(uiImage:image).resizable().scaledToFit()}
                    else if let game=model.game,let image=PosterArtwork.image(game.profileID) {Image(uiImage:image).resizable().scaledToFill()}
                    else {NukeThemePreview(light:light)}
                }.frame(width:min(size.width*0.84,top*0.60*4/3),height:top*0.60)
                    .background(.black.opacity(0.08)).clipShape(RoundedRectangle(cornerRadius:14))
                    .overlay(RoundedRectangle(cornerRadius:14).strokeBorder(ink.opacity(0.14),lineWidth:0.7))
                Text(category == .help ? "选择下方主题，按步骤阅读" : "上屏高度 \(Int((portraitUpperFraction*100).rounded()))%").font(.system(size:13,weight:.medium)).foregroundStyle(secondary)
            }.allowsHitTesting(false).frame(maxWidth:.infinity).frame(height:top)
            VStack(spacing:8) {
                LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:6),count:3),spacing:6) {
                    ForEach(NukeSettingsCategory.allCases,id:\.self) {item in
                        Button {category=item} label: {
                            Label(item.shortTitle,systemImage:item.icon).font(.system(size:13,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                                .frame(maxWidth:.infinity,minHeight:38)
                                .background(LinearGradient(colors:category==item ? (light ? [accent.opacity(0.95),accent] : [Color(white:0.86),Color(white:0.62)]) : (light ? [Color.white.opacity(0.75),Color.white.opacity(0.28)] : [Color(white:0.22),Color(white:0.13)]),startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:10))
                                .foregroundStyle(category==item ? (light ? Color.white : Color(white:0.12)) : ink)
                                .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(ink.opacity(0.14),lineWidth:0.7))
                        }.buttonStyle(.plain).accessibilityIdentifier("settings_\(item.rawValue)")
                    }
                }
                portraitCards.frame(maxWidth:.infinity,maxHeight:.infinity)
                HStack {
                    Menu {
                        if !model.running {ForEach(model.games) {game in Button(game.profile.platform.rawValue+" · "+game.profile.title) {selectGame(game,category.rawValue)}}}
                        if model.running {Button("同步存档") {model.save()}}
                        if category != .games && category != .help {Button("恢复本页默认",action:resetPage)}
                    } label: {Label("更多",systemImage:"ellipsis")}.buttonStyle(SatinControlStyle(light:light))
                    Spacer()
                    Button(action:close) {Text(model.running ? "继续游戏" : "完成").frame(maxWidth:.infinity)}.buttonStyle(SatinControlStyle(light:light,primary:true)).accessibilityIdentifier("settingsDone")
                }
                Text("NUKE BOY").font(.system(size:10,weight:.medium)).tracking(2).foregroundStyle(secondary).allowsHitTesting(false)
            }.padding(.horizontal,12).padding(.top,12).padding(.bottom,8)
                .background {
                    LinearGradient(colors:light ? [Color(red:0.93,green:0.91,blue:0.87),Color(red:0.86,green:0.84,blue:0.80)] : [Color(white:0.16),Color(white:0.085)],startPoint:.topLeading,endPoint:.bottomTrailing)
                        .ignoresSafeArea(.container,edges:.bottom)
                }.overlay(alignment:.top) {Rectangle().fill(ink.opacity(0.20)).frame(height:1).allowsHitTesting(false)}
                .frame(maxWidth:.infinity,maxHeight:.infinity)
        }.frame(width:size.width,height:size.height)
    }
    @ViewBuilder private func content(compact:Bool)->some View {
        switch category {
        case .appearance:appearance
        case .display:display
        case .audio:audio
        case .controls:controls
        case .games:games
        case .help:help
        }
    }
    private func group<Content:View>(_ title:String?=nil,@ViewBuilder content:()->Content)->some View {
        VStack(alignment:.leading,spacing:0) {
            if let title {Text(title).font(.system(size:14,weight:.semibold)).foregroundStyle(secondary).padding(.horizontal,15).padding(.top,11).padding(.bottom,3)}
            content()
        }.background {
            RoundedRectangle(cornerRadius:15).fill(LinearGradient(colors:light ? [Color.white.opacity(0.62),Color.white.opacity(0.27)] : [Color(white:0.17).opacity(0.88),Color(white:0.10).opacity(0.88)],startPoint:.topLeading,endPoint:.bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(LinearGradient(colors:[Color.white.opacity(light ? 0.8 : 0.32),ink.opacity(0.07),Color.white.opacity(light ? 0.3 : 0.10)],startPoint:.topLeading,endPoint:.bottomTrailing),lineWidth:0.6))
                .shadow(color:.black.opacity(light ? 0.025 : 0.19),radius:9,y:4)
        }
    }
    private func row<Content:View>(_ title:String,@ViewBuilder content:()->Content)->some View {
        HStack(spacing:10) {Text(title).font(.system(size:14,weight:.medium)).lineLimit(2).fixedSize(horizontal:false,vertical:true);Spacer(minLength:4);content().lineLimit(1).minimumScaleFactor(0.75)}
            .font(.system(size:13)).frame(minHeight:42).padding(.horizontal,15)
    }
    private var line:some View {Rectangle().fill(ink.opacity(0.10)).frame(height:0.5).padding(.horizontal,15)}
    private var appearance:some View {
        VStack(alignment:.leading,spacing:12) {
            group {
                row("首页样式") {Picker("首页样式",selection:$homePresentation) {Text("海报墙").tag("posters");Text("NUKE DESK 桌面").tag("desktop")}.pickerStyle(.menu)}
            }
            Text("首页主题").font(.system(size:15,weight:.semibold))
            HStack(spacing:14) {themeTile("丝绸白",value:"light");themeTile("缎光黑",value:"dark")}
            group {
                row("动效强度") {Picker("动效强度",selection:$reducedMotion) {Text("标准").tag(false);Text("减弱").tag(true)}.pickerStyle(.segmented).frame(width:155)}
                line
                row("封面倒影") {Toggle("封面倒影",isOn:$reflection).labelsHidden()}
            }
        }
    }
    private func themeTile(_ title:String,value:String)->some View {
        Button {theme=value} label: {
            HStack(spacing:10) {
                RoundedRectangle(cornerRadius:10)
                    .fill(LinearGradient(colors:value=="light" ? [Color(red:0.98,green:0.97,blue:0.94),Color(red:0.83,green:0.84,blue:0.82),Color(red:0.96,green:0.95,blue:0.92)] : [Color(white:0.30),Color(white:0.08),Color(white:0.18)],startPoint:.topLeading,endPoint:.bottomTrailing))
                    .overlay(RoundedRectangle(cornerRadius:10).strokeBorder(Color.white.opacity(0.4),lineWidth:0.6))
                    .frame(width:38,height:38)
                Text(title).font(.system(size:14,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength:0)
                Image(systemName:theme==value ? "checkmark.circle.fill" : "circle").font(.system(size:18)).foregroundStyle(theme==value ? accent : secondary)
            }.padding(12).frame(maxWidth:.infinity).frame(height:64)
                .background(light ? Color.white.opacity(0.30) : Color.white.opacity(0.035),in:RoundedRectangle(cornerRadius:15))
                .overlay(RoundedRectangle(cornerRadius:15).strokeBorder(theme==value ? accent : ink.opacity(0.10),lineWidth:theme==value ? 1.4 : 0.6))
        }.buttonStyle(.plain).accessibilityIdentifier("theme_\(value)")
    }
    private var displayModePicker:some View {
        Picker("显示方式",selection:Binding<String>(get:{
            prefs.handheld.wrappedValue ? "handheld" : prefs.aspect.wrappedValue == "screen" ? "stretch" : "standalone"
        },set:{mode in
            prefs.handheld.wrappedValue = mode == "handheld"
            if mode == "stretch" {prefs.aspect.wrappedValue="screen"}
            else if prefs.aspect.wrappedValue == "screen" {prefs.aspect.wrappedValue="original"}
        })) {
            Text("掌机布局").tag("handheld")
            Text("独立画面").tag("standalone")
            Text("全屏拉伸").tag("stretch")
        }.pickerStyle(.menu)
    }
    private var display:some View {
        VStack(alignment:.leading,spacing:14) {
            group("画面") {
                row("画面比例") {
                    Picker("画面比例",selection:prefs.aspect) {Text("原始").tag("original");Text("16:9").tag("wide");Text("16:10").tag("classicWide");Text("21:9").tag("ultrawide");Text("铺满").tag("screen");Text("裁切").tag("crop")}.pickerStyle(.menu).disabled(prefs.handheld.wrappedValue)
                };line
                row(settingsPortrait ? "竖屏铺满上屏":"横屏掌机铺满") {Toggle("铺满",isOn:settingsPortrait ? $portraitScreenFill:$handheldScreenFill).labelsHidden().disabled(!settingsPortrait && !prefs.handheld.wrappedValue)};line
                row("输出分辨率") {Picker("输出分辨率",selection:prefs.resolution) {Text("\(model.game?.profile.width ?? 640) × \(model.game?.profile.height ?? 480) · 原生").tag("native");Text("960 × 720").tag("960x720");Text("1280 × 960").tag("1280x960");Text("随设备").tag("device")}.pickerStyle(.menu)};line
                row("显示方式") {displayModePicker}
            }

            if model.game?.profileID == "san11pk" {
                group("游戏视频") {
                    row("视频播放") {
                        if San11VideoCompatibility.requiresSkip(hardware:DeviceHardware.identifier) {
                            Text("跳过 · iPad Air 7")
                        } else {
                            Picker("视频播放",selection:$san11VideoMode) {Text("自动").tag("auto");Text("播放").tag("play");Text("跳过").tag("skip")}.pickerStyle(.menu)
                        }
                    }
                    Text("iPad Air 7 启动前固定跳过视频，其他机型自动模式保留视频。跳过也会关闭过场；下次启动生效。").font(.system(size:11)).foregroundStyle(secondary).padding(.horizontal,15).padding(.bottom,12)
                }
            }            
            group("性能") {
                row("性能策略") {Picker("性能策略",selection:$powerMode) {Text("自动").tag("auto");Text("优先流畅").tag("performance");Text("省电降温").tag("cool")}.pickerStyle(.menu).accessibilityIdentifier("powerModePicker")};line
                row("显示性能参数") {Toggle("显示性能参数",isOn:prefs.performance).labelsHidden()}
                Text("自动随系统温度调整；省电降温以帧率换取更低负载。性能参数可显示帧率与运行占用。").font(.system(size:11)).foregroundStyle(secondary).padding(.horizontal,15).padding(.bottom,12)
            }
        }
    }
    private var audio:some View {
        VStack(spacing:14) {
            group("当前游戏") {
                row("游戏音量") {Slider(value:prefs.volume,in:0...1).frame(maxWidth:240);Text("\(Int(prefs.volume.wrappedValue*100))%").monospacedDigit().frame(width:40)};line
                row("静音") {Toggle("静音",isOn:prefs.muted).labelsHidden()}
            }
            group("全局界面音效") {
                row("深空能量 · B") {Toggle("界面音效",isOn:$sounds).labelsHidden()};line
                row("界面音量") {Slider(value:$interfaceVolume,in:0...1).frame(maxWidth:240);Text("\(Int(interfaceVolume*100))%").monospacedDigit().frame(width:40)}
            }
        }
    }
    private var controls:some View {
        (narrowLayout ? AnyLayout(VStackLayout(alignment:.leading,spacing:12)) : AnyLayout(HStackLayout(alignment:.top,spacing:14))) {
            group("摇杆与面板") {
                row("调整分界线") {Toggle("调整分界线",isOn:$dividerAdjustmentEnabled).labelsHidden().accessibilityIdentifier("dividerAdjustmentEnabled")};line
                row("控制面板") {Picker("控制面板",selection:Binding(get:{controlDeckMode},set:{controlDeckMode=$0;prefs.handheld.wrappedValue=true})) {Text("手柄").tag("gamepad");Text(model.game?.profile.platform == .pc ? "NUKE DESK · 仅竖屏":"游戏键盘 · 仅竖屏").tag("keyboard").disabled(!settingsPortrait)}.pickerStyle(.menu)};line
                    row("掌机布局") {Picker("掌机布局",selection:prefs.arrangement) {Text("自动").tag("auto");Text("左右握持").tag("sides");Text("上下屏").tag("stacked")}.pickerStyle(.menu)};line
                row("摇杆用途") {Picker("摇杆用途",selection:prefs.joystick) {Text("光标").tag("cursor");Text("视角").tag("camera")}.pickerStyle(.menu)};line
                row("光标速度") {Text(String(format:"%.1f×",prefs.cursorSpeed.wrappedValue)).monospacedDigit()}
                Slider(value:prefs.cursorSpeed,in:0.5...2,step:0.1).disabled(prefs.joystick.wrappedValue != "cursor").padding(.horizontal,15).padding(.bottom,12)
                line
                if model.game?.profile.gba == true || model.game?.profile.fc == true || model.game?.profile.arcade == true {
                    row("按键面板皮肤") {Picker("掌机手柄皮肤",selection:Binding(get:{FCSkin(rawValue:prefs.panel.wrappedValue) ?? .classic},set:{prefs.panel.wrappedValue=$0.rawValue})) {ForEach(FCSkin.allCases,id:\.self) {skin in Text(skin.name).tag(skin)}}.pickerStyle(.menu)}
                } else {row("面板材质") {Picker("面板材质",selection:prefs.panel) {Text("石墨黑").tag("graphite");Text("暖瓷白").tag("ivory")}.pickerStyle(.menu)}}
            }.frame(maxWidth:.infinity)
            group("按键与触摸") {
                row("确认键") {Picker("确认键",selection:prefs.confirm) {Text("鼠标左键").tag("click");Text("回车").tag("enter")}.pickerStyle(.menu)};line
                row("按键排列") {Picker("按键排列",selection:prefs.layout) {Text("斜列").tag("slanted");Text("菱形").tag("diamond");Text("两列").tag("grid");Text("纵向").tag("column")}.pickerStyle(.menu)};line
                row("鼠标按键模块") {Toggle("鼠标按键模块",isOn:prefs.mouseModule).labelsHidden()};line
                row("触摸光效") {Toggle("触摸光效",isOn:prefs.lighting).labelsHidden()};line
                row("按键轻震") {Toggle("按键轻震",isOn:$keyHaptics).labelsHidden().accessibilityIdentifier("keyHaptics")};line
                row("触摸板左右键") {Toggle("显示触摸板左右键",isOn:$showTrackpadButtons).labelsHidden().accessibilityIdentifier("showTrackpadButtons")};line
                    row("按键中文标注") {Toggle("按键中文标注",isOn:$showChineseButtonLabels).labelsHidden().accessibilityIdentifier("showChineseButtonLabels")};line
                row("自定义位置") {Toggle("自定义位置",isOn:prefs.custom).labelsHidden()}
                Button("编辑按键位置",action:editControls).buttonStyle(SatinControlStyle(light:light)).disabled(!model.running || !prefs.handheld.wrappedValue).padding(.horizontal,12).padding(.bottom,12)
            }.frame(maxWidth:.infinity)
        }
    }
    private var games:some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {Text("已导入 \(model.games.count) 款游戏").font(.system(size:14)).foregroundStyle(secondary);Spacer();Button {importGames()} label: {Label("导入游戏",systemImage:"plus")}.buttonStyle(SatinControlStyle(light:light,primary:true)).disabled(model.importing || model.running)}
            group {
                if !narrowLayout {
                    HStack {
                        Text("游戏文件夹").frame(maxWidth:.infinity,alignment:.leading)
                        Text("占用空间").frame(width:100,alignment:.trailing)
                        Text("操作").frame(width:86)
                    }.font(.system(size:12,weight:.medium)).foregroundStyle(secondary).padding(.horizontal,14).frame(height:32)
                    line
                }
                ForEach(Array(model.games.dropFirst(gamePage*3).prefix(3))) {game in
                    HStack(spacing:12) {
                        Image(systemName:"folder.fill").font(.system(size:30,weight:.regular)).foregroundStyle(accent).frame(width:40,height:42)
                        VStack(alignment:.leading,spacing:3) {
                            HStack(spacing:6) {
                                PlatformBadge(platform:game.profile.platform,compact:narrowLayout)
                                Text(game.profile.title).font(.system(size:13,weight:.semibold)).lineLimit(2)
                            }
                            if narrowLayout {Text(ByteCountFormatter.string(fromByteCount:gameSizes[game.id] ?? game.bytes,countStyle:.file)).font(.system(size:10)).foregroundStyle(secondary)}
                        }.frame(maxWidth:.infinity,alignment:.leading)
                        if !narrowLayout {Text(ByteCountFormatter.string(fromByteCount:gameSizes[game.id] ?? game.bytes,countStyle:.file)).font(.system(size:12)).monospacedDigit().foregroundStyle(secondary).frame(width:100,alignment:.trailing)}
                        let root=ArchiveStore.root(for:game)
                        if FileManager.default.fileExists(atPath:root.appendingPathComponent("saves.json").path) {ShareLink(item:root.appendingPathComponent("saves.json")) {Image(systemName:"square.and.arrow.up").frame(width:34,height:34)}.accessibilityLabel("导出\(game.profile.title)存档")} else if !narrowLayout {Color.clear.frame(width:34,height:34).accessibilityHidden(true)}
                        Button(role:.destructive) {pendingDeletion=game} label: {Image(systemName:"trash").frame(width:40,height:44)}
                            .disabled(model.running || model.importing).accessibilityLabel("删除\(game.profile.title)").accessibilityIdentifier("deleteGame_\(game.id)")
                    }.padding(.horizontal,14).padding(.vertical,7)
                    if game.id != model.games.last?.id {line}
                }
                if model.games.isEmpty {row("尚未导入游戏") {EmptyView()}}
            }
            if model.games.count>3 {
                HStack {Button("上一页") {gamePage=max(0,gamePage-1)}.disabled(gamePage==0);Spacer();Text("\(gamePage+1) / \((model.games.count+2)/3)");Spacer();Button("下一页") {gamePage+=1}.disabled((gamePage+1)*3>=model.games.count)}.font(.system(size:12))
            }
            if model.importing {HStack {Text(model.progressText).font(.caption);ProgressView(value:model.progress)}}
        }
    }
    private var help:some View {NukeGuideView(light:light,selected:$guideTopic,showLicenses:{legalPresented=true},showLogs:{logsPresented=true})}
    private func helpRow(_ icon:String,_ title:String,_ detail:String)->some View {
        HStack(spacing:10) {Image(systemName:icon).frame(width:22);VStack(alignment:.leading,spacing:3) {Text(title).font(.system(size:13,weight:.medium));Text(detail).font(.system(size:11)).foregroundStyle(secondary)};Spacer()}.padding(.horizontal,15).padding(.vertical,12)
    }
    private func resetPage() {
        switch category {
        case .appearance:homePresentation="posters";theme="light";reducedMotion=false;reflection=true
        case .display:san11VideoMode="auto";powerMode="auto";portraitScreenFill=true;handheldScreenFill=true;prefs.aspect.wrappedValue="original";prefs.resolution.wrappedValue="native";prefs.handheld.wrappedValue=true;prefs.performance.wrappedValue=false
        case .audio:prefs.volume.wrappedValue=1;prefs.muted.wrappedValue=false;sounds=true;interfaceVolume=1
        case .controls:prefs.joystick.wrappedValue="cursor";prefs.cursorSpeed.wrappedValue=1;prefs.confirm.wrappedValue="click";prefs.layout.wrappedValue="slanted";prefs.panel.wrappedValue="graphite";prefs.lighting.wrappedValue=true;keyHaptics=true;prefs.custom.wrappedValue=false;prefs.mouseModule.wrappedValue=false;prefs.arrangement.wrappedValue="auto"
        default:break
        }
    }
}

private struct NukeThemePreview:View {
    let light:Bool
    var body:some View {
        GeometryReader { geo in
            ZStack {
                if light {SilkWhiteSurface()} else {SilkBlackSurface()}
                HStack(alignment:.bottom,spacing:8) {
                    ForEach(Array(["rich4","fjtx4","san11pk"].enumerated()),id:\.offset) {index,id in
                        if let image=PosterArtwork.image(id) {
                            Image(uiImage:image).resizable().scaledToFill().frame(width:geo.size.width*0.19,height:geo.size.height*(index==1 ? 0.70 : 0.61)).clipped()
                                .clipShape(RoundedRectangle(cornerRadius:3)).overlay(RoundedRectangle(cornerRadius:3).strokeBorder(.white.opacity(0.35),lineWidth:0.7)).shadow(color:.black.opacity(0.25),radius:3,y:3)
                        }
                    }
                }.padding(.bottom,7)
            }
        }.allowsHitTesting(false)
    }
}

private struct SilkBlackSurface:View {
    var body:some View {
        GeometryReader { geo in
            let w=geo.size.width,h=geo.size.height
            ZStack {
                LinearGradient(colors:[Color(white:0.055),Color(white:0.10),Color(white:0.045)],startPoint:.topLeading,endPoint:.bottomTrailing)
                Ellipse().fill(Color(white:0.42).opacity(0.24)).frame(width:w*1.32,height:h*0.30).rotationEffect(.degrees(-18)).blur(radius:38).position(x:w*0.39,y:h*0.26)
                Ellipse().fill(Color.black.opacity(0.42)).frame(width:w*1.3,height:h*0.17).rotationEffect(.degrees(-18)).blur(radius:23).position(x:w*0.51,y:h*0.52)
                Ellipse().fill(Color(white:0.48).opacity(0.12)).frame(width:w*1.4,height:h*0.20).rotationEffect(.degrees(-18)).blur(radius:28).position(x:w*0.60,y:h*0.72)
                LinearGradient(colors:[Color.white.opacity(0.035),.clear,Color.black.opacity(0.09)],startPoint:.topLeading,endPoint:.bottomTrailing)
            }.frame(width:w,height:h).clipped()
        }.drawingGroup(opaque:true).ignoresSafeArea().allowsHitTesting(false)
    }
}

private struct NukeLegalView:View {
    @Environment(\.dismiss) private var dismiss
    private let files=["Privacy-Policy.txt","Usage-and-Rights.txt","Third-Party-Notices.txt","Runtime-Licenses.txt","Launcher-GPL-2.0.txt","FBNeo-Linking-Exception.txt","Arcade-Dependencies.txt","Fonts.txt","Emscripten-LICENSE.txt","MoltenVK-Apache-2.0.txt","JSNES-Apache-2.0.txt","Chips.txt","FBNeo.txt","Godot-LICENSE.txt","Godot-COPYRIGHT.txt","GStreamer-LGPL-2.1.txt","libmpeg2-GPL-2.0.txt","Boxedwine-GPL-2.0.txt","Wine-LGPL-2.1.txt","FFmpeg-LGPL-2.1.txt","BrowserFS-LICENSE.txt","JSZip-LICENSE.txt","Noto-OFL.txt","GeneralUser-GS-LICENSE.txt","glibc-copyright.txt"]
    var body:some View {
        NavigationStack {
            List {
                if let source=Bundle.main.url(forResource:"FBNeo-source",withExtension:"zip",subdirectory:"Web/legal") {
                    ShareLink(item:source) {Label("导出 FBNeo 街机核心源码",systemImage:"square.and.arrow.up")}
                }
                ForEach(files,id:\.self) {file in
                    NavigationLink(file.replacingOccurrences(of:".txt",with:"")) {
                        ScrollView {
                            Text(contents(file)).font(.system(size:12,design:.monospaced)).textSelection(.enabled).frame(maxWidth:.infinity,alignment:.leading).padding(20)
                        }.navigationTitle(file)
                    }
                }
            }.navigationTitle("隐私与开源声明").toolbar {ToolbarItem(placement:.topBarTrailing) {Button("完成") {dismiss()}}}
        }
    }
    private func contents(_ file:String)->String {
        guard let url=Bundle.main.url(forResource:file,withExtension:nil,subdirectory:"Web/legal"),let data=try? Data(contentsOf:url) else {return "许可文本不可用"}
        if let text=String(data:data,encoding:.utf8) {return text}
        if file=="FBNeo.txt",let text=String(data:data,encoding:.isoLatin1) {return text}
        return "许可文本不可用"
    }
}

private struct NukeHourTransition:View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body:some View {
        TimelineView(.animation(minimumInterval:1.0/30,paused:reduceMotion)) {context in
            let phase=context.date.timeIntervalSinceReferenceDate
            GeometryReader {g in
                ZStack {
                    Color(red:0.025,green:0.028,blue:0.035)
                    Ellipse().fill(Color.white.opacity(0.055)).frame(width:g.size.width*0.8,height:g.size.height*0.65).blur(radius:50)
                        .offset(x:sin(phase*0.45)*g.size.width*0.25,y:cos(phase*0.35)*g.size.height*0.2)
                    Text("NUKE HOUR").font(.system(size:32,weight:.medium,design:.rounded)).tracking(9)
                        .foregroundStyle(LinearGradient(colors:[Color(white:0.45),.white,Color(white:0.55)],startPoint:.topLeading,endPoint:.bottomTrailing))
                        .opacity(reduceMotion ? 1 : 0.8+0.2*sin(phase*1.7))
                }.frame(width:g.size.width,height:g.size.height)
            }
        }.allowsHitTesting(true).accessibilityLabel("正在返回首页")
    }
}

private struct RetroControllerDeck:View {
    private static let artwork:UIImage?=Bundle.main.url(forResource:"retro-deck-v1",withExtension:"png",subdirectory:"Web/art").flatMap {UIImage(contentsOfFile:$0.path)}
    var body:some View {
        ZStack {
            Color(red:0.88,green:0.86,blue:0.82)
            if let image=Self.artwork {Image(uiImage:image).resizable()}
        }.clipped().allowsHitTesting(false)
    }
}


private struct KeyboardAmbientGlow:View {
    let color:Color
    let enabled:Bool
    let reduceMotion:Bool
    var body:some View {
        TimelineView(.animation(minimumInterval:0.1,paused:!enabled || reduceMotion)) {context in
            let phase=context.date.timeIntervalSinceReferenceDate*2*Double.pi/5
            let strength=enabled ? (reduceMotion ? 0.055 : 0.035+0.04*(0.5+0.5*sin(phase))) : 0
            RoundedRectangle(cornerRadius:9)
                .fill(color.opacity(strength))
                .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(color.opacity(strength*2),lineWidth:1))
                .shadow(color:color.opacity(strength*1.5),radius:8)
                .padding(-4)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

// Game keyboards use the same key codes as the desktop deck.
private struct ConsoleKey:Identifiable {
    let id:String
    let name:String
    let code:Int
    init(_ id:String,_ name:String,_ code:Int){self.id=id;self.name=name;self.code=code}
    static func actions(_ profile:String)->[ConsoleKey] {
        switch profile {
        case "pacman": return []
        case "mslug","dynwar":return [ConsoleKey("A","z",90),ConsoleKey("B","x",88),ConsoleKey("C","c",67)]
        default:return [ConsoleKey("B","x",88),ConsoleKey("A","z",90)]
        }
    }
    static func system(_ profile:String)->[ConsoleKey] {
        if profile=="gba" || profile=="fc" {return [ConsoleKey("Select","Shift",16),ConsoleKey("Start","Enter",13)]}
        return [ConsoleKey("投币","5",53),ConsoleKey("开始","1",49)]
    }
    static let shoulders=[ConsoleKey("L","a",65),ConsoleKey("R","s",83)]
    static let arrows=[ConsoleKey("←","ArrowLeft",37),ConsoleKey("↑","ArrowUp",38),ConsoleKey("↓","ArrowDown",40),ConsoleKey("→","ArrowRight",39)]
}
private struct ConsoleKeyboard:View {
    let profile:String
    let key:(String,Int,Bool)->Void
    @Environment(\.scenePhase) private var phase
    @AppStorage("controlLighting") private var lighting=true
    @State private var held=Set<Int>()
    private var actions:[ConsoleKey] {ConsoleKey.actions(profile)}
    private var system:[ConsoleKey] {ConsoleKey.system(profile)}
    let skin:FCSkin
    private var accent:Color {skin == .polar || skin == .split ? Color.white:skin.accent}
    private func send(_ item:ConsoleKey,_ down:Bool) {
        guard held.contains(item.code) != down else {return}
        if down {held.insert(item.code);KeyFeedback.tap()} else {held.remove(item.code)}
        key(item.name,item.code,down)
    }
    private func release() {
        for item in ConsoleKey.arrows+ConsoleKey.shoulders+actions+system {send(item,false)}
    }
    private func cap(_ item:ConsoleKey,_ w:CGFloat,_ h:CGFloat,small:Bool=false)->some View {
        let pressed=held.contains(item.code)
        return DeckCap(skin:skin,label:item.id,w:w,h:h,pressed:pressed,lighting:lighting)
            .background(Color.clear).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance:0).onChanged {_ in send(item,true)}.onEnded {_ in send(item,false)})
            .accessibilityLabel(item.id).accessibilityIdentifier("virtualKey_"+item.id)
    }
    var body:some View {
        GeometryReader {g in
            let w=g.size.width,h=g.size.height
            let rowLimit=(h*0.363-max(37,min(52,h*0.125))/2-10)/1.61
            let side=max(18,min(86,w*0.139,h*0.174,rowLimit))
            let spacing=side+max(5,side*0.105)
            let center=actions.isEmpty ? w*0.5:w*0.25
            let y=h*(profile=="gba" ? 0.478:0.44)
            let aux=max(37,min(52,h*0.125))
            ZStack {
                FCShell(skin:skin)
                if !actions.isEmpty {
                    let plate=side*3.21
                    Circle().fill(.black.opacity(0.12))
                        .overlay(Circle().strokeBorder(.white.opacity(0.16)))
                        .frame(width:plate,height:plate).position(x:center,y:y)
                    if skin == .classic && actions.count==2 {
                        Capsule().fill(skin.accent).frame(width:spacing+side*1.36,height:side*1.28)
                            .rotationEffect(.radians(-atan2(side*0.5,spacing))).position(x:w*0.75,y:y)
                    }
                }
                Text("Nuke Boy")
                    .font(.system(size:min(16,w*0.034),weight:.bold,design:.rounded)).tracking(1.2)
                    .foregroundStyle(accent)
                    .padding(.horizontal,9).padding(.vertical,3)
                    .shadow(color:skin == .split ? .black.opacity(0.35):.clear,radius:1,y:1)
                    .position(x:w/2,y:h*0.1)
                ForEach(ConsoleKey.arrows) {a in
                    cap(a,side,side).position(x:center+(a.code==37 ? -spacing:a.code==39 ? spacing:0),
                                             y:y+(a.code==38 ? -spacing:a.code==40 ? spacing:0))
                }
                if profile=="gba" {
                    cap(ConsoleKey.shoulders[0],side*1.65,aux).position(x:w*0.2,y:h*0.115)
                    cap(ConsoleKey.shoulders[1],side*1.65,aux).position(x:w*0.8,y:h*0.115)
                }
                ForEach(actions.indices,id:\.self) {i in
                    let three=actions.count==3
                    let x=w*0.75 + (CGFloat(i)-(three ? 1:0.5))*spacing
                    let offset:CGFloat=three ? (i==1 ? -0.26:0.15):(i==0 ? 0.25:-0.25)
                    cap(actions[i],side,side).position(x:x,y:y+offset*side)
                }
                ForEach(0..<2,id:\.self) {i in
                    cap(system[i],min(130,w*0.24),aux,small:true)
                        .position(x:w*(i==0 ? 0.34:0.66),y:h*0.846)
                }
            }
        }.onDisappear(perform:release).onChange(of:phase){_,v in if v != .active {release()}}
    }
}

private struct LaptopKeyboardDeck:View {
    @AppStorage("showTrackpadButtons",store:.standard) private var showTrackpadButtons=false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("controlLighting") private var controlLighting=true
    private var keyGlow:Color {ivory ? Color(red:0.68,green:0.86,blue:1) : Color(red:0.42,green:0.70,blue:1)}
    let ivory:Bool
    let key:(String,Int,Bool)->Void
    let move:(CGSize)->Void
    let click:(Bool)->Void
    let wheel:(Int)->Void
    var page:((Int)->Void)? = nil
    @State private var pressed:Set<String>=[]
    @State private var modifiers:Set<String>=[]
    private let rows:[[String]]=[
        ["Esc","F1","F2","F3","F4","F5","F6","F7","F8","F9","F10","F11","F12"],
        ["`","1","2","3","4","5","6","7","8","9","0","-","=","⌫"],
        ["Tab","Q","W","E","R","T","Y","U","I","O","P","[","]","\\"],
        ["Caps","A","S","D","F","G","H","J","K","L",";","'","Enter"],
        ["Shift","Z","X","C","V","B","N","M",",",".","/","↑"],
        ["Ctrl","Alt","Space","←","↓","→","Del"]
    ]
    private func mapping(_ label:String)->(String,Int) {
        let special:[String:(String,Int)]=["Esc":("Escape",27),"⌫":("Backspace",8),"Tab":("Tab",9),"Caps":("CapsLock",20),"Enter":("Enter",13),"Shift":("Shift",16),"Ctrl":("Control",17),"Alt":("Alt",18),"Space":(" ",32),"←":("ArrowLeft",37),"↑":("ArrowUp",38),"→":("ArrowRight",39),"↓":("ArrowDown",40),"Del":("Delete",46)]
        if let value=special[label] {return value}
        if label.hasPrefix("F"),let n=Int(label.dropFirst()) {return(label,111+n)}
        let punctuation:[String:Int]=[";":186,"=":187,",":188,"-":189,".":190,"/":191,"`":192,"[":219,"\\":220,"]":221,"'":222]
        return(label.lowercased(),punctuation[label] ?? Int(label.utf8.first ?? 0))
    }
    private func releaseKeys() {
        for label in pressed.union(modifiers) {let k=mapping(label);key(k.0,k.1,false)}
        pressed=[];modifiers=[]
    }
    var body:some View {
        GeometryReader {g in
            let keyHeight=max(g.size.height<240 ? 14 : 18,min(31,(g.size.height-145)/6))
            VStack(spacing:6) {
                Text("NUKE DESK").font(.system(size:10,weight:.semibold)).tracking(3)
                    .foregroundStyle(Color(white:ivory ? 0.3 : 0.7)).frame(height:g.size.height<240 ? 16 : 34)
                VStack(spacing:4) {
                    ForEach(rows.indices,id:\.self) {r in
                        HStack(spacing:3) {
                            ForEach(rows[r],id:\.self) {label in
                                let active=pressed.contains(label)||modifiers.contains(label)
                                Text(label).font(.system(size:g.size.width<500 ? 9 : 11,weight:.medium))
                                    .foregroundStyle(Color.white.opacity(0.9))
                                    .frame(maxWidth:.infinity).frame(height:keyHeight)
                                    .frame(minWidth:label == "Space" ? g.size.width*0.30 : 0)
                                    .background(LinearGradient(colors:active ? [Color(white:0.38),Color(white:0.25)] : [Color(white:0.16),Color(white:0.075)],startPoint:.top,endPoint:.bottom),in:RoundedRectangle(cornerRadius:4))
                                    .overlay(RoundedRectangle(cornerRadius:4).strokeBorder(.white.opacity(active ? 0.45 : 0.13),lineWidth:0.6))
                                    .shadow(color:.black.opacity(0.25),radius:1,y:1)
                                    .overlay {
                                        RoundedRectangle(cornerRadius:4)
                                            .fill(LinearGradient(colors:[keyGlow.opacity(0.23),keyGlow.opacity(0.04)],startPoint:.top,endPoint:.bottom))
                                            .overlay(RoundedRectangle(cornerRadius:4).strokeBorder(keyGlow.opacity(0.90),lineWidth:0.9))
                                            .opacity(active && controlLighting ? 1 : 0)
                                            .allowsHitTesting(false)
                                    }
                                    .shadow(color:keyGlow.opacity(active && controlLighting ? 0.55 : 0),radius:5)
                                    .animation(reduceMotion ? nil : .easeOut(duration:active ? 0.04 : 0.24),value:active)
                                    .contentShape(Rectangle())
                                    .gesture(DragGesture(minimumDistance:0).onChanged {_ in
                                        guard !pressed.contains(label) else {return}
                                        pressed.insert(label)
                                        KeyFeedback.tap()
                                        let k=mapping(label)
                                        if ["Shift","Ctrl","Alt"].contains(label) {
                                            if modifiers.contains(label) {modifiers.remove(label);key(k.0,k.1,false)}
                                            else {modifiers.insert(label);key(k.0,k.1,true)}
                                        } else {key(k.0,k.1,true)}
                                    }.onEnded {_ in
                                        pressed.remove(label)
                                        if !["Shift","Ctrl","Alt"].contains(label) {let k=mapping(label);key(k.0,k.1,false)}
                                    })
                                    .accessibilityLabel(label).accessibilityIdentifier("virtualKey_"+label)
                            }
                        }
                    }
                }.background {
                    KeyboardAmbientGlow(color:keyGlow,enabled:controlLighting && scenePhase == .active,reduceMotion:reduceMotion)
                }
                VStack(spacing:2) {
                    LaptopTrackpad(move:move,click:click,wheel:wheel,page:page)
                        .frame(maxWidth:.infinity,maxHeight:.infinity).frame(minHeight:24)
                        .background(LinearGradient(colors:ivory ? [Color(white:0.77),Color(white:0.83)] : [Color(white:0.19),Color(white:0.24)],startPoint:.top,endPoint:.bottom))
                        .overlay(alignment:.trailing) {
                            VStack(spacing:3) {
                                ForEach(0..<5) {_ in Capsule().fill(Color(white:ivory ? 0.58 : 0.33)).frame(width:7,height:1)}
                            }.frame(width:26).frame(maxHeight:.infinity)
                                .background(Color.black.opacity(0.035))
                                .overlay(alignment:.leading) {Rectangle().fill(.black.opacity(0.10)).frame(width:0.5)}
                                .allowsHitTesting(false)
                        }
                    if showTrackpadButtons {
                    HStack(spacing:2) {
                        Button {click(false)} label: {Text("左键").frame(maxWidth:.infinity).frame(height:26)}
                            .accessibilityLabel("鼠标左键")
                        Button {click(true)} label: {Text("右键").frame(maxWidth:.infinity).frame(height:26)}
                            .accessibilityLabel("鼠标右键")
                    }.font(.system(size:9,weight:.medium)).buttonStyle(LaptopMouseButtonStyle(ivory:ivory))
                    }
                }.padding(3).frame(maxWidth:360,maxHeight:.infinity)
                    .background(ivory ? Color(white:0.63) : Color(white:0.08),in:RoundedRectangle(cornerRadius:9))
                    .clipShape(RoundedRectangle(cornerRadius:9))
                    .overlay(RoundedRectangle(cornerRadius:9).strokeBorder(LinearGradient(colors:[.black.opacity(0.35),.white.opacity(0.3)],startPoint:.top,endPoint:.bottom),lineWidth:0.8))
                    .padding(.top,max(0,keyHeight*0.5-6))

            }.padding(.horizontal,12).padding(.top,2).padding(.bottom,34)
                .frame(width:g.size.width,height:g.size.height)
                .background(LinearGradient(colors:ivory ? [Color(white:0.87),Color(white:0.75)] : [Color(white:0.22),Color(white:0.13)],startPoint:.topLeading,endPoint:.bottomTrailing))
        }.onDisappear(perform:releaseKeys).onChange(of:scenePhase) {_,phase in if phase != .active {releaseKeys()}}
    }
}
// Track fine single-finger motion without the system pan recognizer's large
// activation threshold, which becomes a visible jump at higher cursor speeds.
private final class TouchpadPointerGesture:UIGestureRecognizer {
    private var origin=CGPoint.zero
    private var current=CGPoint.zero
    var touchLocation:CGPoint {current}
    func translation(in view:UIView?)->CGPoint {CGPoint(x:current.x-origin.x,y:current.y-origin.y)}
    func setTranslation(_ value:CGPoint,in view:UIView?) {origin=CGPoint(x:current.x-value.x,y:current.y-value.y)}
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent) {
        guard event.allTouches?.count==1,let touch=touches.first else {state = .failed;return}
        current=touch.location(in:view);origin=current
    }
    override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent) {
        guard event.allTouches?.count==1,let touch=touches.first else {state = state == .possible ? .failed : .cancelled;return}
        current=touch.location(in:view)
        if state == .possible {
            if hypot(current.x-origin.x,current.y-origin.y)>=1 {state = .began}
        } else {state = .changed}
    }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent) {
        if let touch=touches.first {current=touch.location(in:view)}
        state = state == .possible ? .failed : .ended
    }
    override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent) {state = .cancelled}
    override func reset() {super.reset();origin = .zero;current = .zero}
}
private struct LaptopTrackpad:UIViewRepresentable {
    let move:(CGSize)->Void
    let click:(Bool)->Void
    let wheel:(Int)->Void
    var page:((Int)->Void)? = nil
    func makeCoordinator()->Coordinator {Coordinator(self)}
    func makeUIView(context:Context)->UIView {
        let view=UIView();view.isMultipleTouchEnabled=true;view.accessibilityIdentifier="laptopTrackpad";view.accessibilityLabel="触摸板：单指移动，单击左键，双击右键，双指滚动"
        let pan=TouchpadPointerGesture(target:context.coordinator,action:#selector(Coordinator.pan(_:)));view.addGestureRecognizer(pan)
        let scroll=UIPanGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.scroll(_:)));scroll.delegate=context.coordinator;scroll.minimumNumberOfTouches=2;scroll.maximumNumberOfTouches=2;view.addGestureRecognizer(scroll)
        let tap=UITapGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.tap(_:)));view.addGestureRecognizer(tap);tap.require(toFail:pan)
        let right=UITapGestureRecognizer(target:context.coordinator,action:#selector(Coordinator.right(_:)));right.numberOfTapsRequired=2;view.addGestureRecognizer(right);right.require(toFail:scroll);tap.require(toFail:right)
        return view
    }
    func updateUIView(_ view:UIView,context:Context) {context.coordinator.owner=self}
    final class Coordinator:NSObject,UIGestureRecognizerDelegate {
        var owner:LaptopTrackpad
        var remainder:CGFloat=0
        var edgeScroll=false
        var horizontal=false
        init(_ owner:LaptopTrackpad) {self.owner=owner}
        func gestureRecognizerShouldBegin(_ gestureRecognizer:UIGestureRecognizer)->Bool {
            guard let pan=gestureRecognizer as? UIPanGestureRecognizer else {return true}
            let v=pan.velocity(in:pan.view);return owner.page != nil || abs(v.y)>abs(v.x)
        }
        @objc func pan(_ sender:TouchpadPointerGesture) {
            if sender.state == .began {
                edgeScroll=sender.touchLocation.x >= (sender.view?.bounds.width ?? 0)-26;remainder=0
            }
            // Consume the initial and final deltas too, so short motions do not
            // lose distance at recognition or finger lift.
            if sender.state == .began || sender.state == .changed || sender.state == .ended {
                let p=sender.translation(in:sender.view);sender.setTranslation(.zero,in:sender.view)
                if edgeScroll {
                    remainder += p.y
                    let steps=Int(remainder/12)
                    if steps != 0 {remainder -= CGFloat(steps)*12;owner.wheel(steps)}
                } else {owner.move(CGSize(width:p.x*1.7,height:p.y*1.7))}
            }
            if sender.state == .ended || sender.state == .cancelled {edgeScroll=false;remainder=0}
        }
        @objc func scroll(_ sender:UIPanGestureRecognizer) {
            if sender.state == .began {remainder=0;let v=sender.velocity(in:sender.view);horizontal=owner.page != nil && abs(v.x)>abs(v.y)}
            if horizontal {
                if sender.state == .ended {let x=sender.translation(in:sender.view).x;if abs(x)>35 {owner.page?(x<0 ? 1 : -1)}}
                return
            }
            if sender.state == .changed {
                let p=sender.translation(in:sender.view);sender.setTranslation(.zero,in:sender.view);remainder += p.y
                let steps=Int(remainder/12);if steps != 0 {remainder -= CGFloat(steps)*12;owner.wheel(steps)}
            }
        }
        @objc func tap(_ sender:UITapGestureRecognizer) {if sender.state == .ended {owner.click(false)}}
        @objc func right(_ sender:UITapGestureRecognizer) {if sender.state == .ended {owner.click(true)}}
    }
}

private struct LaptopMouseButtonStyle:ButtonStyle {
    let ivory:Bool
    func makeBody(configuration:Configuration)->some View {
        configuration.label.foregroundStyle(Color(white:ivory ? 0.27 : 0.8))
            .background(LinearGradient(colors:ivory ? [Color(white:configuration.isPressed ? 0.64 : 0.90),Color(white:0.75)] : [Color(white:configuration.isPressed ? 0.12 : 0.30),Color(white:0.18)],startPoint:.top,endPoint:.bottom),in:RoundedRectangle(cornerRadius:4))
            .overlay(RoundedRectangle(cornerRadius:4).strokeBorder(.white.opacity(configuration.isPressed ? 0.05 : 0.20),lineWidth:0.6))
            .offset(y:configuration.isPressed ? 0.7 : 0)
    }
}

private struct DeckModeSwipe:UIViewRepresentable {
    let regions:[CGRect]
    let enabled:Bool
    let switchMode:(Bool)->Void
    func makeUIView(context:Context)->SwipeAnchor {let v=SwipeAnchor();v.isUserInteractionEnabled=false;v.regions=regions;v.enabled=enabled;v.switchMode=switchMode;return v}
    func updateUIView(_ v:SwipeAnchor,context:Context) {v.regions=regions;v.enabled=enabled;v.switchMode=switchMode}
    static func dismantleUIView(_ v:SwipeAnchor,coordinator:()) {v.detach()}
    final class SwipeAnchor:UIView,UIGestureRecognizerDelegate {
        var regions:[CGRect]=[]
        var enabled=false
        var switchMode:((Bool)->Void)?
        weak var attachedWindow:UIWindow?
        lazy var pan:DeckTwoFingerGesture={
            let p=DeckTwoFingerGesture(target:self,action:#selector(swiped(_:)))
            p.cancelsTouchesInView=false;p.delegate=self
            p.accepts={ [weak self] points in
                guard let self,self.enabled,let window=self.attachedWindow else {return false}
                return points.allSatisfy {point in let local=self.convert(point,from:window);return self.regions.contains {$0.contains(local)}}
            }
            return p
        }()
        override func didMoveToWindow() {
            super.didMoveToWindow();detach()
            if let window {window.addGestureRecognizer(pan);attachedWindow=window}
        }
        func detach() {attachedWindow?.removeGestureRecognizer(pan);attachedWindow=nil}
        func gestureRecognizer(_ gestureRecognizer:UIGestureRecognizer,shouldRecognizeSimultaneouslyWith other:UIGestureRecognizer)->Bool {true}
        @objc func swiped(_ p:DeckTwoFingerGesture) {
            guard p.state == .ended,enabled else {return}
            switchMode?(p.displacement.x>0)
        }
    }
}

/// Observe two fingers independently of the zero-distance drags used by keyboard keys.
/// Those drags must not force the mode-switch recognizer to fail before finger two arrives.
private final class DeckTwoFingerGesture:UIGestureRecognizer {
    var accepts:(([CGPoint])->Bool)?
    private var tracked:[UITouch]=[]
    private var origin:CGPoint?
    private(set) var displacement:CGPoint = .zero
    override func canBePrevented(by preventingGestureRecognizer:UIGestureRecognizer)->Bool {false}
    override func canPrevent(_ preventedGestureRecognizer:UIGestureRecognizer)->Bool {false}
    override func touchesBegan(_ touches:Set<UITouch>,with event:UIEvent) {
        tracked.append(contentsOf:touches)
        guard tracked.count<=2 else {state = .failed;return}
        if tracked.count==2 {
            let points=tracked.map {$0.location(in:view)}
            guard accepts?(points)==true else {state = .failed;return}
            origin=CGPoint(x:(points[0].x+points[1].x)/2,y:(points[0].y+points[1].y)/2)
        }
    }
    override func touchesMoved(_ touches:Set<UITouch>,with event:UIEvent) {
        guard tracked.count==2,let origin else {return}
        let points=tracked.map {$0.location(in:view)}
        displacement=CGPoint(x:(points[0].x+points[1].x)/2-origin.x,y:(points[0].y+points[1].y)/2-origin.y)
        if state == .possible {
            if abs(displacement.y)>28 && abs(displacement.y)>abs(displacement.x) {state = .failed}
            else if abs(displacement.x)>=40 && abs(displacement.x)>abs(displacement.y)*1.5 {state = .began}
        } else if state == .began || state == .changed {state = .changed}
    }
    override func touchesEnded(_ touches:Set<UITouch>,with event:UIEvent) {
        state = state == .began || state == .changed ? .ended : .failed
    }
    override func touchesCancelled(_ touches:Set<UITouch>,with event:UIEvent) {state = .cancelled}
    override func reset() {super.reset();tracked=[];origin=nil;displacement = .zero}
}

private struct MechanicalHinge:View {
    let ivory:Bool
    var body:some View {
        GeometryReader {g in
            ZStack {
                LinearGradient(colors:ivory ? [Color(white:0.57),Color(white:0.78),Color(white:0.59)] : [Color(white:0.07),Color(white:0.19),Color(white:0.06)],startPoint:.top,endPoint:.bottom)
                HStack(spacing:3) {
                    ForEach(0..<3) {i in
                        RoundedRectangle(cornerRadius:4)
                            .fill(LinearGradient(stops:[.init(color:Color(white:ivory ? 0.48 : 0.11),location:0),.init(color:Color(white:ivory ? 0.94 : 0.41),location:0.32),.init(color:Color(white:ivory ? 0.73 : 0.20),location:0.55),.init(color:Color(white:ivory ? 0.42 : 0.06),location:1)],startPoint:.top,endPoint:.bottom))
                            .frame(width:g.size.width*(i==1 ? 0.60 : 0.14),height:max(8,g.size.height-12))
                            .overlay(RoundedRectangle(cornerRadius:4).strokeBorder(.black.opacity(0.32),lineWidth:0.6))
                            .shadow(color:.black.opacity(0.3),radius:2,y:2)
                    }
                }
                VStack {Rectangle().fill(.black.opacity(0.25)).frame(height:1);Spacer();Rectangle().fill(.white.opacity(0.15)).frame(height:1)}
            }.frame(width:g.size.width,height:g.size.height)
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct DesktopSplitHandle:View {
    @Binding var fraction:Double
    let totalHeight:CGFloat
    @State private var start:Double?
    var body:some View {
        Capsule().fill(LinearGradient(colors:[Color(white:0.78),Color(white:0.32)],startPoint:.top,endPoint:.bottom))
            .frame(width:68,height:7).shadow(color:.black.opacity(0.3),radius:2,y:1)
            .frame(maxWidth:.infinity).frame(height:36).contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance:3,coordinateSpace:.global).onChanged {value in
                if start == nil {start=fraction}
                fraction=min(0.60,max(0.25,(start ?? 0.5)+value.translation.height/max(1,totalHeight)))
            }.onEnded {_ in start=nil})
            .accessibilityElement(children:.ignore).accessibilityLabel("调整屏幕与键盘分界线")
            .accessibilityIdentifier("portraitDivider")
            .accessibilityAdjustableAction {direction in fraction=min(0.60,max(0.25,fraction+(direction == .increment ? 0.01 : -0.01)))}
    }
}

private struct NukeBookDesktopHome:View {
    private static let desktopWallpaper=Bundle.main.url(forResource:"nuke-book-wallpaper-purple-light-v1",withExtension:"png",subdirectory:"Web/art").flatMap {UIImage(contentsOfFile:$0.path)}
    let games:[GameArchive]
    let light:Bool
    @Binding var split:Double
    @AppStorage("dividerAdjustmentEnabled",store:.standard) private var dividerAdjustmentEnabled=false
    let showHandheld:()->Void
    let settings:()->Void
    let launch:(GameArchive)->Void
    @State private var cursor=CGPoint(x:150,y:100)
    @State private var selected=0
    @State private var activeUtility:BookUtility?
    @StateObject private var pointer=BookPointerRegistry()
    @StateObject private var calculator=BookCalculatorModel()
    @AppStorage("bookDockOrder",store:.standard) private var dockOrderJSON="[]"
    private var dockItems:[String] {
        let available=games.map {"game:"+$0.id}+BookUtility.allCases.map {"utility:"+$0.id}
        let saved=(try? JSONDecoder().decode([String].self,from:Data(dockOrderJSON.utf8))) ?? []
        var result:[String]=[]
        for id in saved+available where available.contains(id) && !result.contains(id) {result.append(id)}
        return result
    }
    private var dockCount:Int {dockItems.count}
    private func openDockItem(_ index:Int) {
        guard dockItems.indices.contains(index) else {return}
        let id=dockItems[index]
        if let game=games.first(where:{"game:"+$0.id == id}) {launch(game)}
        else if let app=BookUtility.allCases.first(where:{"utility:"+$0.id == id}) {if app == .settings {settings()} else {activeUtility=app}}
    }
    private func reorderDock(_ source:String,before target:String) -> Bool {
        var order=dockItems
        guard source != target,let from=order.firstIndex(of:source),let to=order.firstIndex(of:target) else {return false}
        order.remove(at:from)
        order.insert(source,at:min(to,order.count))
        if let data=try? JSONEncoder().encode(order),let json=String(data:data,encoding:.utf8) {dockOrderJSON=json}
        return true
    }
    private func dockSize(_ size:CGSize)->CGFloat {min(52,max(18,(size.width-24)/CGFloat(max(1,dockCount))-12))}
    private func dockRect(_ index:Int,_ size:CGSize)->CGRect {
        let d=dockSize(size),total=CGFloat(dockCount)*(d+12)-12
        return CGRect(x:(size.width-total)/2+CGFloat(index)*(d+12),y:size.height-d-16,width:d,height:d)
    }
    private func move(_ delta:CGSize,_ size:CGSize) {
        cursor=CGPoint(x:min(max(4,size.width-22),max(4,cursor.x+delta.width*2)),y:min(max(4,size.height-28),max(4,cursor.y+delta.height*2)))
        if let index=(0..<dockCount).first(where:{dockRect($0,size).insetBy(dx:-6,dy:-12).contains(cursor)}) {selected=index}
    }
    private func pointerClick(_ right:Bool,_ size:CGSize) {
        guard !right else {return}
        if pointer.activate(cursor) {return}
        if let index=(0..<dockCount).first(where:{dockRect($0,size).insetBy(dx:-6,dy:-12).contains(cursor)}) {selected=index;openDockItem(index)}
    }
    private func keyboard(_ name:String,_ code:Int,_ down:Bool) {
        guard down else {return}
        if name == "Escape" {activeUtility=nil;return}
        if activeUtility == .calculator {calculator.keyboard(name);return}
        if activeUtility == .notes || activeUtility == .calendar {pointer.textInput?(name);return}
        if activeUtility != nil {if name == "Escape" {activeUtility=nil};return}
        if name == "ArrowLeft" || name == "ArrowUp" {selected=(selected+dockCount-1)%dockCount}
        if name == "ArrowRight" || name == "ArrowDown" {selected=(selected+1)%dockCount}
        if name == "Enter" {openDockItem(min(selected,dockCount-1))}
    }
    var body:some View {
        GeometryReader {g in
            let portrait=g.size.width<g.size.height
            let boundary=min(g.size.height-200,max(120,g.size.height*(portrait ? min(0.6,max(0.25,split)) : 0.50)))
            let hinge:CGFloat=portrait ? 44 : 20
            let displaySize=CGSize(width:g.size.width,height:boundary-hinge/2)
            VStack(spacing:0) {
                desktop(displaySize).frame(width:displaySize.width,height:displaySize.height)
                MechanicalHinge(ivory:light).frame(height:hinge)
                LaptopKeyboardDeck(ivory:light,key:keyboard,move:{move($0,displaySize)},click:{pointerClick($0,displaySize)},wheel:{steps in
                    if let scroll=pointer.scroll {scroll(steps)} else {selected=(selected+(steps>0 ? 1 : dockCount-1))%dockCount}
                },page:{pointer.page?($0)}).frame(height:g.size.height-boundary-hinge/2)
            }.frame(width:g.size.width,height:g.size.height)
            .overlay(alignment:.top) {
                if portrait && dividerAdjustmentEnabled {
                    DesktopSplitHandle(fraction:$split,totalHeight:g.size.height)
                        .frame(height:36).position(x:g.size.width/2,y:boundary)
                }
            }
            .background {
                DeckModeSwipe(regions:[CGRect(x:0,y:boundary+hinge/2,width:g.size.width,height:g.size.height-boundary-hinge/2)],enabled:true) {_ in showHandheld()}
            }
        }.background(Color(white:light ? 0.8 : 0.15)).ignoresSafeArea(.container).environmentObject(pointer)
    }
    private func desktop(_ size:CGSize)->some View {
        ZStack(alignment:.topLeading) {
            if let image=Self.desktopWallpaper {
                Image(uiImage:image).resizable().scaledToFill().frame(width:size.width,height:size.height).clipped()
            }
            if games.isEmpty {Text("从设置中导入游戏").font(.system(size:14)).foregroundStyle(.white.opacity(0.8)).frame(width:size.width,height:size.height)}
            dock(size)
            if let app=activeUtility {utilityWindow(app,size).id(app).position(x:size.width/2,y:utilityTop(size)+utilitySize(app,size).height/2)}
            Image(systemName:"cursorarrow").font(.system(size:20,weight:.semibold)).foregroundStyle(.black)
                .shadow(color:.white,radius:0,x:0.8,y:0).shadow(color:.white,radius:0,x:-0.8,y:0)
                .shadow(color:.white,radius:0,x:0,y:0.8).shadow(color:.white,radius:0,x:0,y:-0.8)
                .shadow(color:.black.opacity(0.35),radius:1,x:1,y:2).position(x:cursor.x+5,y:cursor.y+8).allowsHitTesting(false)
                .accessibilityLabel("桌面光标").accessibilityValue("\(Int(cursor.x)),\(Int(cursor.y))").accessibilityIdentifier("desktopCursor")
        }.frame(width:size.width,height:size.height).clipped().coordinateSpace(name:"bookDesktop")
            .onContinuousHover {phase in if case let .active(point)=phase {cursor=CGPoint(x:min(max(4,size.width-22),max(4,point.x)),y:min(max(4,size.height-28),max(4,point.y)))}}
            .onChange(of:size) {_,value in cursor=CGPoint(x:min(cursor.x,max(4,value.width-22)),y:min(cursor.y,max(4,value.height-28)))}
    }
    private func dock(_ size:CGSize)->some View {
        let d=dockSize(size)
        return HStack(alignment:.bottom,spacing:12) {
            ForEach(Array(dockItems.enumerated()),id:\.element) {index,id in
                let frame=dockRect(index,size)
                let near=cursor.y>size.height-d-45
                let scale=near ? 1+0.75*pow(max(0,1-abs(cursor.x-frame.midX)/(d*1.8)),1.5) : 1
                let game=games.first(where:{"game:"+$0.id == id})
                let app=BookUtility.allCases.first(where:{"utility:"+$0.id == id})
                let title=game.map {$0.profile.platform.rawValue+" · "+$0.profile.title} ?? app?.title ?? ""
                Button {selected=index;openDockItem(index)} label: {
                    Group {
                        if let game {desktopIcon(game)}
                        else if let app {
                            BookUtilityIcon(app:app)
                        }
                    }.frame(width:d,height:d).clipShape(RoundedRectangle(cornerRadius:d*0.23)).scaleEffect(scale,anchor:.bottom)
                        .overlay(alignment:.top) {if near && abs(cursor.x-frame.midX)<d/2 {Text(title).font(.system(size:9)).foregroundStyle(.white).padding(5).background(.black.opacity(0.65),in:RoundedRectangle(cornerRadius:5)).fixedSize().offset(y:-d*0.4-16)}}
                }.buttonStyle(.plain).frame(width:d,height:d).contentShape(RoundedRectangle(cornerRadius:12))
                    .zIndex(scale)
                    .accessibilityElement(children:.ignore).accessibilityAddTraits(.isButton)
                    .accessibilityAction {selected=index;openDockItem(index)}
                    .accessibilityLabel(title).accessibilityIdentifier(game.map {"dockGame_"+$0.id} ?? "dockUtility_"+(app?.id ?? ""))
                    .onHover {inside in if inside {selected=index;cursor=CGPoint(x:frame.midX,y:frame.midY)}}
                    .draggable(id)
                    .dropDestination(for:String.self) {items,_ in
                        guard let source=items.first else {return false}
                        return withAnimation(.easeInOut(duration:0.22)) {reorderDock(source,before:id)}
                    }
            }
        }.padding(.horizontal,12).padding(.vertical,9)
            .background(Color(white:0.10).opacity(0.92),in:RoundedRectangle(cornerRadius:10))
            .overlay(alignment:.top) {Rectangle().fill(Color(red:0.69,green:0.57,blue:0.83).opacity(0.6)).frame(height:2).padding(.horizontal,14)}
            .shadow(color:.black.opacity(0.25),radius:12,y:5)
            .animation(.easeOut(duration:0.14),value:cursor)
            .position(x:size.width/2,y:size.height-d/2-16)
    }
    private func utilityTop(_ size:CGSize)->CGFloat {
        // The desktop intentionally fills the screen; utility controls must stay below
        // the phone status/sensor area rather than inheriting that zero safe-area inset.
        min(64,max(16,size.height*0.16))
    }
    private func utilitySize(_ app:BookUtility,_ size:CGSize)->CGSize {
        let availableWidth=min(420,size.width-24),availableHeight=max(120,min(360,size.height-dockSize(size)-utilityTop(size)-28))
        let aspect:CGFloat? = app == .camera ? (pointer.mediaAspect ?? 4.0/3.0) : ((app == .photos || app == .trash) ? pointer.mediaAspect : nil)
        if app == .calculator {return CGSize(width:min(280,availableWidth),height:min(300,availableHeight))}
        if let aspect {
            let controls:CGFloat=app == .camera && pointer.mediaAspect == nil ? 86 : 68
            let imageHeight=min(availableHeight-controls,(availableWidth-8)/aspect)
            return CGSize(width:imageHeight*aspect+8,height:imageHeight+controls)
        }
        return CGSize(width:availableWidth,height:availableHeight)
    }
    private func utilityWindow(_ app:BookUtility,_ size:CGSize)->some View {
        VStack(spacing:0) {
            HStack {
                Label(app.title,systemImage:app.icon).font(.system(size:12,weight:.medium));Spacer()
                BookActionButton("close_"+app.id,action:{activeUtility=nil}) {Image(systemName:"xmark").font(.system(size:11,weight:.semibold)).frame(width:32,height:28).background(.white.opacity(0.08),in:RoundedRectangle(cornerRadius:6))}.accessibilityLabel("关闭"+app.title)
            }.padding(.horizontal,10).frame(height:38).fixedSize(horizontal:false,vertical:true).layoutPriority(1).foregroundStyle(.white).background(.white.opacity(0.07))
            Group {
                switch app {
                case .calculator:BookCalculatorWindow(model:calculator)
                case .camera:BookCameraWindow()
                case .photos:BookPhotosWindow()
                case .calendar:BookCalendarWindow()
                case .notes:BookNotesWindow()
                case .trash:BookPhotosWindow(trash:true)
                case .settings:EmptyView()
                }
            }.frame(width:utilitySize(app,size).width,height:max(1,utilitySize(app,size).height-38)).clipped()
        }.frame(width:utilitySize(app,size).width,height:utilitySize(app,size).height)
            .background(Color(white:0.12),in:RoundedRectangle(cornerRadius:12))
            .clipShape(RoundedRectangle(cornerRadius:12))
            .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(.white.opacity(0.22),lineWidth:0.6))
            .shadow(color:.black.opacity(0.4),radius:15,y:6).environment(\.colorScheme,.dark)
    }
    private func desktopIcon(_ game:GameArchive)->some View {
        GeometryReader {g in
            ZStack {
                RoundedRectangle(cornerRadius:12).fill(LinearGradient(colors:[.white.opacity(0.9),Color(white:0.75)],startPoint:.topLeading,endPoint:.bottomTrailing))
                if let art=PosterArtwork.image(game.profileID) {
                    Image(uiImage:art).resizable().scaledToFill()
                        .frame(width:max(1,g.size.width-6),height:max(1,g.size.height-6)).clipped()
                        .clipShape(RoundedRectangle(cornerRadius:9))
                }
            }.frame(width:g.size.width,height:g.size.height)
                .clipShape(RoundedRectangle(cornerRadius:12))
                .overlay(RoundedRectangle(cornerRadius:12).strokeBorder(.white.opacity(0.5),lineWidth:0.7))
                .shadow(color:.black.opacity(0.3),radius:4,y:3)
        }
    }}

private enum BookUtility:String,CaseIterable,Identifiable {
    case camera,calculator,photos,settings,calendar,notes,trash
    var id:String {rawValue}
    var title:String {switch self {case .camera:return "相机";case .calculator:return "计算器";case .photos:return "相册";case .calendar:return "日历";case .notes:return "备忘录";case .trash:return "垃圾桶";case .settings:return "设置"}}
    var icon:String {switch self {case .camera:return "camera.fill";case .calculator:return "plus.forwardslash.minus";case .photos:return "photo.on.rectangle.angled";case .calendar:return "calendar";case .notes:return "note.text";case .trash:return "trash.fill";case .settings:return "gearshape.fill"}}
    var colors:[Color] {switch self {case .camera:return [Color(white:0.87),Color(white:0.50)];case .calculator:return [Color(white:0.28),Color(white:0.08)];case .calendar:return [Color(red:0.96,green:0.36,blue:0.34),Color(red:0.72,green:0.12,blue:0.17)];case .notes:return [Color(red:0.96,green:0.77,blue:0.29),Color(red:0.65,green:0.42,blue:0.09)];case .trash:return [Color(white:0.72),Color(white:0.40)];case .settings:return [Color(white:0.70),Color(white:0.34)];case .photos:return [Color(red:0.98,green:0.56,blue:0.66),Color(red:0.48,green:0.39,blue:0.89)]}}
}
@MainActor private final class BookPointerRegistry:ObservableObject {
    var frames:[String:CGRect]=[:]
    var actions:[String:()->Void]=[:]
    var scroll:((Int)->Void)?
    var textInput:((String)->Void)?
    var page:((Int)->Void)?
    @Published var mediaAspect:CGFloat?
    func activate(_ point:CGPoint)->Bool {
        guard let id=frames.keys.sorted().first(where:{frames[$0]?.contains(point)==true}),let action=actions[id] else {return false}
        action();return true
    }
}
private struct BookActionButton<Label:View>:View {
    @EnvironmentObject private var pointer:BookPointerRegistry
    let id:String
    let action:()->Void
    let label:Label
    init(_ id:String,action:@escaping()->Void,@ViewBuilder label:()->Label) {self.id=id;self.action=action;self.label=label()}
    var body:some View {
        Button(action:action) {label.contentShape(Rectangle())}.buttonStyle(CalculatorKeyStyle(enabled:id.hasPrefix("calculator_"))).accessibilityIdentifier(id)
            .background {GeometryReader {g in
                Color.clear.onAppear {pointer.actions[id]=action;pointer.frames[id]=g.frame(in:.named("bookDesktop"))}
                    .onChange(of:g.frame(in:.named("bookDesktop"))) {_,frame in pointer.frames[id]=frame;pointer.actions[id]=action}
            }}.onDisappear {pointer.frames.removeValue(forKey:id);pointer.actions.removeValue(forKey:id)}
    }
}
private struct BookMediaItem:Identifiable {
    let url:URL
    var id:String {url.lastPathComponent}
    var screenshot:Bool {id.hasPrefix("screenshot_")}
}
@MainActor private final class BookMediaLibrary:ObservableObject {
    static let shared=BookMediaLibrary()
    @Published var items:[BookMediaItem]=[]
    @Published var trashedItems:[BookMediaItem]=[]
    private let thumbnails=NSCache<NSURL,UIImage>()
    private init() {thumbnails.countLimit=40}
    var directory:URL {FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("NukeBookMedia",isDirectory:true)}
    var trashDirectory:URL {directory.appendingPathComponent("Trash",isDirectory:true)}
    func reload() {
        trashedItems=((try? FileManager.default.contentsOfDirectory(at:trashDirectory,includingPropertiesForKeys:nil)) ?? []).filter {$0.pathExtension.lowercased()=="jpg"}.sorted {$0.lastPathComponent>$1.lastPathComponent}.map {BookMediaItem(url:$0)}
        items=((try? FileManager.default.contentsOfDirectory(at:directory,includingPropertiesForKeys:[.creationDateKey])) ?? [])
            .filter { $0.pathExtension.lowercased()=="jpg" }.sorted {($0.lastPathComponent.split(separator:"_").dropFirst().first ?? "")>($1.lastPathComponent.split(separator:"_").dropFirst().first ?? "")}.map {BookMediaItem(url:$0)}
    }
    @discardableResult func save(_ image:UIImage,screenshot:Bool)throws->URL {
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true)
        let stamp=Int(Date().timeIntervalSince1970*1000)
        let url=directory.appendingPathComponent("\(screenshot ? "screenshot" : "camera")_\(stamp)_\(UUID().uuidString).jpg")
        guard let data=image.jpegData(compressionQuality:0.94) else {throw CocoaError(.fileWriteUnknown)}
        try data.write(to:url,options:.atomic);reload();return url
    }
    func thumbnail(_ item:BookMediaItem)->UIImage? {
        if let image=thumbnails.object(forKey:item.url as NSURL) {return image}
        guard let source=CGImageSourceCreateWithURL(item.url as CFURL,nil),let cg=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceThumbnailMaxPixelSize:480,kCGImageSourceCreateThumbnailWithTransform:true] as CFDictionary) else {return nil}
        let image=UIImage(cgImage:cg);thumbnails.setObject(image,forKey:item.url as NSURL);return image
    }
    func delete(_ item:BookMediaItem)throws {
        try FileManager.default.createDirectory(at:trashDirectory,withIntermediateDirectories:true)
        try FileManager.default.moveItem(at:item.url,to:trashDirectory.appendingPathComponent(item.id))
        thumbnails.removeObject(forKey:item.url as NSURL);reload()
    }
    func restore(_ item:BookMediaItem)throws {
        let target=directory.appendingPathComponent(item.id)
        guard !FileManager.default.fileExists(atPath:target.path) else {throw CocoaError(.fileWriteFileExists)}
        try FileManager.default.moveItem(at:item.url,to:target);reload()
    }
    func permanentlyDelete(_ item:BookMediaItem)throws {try FileManager.default.removeItem(at:item.url);thumbnails.removeObject(forKey:item.url as NSURL);reload()}
    func capture(webView:WKWebView?,nativeView:UIView?=nil,nativeImage:UIImage?=nil) async throws {
        let scene=UIApplication.shared.connectedScenes.compactMap {$0 as? UIWindowScene}.first {$0.activationState == .foregroundActive}
        guard let window=scene?.windows.first(where:{$0.isKeyWindow}) else {throw CocoaError(.fileReadUnknown)}
        var webImage:UIImage?
        if let webView {
            webImage=await withCheckedContinuation {continuation in webView.takeSnapshot(with:nil) {image,_ in continuation.resume(returning:image)}}
        }
        let image=UIGraphicsImageRenderer(bounds:window.bounds).image {_ in
            window.drawHierarchy(in:window.bounds,afterScreenUpdates:true)
            if let webView,let webImage {webImage.draw(in:webView.convert(webView.bounds,to:window))}
            if let nativeView,let nativeImage {nativeImage.draw(in:nativeView.convert(nativeView.bounds,to:window))}
        }
        try save(image,screenshot:true)
    }
}
@MainActor private final class BookCalculatorModel:ObservableObject {
    @Published var display="0"
    private var accumulator:Double?
    private var operation:String?
    private var fresh=true
    private var lastOperation:String?
    private var lastOperand:Double?
    func clear() {display="0";accumulator=nil;operation=nil;fresh=true;lastOperation=nil;lastOperand=nil}
    private func show(_ value:Double) {display=value.isFinite ? String(format:"%.11g",value) : "错误"}
    private func evaluate(_ lhs:Double,_ rhs:Double,_ op:String)->Double {
        switch op {case "+":return lhs+rhs;case "−":return lhs-rhs;case "×":return lhs*rhs;default:return rhs == 0 ? .nan : lhs/rhs}
    }
    func input(_ key:String) {
        if key=="AC" {clear();return}
        if key=="⌫" {if !fresh && display.count>1 {display.removeLast()} else {display="0"};return}
        if key=="±" {show(-(Double(display) ?? 0));return}
        if key=="%" {
            let value=Double(display) ?? 0
            show((operation=="+" || operation=="−") ? (accumulator ?? 0)*value/100 : value/100);return
        }
        if ["+","−","×","÷"].contains(key) {
            let value=Double(display) ?? 0
            if let a=accumulator,let op=operation,!fresh {let result=evaluate(a,value,op);show(result);accumulator=result} else {accumulator=value}
            operation=key;fresh=true;return
        }
        if key=="=" {
            let value=Double(display) ?? 0
            if let a=accumulator,let op=operation {show(evaluate(a,value,op));lastOperation=op;lastOperand=value}
            else if let op=lastOperation,let rhs=lastOperand {show(evaluate(value,rhs,op))}
            accumulator=nil;operation=nil;fresh=true;return
        }
        guard key=="." || key.count==1 && key.first?.isNumber==true else {return}
        if fresh || display=="错误" {if operation==nil {lastOperation=nil;lastOperand=nil};display=key=="." ? "0." : key;fresh=false}
        else if key=="." {if !display.contains(".") {display+="."}}
        else if display.count<13 {display=display=="0" ? key : display+key}
    }
    func keyboard(_ key:String) {
        let map=["Enter":"=","Escape":"AC","Backspace":"⌫","*":"×","/":"÷","-":"−"]
        input(map[key] ?? key)
    }
}
private struct CalculatorKeyStyle:ButtonStyle {
    let enabled:Bool
    func makeBody(configuration:Configuration)->some View {
        configuration.label
            .overlay(RoundedRectangle(cornerRadius:7).fill(.white.opacity(enabled && configuration.isPressed ? 0.22 : 0)).allowsHitTesting(false))
    }
}
private struct BookCalculatorWindow:View {
    @ObservedObject var model:BookCalculatorModel
    private let keys=[["AC","±","%","÷"],["7","8","9","×"],["4","5","6","−"],["1","2","3","+"],["0",".","⌫","="]]
    var body:some View {
        GeometryReader {geometry in
        VStack(spacing:5) {
            Text(model.display).font(.system(size:29,weight:.light,design:.rounded)).lineLimit(1).minimumScaleFactor(0.5)
                .frame(maxWidth:.infinity,alignment:.trailing).frame(height:42).accessibilityIdentifier("calculatorDisplay")
            ForEach(keys.indices,id:\.self) {row in HStack(spacing:5) {
                ForEach(keys[row],id:\.self) {key in
                    BookActionButton("calculator_"+key,action:{model.input(key)}) {
                        Text(key).font(.system(size:19,weight:.medium)).frame(maxWidth:.infinity,maxHeight:.infinity)
                            .background(["÷","×","−","+","="].contains(key) ? Color.orange.opacity(0.9) : Color.white.opacity(0.12),in:RoundedRectangle(cornerRadius:7))
                    }.frame(maxWidth:.infinity,maxHeight:.infinity)
                        .accessibilityLabel(key)
                }
            }.frame(maxHeight:.infinity)}
        }.padding(10).frame(width:geometry.size.width,height:geometry.size.height).foregroundStyle(.white).background(Color(white:0.11))
        }
    }
}
private struct BookPhotosWindow:View {
    var trash=false
    var initialURL:URL? = nil
    private var displayed:[BookMediaItem] {trash ? library.trashedItems : library.items}
    @EnvironmentObject private var pointer:BookPointerRegistry
    @ObservedObject private var library=BookMediaLibrary.shared
    @State private var selected:BookMediaItem?
    @State private var pendingDelete:BookMediaItem?
    @State private var scrollIndex=0
    @State private var error:String?
    private func syncAspect() {
        pointer.mediaAspect=selected.flatMap {UIImage(contentsOfFile:$0.url.path)}.map {$0.size.width/$0.size.height}
    }
    private func changePhoto(_ step:Int) {
        guard let selected,let index=displayed.firstIndex(where:{$0.id==selected.id}),!displayed.isEmpty else {return}
        self.selected=displayed[min(displayed.count-1,max(0,index+step))]
    }
    var body:some View {
        VStack(spacing:4) {
            if let selected {
                HStack {
                    BookActionButton("photos_back",action:{self.selected=nil}) {Image(systemName:"chevron.left").padding(8)}.accessibilityLabel("返回相册")
                    Spacer()
                    ShareLink(item:selected.url) {Image(systemName:"square.and.arrow.up").padding(8)}.accessibilityLabel("分享图片")
                    if trash {BookActionButton("photos_restore",action:{do {try library.restore(selected);self.selected=nil} catch {self.error=error.localizedDescription}}) {Image(systemName:"arrow.uturn.backward").padding(8)}.accessibilityLabel("恢复图片")}
                    BookActionButton("photos_delete",action:{pendingDelete=selected}) {Image(systemName:"trash").padding(8)}.accessibilityLabel("删除图片")
                }
                if let image=UIImage(contentsOfFile:selected.url.path) {Image(uiImage:image).resizable().scaledToFit().frame(maxWidth:.infinity,maxHeight:.infinity)}
            } else if displayed.isEmpty {
                Spacer();Image(systemName:"photo.on.rectangle").font(.system(size:35)).foregroundStyle(.secondary)
                Text(trash ? "垃圾桶为空" : "照片和模拟器截图会显示在这里").font(.system(size:12)).foregroundStyle(.secondary);Spacer()
            } else {
                ScrollViewReader {proxy in ScrollView {
                    LazyVGrid(columns:[GridItem(.adaptive(minimum:78),spacing:7)],spacing:7) {
                        ForEach(displayed) {item in
                            BookActionButton("photo_"+item.id,action:{selected=item}) {
                                ZStack(alignment:.bottomTrailing) {
                                    if let image=library.thumbnail(item) {Image(uiImage:image).resizable().scaledToFill().frame(height:78).clipped().clipShape(RoundedRectangle(cornerRadius:6))}
                                    Image(systemName:item.screenshot ? "rectangle.dashed" : "camera.fill").font(.system(size:10)).padding(4).background(.black.opacity(0.55),in:Capsule()).foregroundStyle(.white).padding(3)
                                }
                            }.id(item.id).accessibilityLabel(item.screenshot ? "模拟器截图" : "照片")
                        }
                    }.padding(8)
                }.onAppear {pointer.scroll={steps in
                    guard !displayed.isEmpty else {return}
                    scrollIndex=max(0,min(displayed.count-1,scrollIndex+(steps>0 ? 1 : -1)))
                    withAnimation {proxy.scrollTo(displayed[scrollIndex].id,anchor:.top)}
                }}}
            }
            if let error {Text(error).font(.caption).foregroundStyle(.red)}
        }.padding(5).frame(maxWidth:.infinity,maxHeight:.infinity)
            .onAppear {library.reload();if let initialURL {selected=displayed.first {$0.url==initialURL}};syncAspect();pointer.page={changePhoto($0)}}
            .onChange(of:selected?.id) {_,_ in syncAspect()}
            .onDisappear {pointer.scroll=nil;pointer.page=nil;pointer.mediaAspect=nil}
            .confirmationDialog(trash ? "彻底删除这张图片？无法恢复。" : "将这张图片移到垃圾桶？",isPresented:Binding(get:{pendingDelete != nil},set:{if !$0 {pendingDelete=nil}}),titleVisibility:.visible) {
                Button(trash ? "彻底删除" : "移到垃圾桶",role:.destructive) {if let item=pendingDelete {do {if trash {try library.permanentlyDelete(item)} else {try library.delete(item)};selected=nil} catch {self.error=error.localizedDescription}};pendingDelete=nil}
                Button("取消",role:.cancel) {pendingDelete=nil}
            }
    }
}
private final class BookCameraSession:NSObject,ObservableObject,AVCapturePhotoCaptureDelegate {
    let session=AVCaptureSession()
    private let queue=DispatchQueue(label:"nukebook.camera")
    private let output=AVCapturePhotoOutput()
    private var configured=false
    private var rotation:AVCaptureDevice.RotationCoordinator?
    private var active=false
    @Published var ready=false
    @Published var busy=false
    @Published var message=""
    @Published var savedURL:URL?
    func start() {
        active=true
        switch AVCaptureDevice.authorizationStatus(for:.video) {
        case .authorized:configure()
        case .notDetermined:AVCaptureDevice.requestAccess(for:.video) {[weak self] granted in DispatchQueue.main.async {guard let self,self.active else {return};if granted {self.configure()} else {self.message="相机权限未开启"}}}
        default:message="请在系统设置中允许 NUKE BOY 使用相机"
        }
    }
    private func configure() {
        queue.async {[weak self] in
            guard let self else {return}
            if !self.configured {
                guard let device=AVCaptureDevice.default(.builtInWideAngleCamera,for:.video,position:.back) ?? AVCaptureDevice.default(for:.video) else {DispatchQueue.main.async {self.message="此设备没有可用相机"};return}
                do {
                    let input=try AVCaptureDeviceInput(device:device)
                    self.session.beginConfiguration()
                    self.session.sessionPreset = .photo
                    guard self.session.canAddInput(input),self.session.canAddOutput(self.output) else {self.session.commitConfiguration();DispatchQueue.main.async {self.message="无法启动相机"};return}
                    self.session.addInput(input);self.session.addOutput(self.output)
                    self.rotation=AVCaptureDevice.RotationCoordinator(device:device,previewLayer:nil)
                    self.session.commitConfiguration();self.configured=true
                } catch {DispatchQueue.main.async {self.message=error.localizedDescription};return}
            }
            self.session.startRunning()
            DispatchQueue.main.async {self.ready=true}
        }
    }
    func stop() {
        active=false;ready=false
        queue.async {[weak self] in self?.session.stopRunning()}
    }
    func capture() {
        guard ready,!busy else {return};busy=true
        queue.async {
            if let connection=self.output.connection(with:.video),let angle=self.rotation?.videoRotationAngleForHorizonLevelCapture,connection.isVideoRotationAngleSupported(angle) {connection.videoRotationAngle=angle}
            self.output.capturePhoto(with:AVCapturePhotoSettings(),delegate:self)
        }
    }
    func photoOutput(_ output:AVCapturePhotoOutput,didFinishProcessingPhoto photo:AVCapturePhoto,error:Error?) {
        let data=photo.fileDataRepresentation()
        Task {@MainActor in
            self.busy=false
            if let error {self.message=error.localizedDescription;return}
            guard let data,let image=UIImage(data:data) else {self.message="照片保存失败";return}
            do {let size=CGSize(width:min(image.size.width,image.size.height*4/3),height:min(image.size.height,image.size.width*3/4))
                let format=UIGraphicsImageRendererFormat();format.scale=1
                let cropped=UIGraphicsImageRenderer(size:size,format:format).image {_ in image.draw(at:CGPoint(x:(size.width-image.size.width)/2,y:(size.height-image.size.height)/2))}
                self.savedURL=try BookMediaLibrary.shared.save(cropped,screenshot:false);self.message="已保存到相册"} catch {self.message=error.localizedDescription}
        }
    }
}
private final class BookCameraPreviewView:UIView {
    override class var layerClass:AnyClass {AVCaptureVideoPreviewLayer.self}
    var preview:AVCaptureVideoPreviewLayer {layer as! AVCaptureVideoPreviewLayer}
    private var rotation:AVCaptureDevice.RotationCoordinator?
    private var observation:NSKeyValueObservation?
    func updateRotation() {
        guard rotation == nil,let device=(preview.session?.inputs.first as? AVCaptureDeviceInput)?.device else {return}
        let coordinator=AVCaptureDevice.RotationCoordinator(device:device,previewLayer:preview)
        rotation=coordinator
        observation=coordinator.observe(\.videoRotationAngleForHorizonLevelPreview,options:[.initial,.new]) {[weak self] value,_ in
            let angle=value.videoRotationAngleForHorizonLevelPreview
            DispatchQueue.main.async {
                guard let connection=self?.preview.connection,connection.isVideoRotationAngleSupported(angle) else {return}
                connection.videoRotationAngle=angle
            }
        }
    }
    override func layoutSubviews() {super.layoutSubviews();updateRotation()}
}
private struct BookCameraPreview:UIViewRepresentable {
    let session:AVCaptureSession
    func makeUIView(context:Context)->BookCameraPreviewView {let view=BookCameraPreviewView();view.preview.session=session;view.preview.videoGravity = .resizeAspectFill;return view}
    func updateUIView(_ view:BookCameraPreviewView,context:Context) {view.updateRotation()}
}
private struct BookCameraWindow:View {
    @StateObject private var camera=BookCameraSession()
    @State private var viewingPhoto=false
    @EnvironmentObject private var pointer:BookPointerRegistry
    @Environment(\.scenePhase) private var phase
    var body:some View {
        Group {
        if viewingPhoto,let url=camera.savedURL {
            VStack(spacing:0) {
                BookActionButton("camera_return",action:{viewingPhoto=false;pointer.mediaAspect=nil;camera.start()}) {Label("相机",systemImage:"chevron.left").font(.caption).padding(4)}
                BookPhotosWindow(initialURL:url)
            }
        } else {
        VStack(spacing:4) {
            ZStack {
                Color.black
                BookCameraPreview(session:camera.session)
                if !camera.ready {Text(camera.message.isEmpty ? "正在打开相机…" : camera.message).font(.caption).multilineTextAlignment(.center).padding()}
            }.aspectRatio(4.0/3.0,contentMode:.fit).clipShape(RoundedRectangle(cornerRadius:7))
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .accessibilityIdentifier("cameraInlinePreview")
            HStack {
                if let url=camera.savedURL,let image=UIImage(contentsOfFile:url.path) {
                    BookActionButton("camera_thumbnail",action:{camera.stop();viewingPhoto=true}) {
                        Image(uiImage:image).resizable().scaledToFill().frame(width:36,height:36).clipShape(RoundedRectangle(cornerRadius:5)).overlay(RoundedRectangle(cornerRadius:5).stroke(.white.opacity(0.5),lineWidth:1))
                    }.accessibilityLabel("查看刚拍摄的照片")
                } else {Color.clear.frame(width:36,height:36)}
                Spacer()
                BookActionButton("camera_shutter",action:camera.capture) {
                    Circle().fill(.white).frame(width:35,height:35).padding(3).overlay(Circle().stroke(.white,lineWidth:1))
                }.disabled(!camera.ready || camera.busy).accessibilityLabel("拍照")
                Spacer()
                Color.clear.frame(width:36,height:36)
            }.frame(height:42)
        }.padding(4)
        }
        }.onAppear {camera.start()}.onDisappear {camera.stop()}
            .onChange(of:phase) {_,value in if value == .active && !viewingPhoto {camera.start()} else {camera.stop()}}
    }
}

private final class GameCanvasWebView:WKWebView {
    override var editingInteractionConfiguration:UIEditingInteractionConfiguration {.none}
}

private func bookTyped(_ name:String,into text:inout String) {
    switch name {
    case "Backspace":if !text.isEmpty {text.removeLast()}
    case "Enter":text.append("\n")
    case " ","Space":text.append(" ")
    case "Tab":text.append("\t")
    default:if name.count==1 {text.append(name)}
    }
}
private struct BookNote:Codable,Identifiable {
    var id=UUID().uuidString
    var text=""
    var title:String {String(text.split(separator:"\n").first ?? "新备忘录").prefix(24).description}
}
@MainActor private final class BookNotesStore:ObservableObject {
    static let shared=BookNotesStore()
    @Published var notes:[BookNote] {didSet {if let data=try? JSONEncoder().encode(notes) {UserDefaults.standard.set(data,forKey:"bookNotesV1")}}}
    private init() {notes=UserDefaults.standard.data(forKey:"bookNotesV1").flatMap {try? JSONDecoder().decode([BookNote].self,from:$0)} ?? []}
}
private struct BookNotesWindow:View {
    @ObservedObject private var store=BookNotesStore.shared
    @EnvironmentObject private var pointer:BookPointerRegistry
    @State private var selection:String?
    @State private var deleting=false
    private var text:Binding<String> {Binding(get:{store.notes.first {$0.id==selection}?.text ?? ""},set:{value in if let i=store.notes.firstIndex(where:{$0.id==selection}) {store.notes[i].text=value}})}
    private func create() {let note=BookNote();store.notes.insert(note,at:0);selection=note.id}
    var body:some View {
        VStack(spacing:6) {
            HStack {
                BookActionButton("notes_add",action:create) {Label("新建",systemImage:"square.and.pencil").padding(6)}
                Spacer()
                if selection != nil {BookActionButton("notes_delete",action:{deleting=true}) {Image(systemName:"trash").padding(6)}}
            }
            ScrollView(.horizontal) {HStack {ForEach(store.notes) {note in
                BookActionButton("note_"+note.id,action:{selection=note.id}) {Text(note.title).lineLimit(1).font(.caption).padding(6).background(selection==note.id ? Color.white.opacity(0.18) : .clear,in:RoundedRectangle(cornerRadius:5))}
            }}}
            if selection != nil {TextEditor(text:text).font(.system(size:14)).scrollContentBackground(.hidden).accessibilityIdentifier("notes_editor")}
            else {Text("点击新建，记录想法").foregroundStyle(.secondary).frame(maxWidth:.infinity,maxHeight:.infinity)}
        }.padding(8).onAppear {
            if selection==nil {selection=store.notes.first?.id}
            pointer.textInput={name in var value=text.wrappedValue;bookTyped(name,into:&value);text.wrappedValue=value}
        }.onDisappear {pointer.textInput=nil}
        .confirmationDialog("删除这条备忘录？",isPresented:$deleting,titleVisibility:.visible) {
            Button("删除",role:.destructive) {store.notes.removeAll {$0.id==selection};selection=store.notes.first?.id}
            Button("取消",role:.cancel) {}
        }
    }
}
private struct BookCalendarWindow:View {
    @EnvironmentObject private var pointer:BookPointerRegistry
    @AppStorage("bookCalendarEntriesV1",store:.standard) private var entriesJSON="{}"
    @State private var month=Date()
    @State private var selected=Date()
    private let calendar=Calendar.current
    private var entries:[String:String] {(try? JSONDecoder().decode([String:String].self,from:Data(entriesJSON.utf8))) ?? [:]}
    private var dayKey:String {let c=calendar.dateComponents([.year,.month,.day],from:selected);return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"}
    private var entry:Binding<String> {Binding(get:{entries[dayKey] ?? ""},set:{value in var all=entries;all[dayKey]=value;if let data=try? JSONEncoder().encode(all),let json=String(data:data,encoding:.utf8) {entriesJSON=json}})}
    private func shift(_ n:Int) {month=calendar.date(byAdding:.month,value:n,to:month) ?? month}
    var body:some View {
        let first=calendar.date(from:calendar.dateComponents([.year,.month],from:month)) ?? month
        let offset=(calendar.component(.weekday,from:first)-calendar.firstWeekday+7)%7
        let count=calendar.range(of:.day,in:.month,for:month)?.count ?? 30
        VStack(spacing:4) {
            HStack {
                BookActionButton("calendar_previous",action:{shift(-1)}) {Image(systemName:"chevron.left").padding(7)}
                Spacer();Text(month,format:.dateTime.year().month()).font(.system(size:13,weight:.semibold));Spacer()
                BookActionButton("calendar_today",action:{month=Date();selected=Date()}) {Text("今天").font(.caption).padding(5)}
                BookActionButton("calendar_next",action:{shift(1)}) {Image(systemName:"chevron.right").padding(7)}
            }
            HStack {ForEach(0..<7,id:\.self) {i in Text(calendar.veryShortWeekdaySymbols[(i+calendar.firstWeekday-1)%7]).font(.system(size:10)).frame(maxWidth:.infinity)}}
            LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:2),count:7),spacing:2) {
                ForEach(0..<((offset+count+6)/7)*7,id:\.self) {i in
                    let day=i-offset+1
                    if day>0 && day<=count,let date=calendar.date(byAdding:.day,value:day-1,to:first) {
                        BookActionButton("calendar_day_\(day)",action:{selected=date}) {
                            Text("\(day)").font(.system(size:11,weight:calendar.isDateInToday(date) ? .bold : .regular)).frame(maxWidth:.infinity).frame(height:19)
                                .background(calendar.isDate(date,inSameDayAs:selected) ? Color.white.opacity(0.25) : .clear,in:RoundedRectangle(cornerRadius:4))
                                .overlay(alignment:.bottom) {if entries["\(calendar.component(.year,from:date))-\(calendar.component(.month,from:date))-\(day)"]?.isEmpty==false {Circle().fill(.white).frame(width:3,height:3)}}
                        }
                    } else {Color.clear.frame(height:19)}
                }
            }
            Divider()
            HStack {Text(selected,format:.dateTime.month().day()).font(.caption);Text("日程").font(.caption).foregroundStyle(.secondary);Spacer()}
            TextEditor(text:entry).font(.system(size:12)).scrollContentBackground(.hidden).frame(minHeight:28).accessibilityIdentifier("calendar_entry")
        }.padding(8).onAppear {pointer.textInput={name in var value=entry.wrappedValue;bookTyped(name,into:&value);entry.wrappedValue=value}}.onDisappear {pointer.textInput=nil}
    }
}

private struct BookUtilityIcon:View {
    let app:BookUtility
    var body:some View {
        GeometryReader {g in
            let w=g.size.width
            ZStack {
                RoundedRectangle(cornerRadius:w*0.23).fill(LinearGradient(colors:[Color(white:0.99),Color(white:0.82)],startPoint:.topLeading,endPoint:.bottomTrailing))
                switch app {
                case .photos:
                    RoundedRectangle(cornerRadius:w*0.23).fill(Color(red:0.29,green:0.35,blue:0.55))
                    Image(systemName:"photo.stack.fill").font(.system(size:w*0.52,weight:.regular)).foregroundStyle(Color(red:0.94,green:0.87,blue:0.76)).rotationEffect(.degrees(-6))
                case .calendar:
                    TimelineView(.periodic(from:.now,by:60)) {context in
                        VStack(spacing:0) {
                            Text("\(Calendar.current.component(.month,from:context.date))月")
                                .font(.system(size:w*0.18,weight:.semibold)).foregroundStyle(.white)
                                .frame(maxWidth:.infinity).frame(height:w*0.28).background(Color(red:0.88,green:0.23,blue:0.24))
                            Text("\(Calendar.current.component(.day,from:context.date))号")
                                .font(.system(size:w*0.34,weight:.medium,design:.rounded)).foregroundStyle(Color(white:0.16))
                                .frame(maxWidth:.infinity,maxHeight:.infinity)
                        }
                    }
                case .calculator:
                    RoundedRectangle(cornerRadius:w*0.23).fill(LinearGradient(colors:[Color(white:0.28),Color(white:0.10)],startPoint:.topLeading,endPoint:.bottomTrailing))
                    VStack(spacing:w*0.07) {
                        HStack(spacing:w*0.06) {
                            VStack(spacing:w*0.05) {ForEach(["+","−"],id:\.self) {symbol in Text(symbol).font(.system(size:w*0.22,weight:.medium)).frame(maxWidth:.infinity,maxHeight:.infinity).background(Color(white:0.42),in:RoundedRectangle(cornerRadius:w*0.04))}}
                            Text("=").font(.system(size:w*0.29,weight:.medium)).frame(maxWidth:.infinity,maxHeight:.infinity).background(LinearGradient(colors:[Color(red:1,green:0.67,blue:0.22),Color(red:0.94,green:0.38,blue:0.08)],startPoint:.top,endPoint:.bottom),in:RoundedRectangle(cornerRadius:w*0.05))
                        }.foregroundStyle(.white)
                    }.padding(w*0.12)
                case .trash:
                    RoundedRectangle(cornerRadius:w*0.23).fill(LinearGradient(colors:[Color(white:0.96),Color(white:0.78)],startPoint:.topLeading,endPoint:.bottomTrailing))
                    Image(systemName:"trash").font(.system(size:w*0.58,weight:.light))
                        .foregroundStyle(LinearGradient(colors:[Color(white:0.55),Color(white:0.22)],startPoint:.topLeading,endPoint:.bottomTrailing))
                        .shadow(color:.white.opacity(0.9),radius:0,x:0,y:1)
                case .notes:
                    VStack(spacing:0) {Rectangle().fill(Color(red:0.98,green:0.78,blue:0.2)).frame(height:w*0.28);VStack(spacing:w*0.10) {ForEach(0..<4,id:\.self) {_ in Rectangle().fill(Color(white:0.72)).frame(height:w*0.015)}}.padding(w*0.14)}
                default:
                    RoundedRectangle(cornerRadius:w*0.23).fill(LinearGradient(colors:app.colors,startPoint:.topLeading,endPoint:.bottomTrailing))
                    Image(systemName:app.icon).font(.system(size:w*0.48,weight:.medium)).foregroundStyle(app == .camera ? Color(white:0.15) : .white)
                }
            }.frame(width:w,height:w).clipped().clipShape(RoundedRectangle(cornerRadius:w*0.23)).overlay(RoundedRectangle(cornerRadius:w*0.23).strokeBorder(.white.opacity(0.45),lineWidth:0.6)).shadow(color:.black.opacity(0.22),radius:2,y:1)
        }
    }
}

private struct BookBasketShape:Shape {
    func path(in rect:CGRect)->Path {
        Path {p in p.move(to:CGPoint(x:rect.minX,y:rect.minY));p.addLine(to:CGPoint(x:rect.maxX,y:rect.minY));p.addLine(to:CGPoint(x:rect.maxX-rect.width*0.12,y:rect.maxY));p.addQuadCurve(to:CGPoint(x:rect.minX+rect.width*0.12,y:rect.maxY),control:CGPoint(x:rect.midX,y:rect.maxY+rect.height*0.05));p.closeSubpath()}
    }
}

private struct NukeGuideTopic:Identifiable {
    let id:String
    let title:String
    let icon:String
    let sections:[(String,String)]
    static let all:[NukeGuideTopic]=[
        .init(id:"start",title:"开始使用",icon:"play.rectangle",sections:[
            ("先准备游戏，再导入","NUKE BOY 是本地运行工具，不随程序提供商业游戏本体。请准备你有权使用的 Windows PC 版游戏完整文件。它不是任意 EXE 都能运行的通用电脑。"),
            ("找到设置入口","横屏海报墙：点设置齿轮。竖屏 NUKE DESK 桌面：点程序坞中的设置图标。进入「游戏管理」导入；阅读教程则进入「帮助与关于」。"),
            ("启动与切换","点击海报或程序坞游戏图标即可启动。竖屏时上方显示游戏、下方显示操控区；横屏使用掌机布局。NUKE DESK 桌面与键盘布局仅用于竖屏。切换方向前请关闭系统旋转锁定。"),
            ("保存后再退出","先使用游戏自己的存档功能，再在设置中同步存档。点游戏中的齿轮 →「返回主页」→ 确认结束，即可回到首页。这个操作会结束当前游戏，不会代替游戏内保存。")]),
        .init(id:"package",title:"准备 ZIP",icon:"shippingbox",sections:[
            ("压缩完整的安装目录","先在电脑上合法安装并确认游戏文件齐全，再把整个游戏文件夹压缩成一个 ZIP。保留原目录、数据、动画、音乐、字体及游戏需要的其他文件；不要只放 EXE、快捷方式或安装程序。"),
            ("一个 ZIP，只放一款游戏","主程序可在 ZIP 根目录或子文件夹内，程序会按文件名识别。不要把多个游戏或两套主程序放进同一个 ZIP，也不要把另一个 ZIP、RAR、7z、ISO 当作游戏目录放进去。"),
            ("街机 ROM",GameProfile.extraBoards.isEmpty ? "支持美版 pacman.zip 完整十芯片包。投币后按开始，使用方向键移动。" : "导入完整母版 ZIP：mslug、dino、dynwar、wof（亚洲版 wofa 需同时导入 wof）或美版 pacman。合金弹头另需先导入 neogeo.zip（含 sp-s3.sp1、sm1.sm1、sfix.sfix）。按投币，再按开始。键盘用 5、1、方向键和 Z/X/C。每15秒与退出时自动存档。"),
            ("GBA 卡带","将自备的 16 KiB 原机 BIOS 或 GBA.js 的 resources/bios.bin 压缩为 gba_bios.zip，在游戏管理中导入一次。再导入 .gba 或只含一款游戏的 ZIP，最大 32 MiB。手柄支持方向、A/B、L/R、Start 和 Select。请在游戏内存档并正常退出，暂不支持即时存档。"),
            ("FC / NES 卡带","可以直接导入 .nes，或只含一份 .nes 的 ZIP。首版支持普通 iNES、NTSC 时序和已支持的 Mapper；最大16 MiB。暂不支持 NES 2.0、PAL、FDS、UNIF、密码包或多 ROM 合集。不提供 ROM 或 BIOS。"),
            ("压缩格式","使用不加密、不分卷的普通 ZIP，采用「存储」或 Deflate 压缩，文件名优先用 UTF-8。当前不支持 ZIP64、密码包、分卷 ZIP、RAR 或 7z。不要仅修改扩展名把其他格式伪装成 ZIP。"),
            ("大小与空间","单个文件和生成的优化包须低于 4 GiB；过大包或文件过多可能超过普通 ZIP 的限制。导入会复制文件，并可能展开优化资源、转换音乐，请预留明显多于原包大小的空闲空间；空间不足时先清理无关文件。"),
            ("保留你的原始文件","把原始 ZIP 另存备份。导入后的文件保存在本机应用内；删除本应用或删除游戏可能导致本地文件与存档丢失。")]),
        .init(id:"support",title:"支持哪些游戏",icon:"gamecontroller",sections:[
            ("按主程序识别，不按 ZIP 名字","下方列表来自程序当前的识别配置。ZIP 可以自行命名；其中必须有对应的主程序和配套资源。不能通过改 EXE 文件名让未适配游戏获得兼容。"),
            ("版本需要匹配","三国志 9 和三国志 11 需要威力加强版对应主程序。安装器、不同引擎的重制版、其他平台版本不能视为同一版本。不同语言、补丁和发行版仍可能有差异。"),
            ("识别成功不等于所有版本保证可玩","当前只为列出的游戏建立了适配配置。程序检测主程序，并不自动证明整个资源包完整或所有关卡已测试。缺资源、依赖联网启动或发行平台验证的版本可能无法运行。请使用自己的完整游戏文件，不要下载不明修改包。")]),
        .init(id:"import",title:"一步步导入",icon:"square.and.arrow.down",sections:[
            ("1 · 将 ZIP 放到手机","通过你习惯的文件传输方式，把 ZIP 存入 iPhone「文件」App。若位于云盘，先下载到本机，确认能读取完整文件。"),
            ("2 · 选择导入游戏","在 NUKE BOY 打开「设置 → 游戏管理 → 导入游戏」，在文件选择器中选中 ZIP；FC 和 GBA 卡带可直接选择 .nes 和 .gba 文件。可直接选择文件夹或一次选择多个包，但每个包应只含一款游戏。游戏运行时请先保存并退出，再管理文件。"),
            ("3 · 等待资源准备完成","导入会识别主程序、复制 ZIP，部分游戏还会优化资源或准备背景音乐。首次处理大包会比以后启动慢。保持程序在前台，等待进度完成，不要连续重复导入。"),
            ("4 · 检查并启动","游戏管理中应出现文件夹式游戏条目、名称和大小；首页出现对应海报或程序坞图标。点击即可启动。同一份已导入 ZIP 会被识别为已有资源，不必反复导入。"),
            ("如果提示无法识别","核对「支持哪些游戏」中的 EXE 名字及版本；在电脑上解压检查它确实在 ZIP 内。不要重命名其他游戏的 EXE，也不要把安装器当成本体。")]),
        .init(id:"controls",title:"游戏怎么操作",icon:"hand.tap",sections:[
            ("直接触摸游戏画面","点按上方游戏画面，等同对应位置的鼠标左键。双指拖动用于地图／视角操作，实际效果取决于游戏。三根手指轻点游戏画面可截图；移动或长按不算截图手势。"),
            ("FC 手柄与存档","FC 使用摇杆方向、A/B 持续按键，Select 和 Start 对应选择与开始；键盘可用方向键、Z/X、Shift/Enter。约每15秒和正常退出时保存即时状态，重新打开自动续玩。存档按 ROM 内容隔离，原版游戏的电池 RAM 随状态保留；强制结束 App 可能丢失最近15秒进度。导出的状态只适用于同一 ROM 和 JSNES 核心版本，不是通用 .sav。"),
            ("摇杆与 A/B/X/Y","摇杆可按游戏设置用于光标或地图方向。多数游戏：A 为左键确认（也可设为回车）、B 为 Esc 返回、Y 为 Tab 切换；X 在富甲天下 4 中用于掷骰，其他配置通常为左键。魔法门 7 使用专门的移动、攻击、互动、法术和回合映射。不同游戏请在操控设置中核对。"),
            ("键盘与触摸板","竖屏下可选择 NUKE DESK 键盘布局。触摸板单指移动光标；单击左键，双击右键。右边缘或双指上下滑动为滚轮。双击右键需要区分于两次左键点击，不要把它当 PC 的双击打开。"),
            ("照片翻页手势","在应用内相册查看单张照片时，双指左右滑动触摸板切换上一张／下一张。这是照片查看功能，不是所有游戏通用的翻页操作。"),
            ("选择与编辑操控布局","在「设置 → 操控」选择手柄或键盘、调节光标速度、显示按键中文或触摸板左右键。左右键默认隐藏。游戏中的设置菜单提供按键编辑，长按设置键也可进入编辑；调整位置和大小后保存。支持的布局下，双指横滑操控区可切换手柄与键盘。")]),
        .init(id:"display",title:"画面与声音",icon:"display",sections:[
            ("画面比例与分辨率","游戏中点击齿轮 →「显示方式」，可快捷选择全屏、窗口或拉伸；竖屏时仅调整上方游戏区域，下方操控区仍然保留。也可在「设置 → 画面与性能」选择比例、输出分辨率与性能显示。原比例保持人物不变形；拉伸可以铺满显示区域，但会改变形状。更高输出分辨率不会凭空增加旧游戏素材细节，也可能增加负担。"),
            ("竖屏分界线","需要校准折痕或上下屏区域时，在操控设置开启分界线调整，再回到能看到游戏与操控区的界面拖动中间分界线。关闭调整后，分界线不会响应拖动。让画面避开实际折痕区域。"),
            ("音量分开设置","游戏音量／静音与界面提示音是两组设置。没有声音时先检查这两组设置及手机实际音量；只有音效、没有音乐时，还需检查游戏包是否含完整音乐资源。"),
            ("性能策略","自动模式根据系统温度与低电量状态调整负载；优先流畅尽量保持运行速度；省电降温模式限制运算占用并降低画面更新目标。降低负载可能同时降低帧率，实际效果取决于游戏。"),
            ("卡顿时如何处理","先保持原生分辨率，关闭不需要的效果；避免手机过热和同时运行重负载任务。观察性能参数，记录是哪款游戏、哪个场景、哪些设置。不能用固定帧率承诺所有旧游戏都流畅。")]),
        .init(id:"desktop",title:"桌面工具",icon:"laptopcomputer",sections:[
            ("程序坞","竖屏桌面把已导入游戏和工具放在程序坞。点击图标打开；长按拖动可调整顺序，顺序保存在本机。指针经过图标会放大。设置图标也在程序坞中。"),
            ("相机与相册","第一次打开相机才申请相机权限。相机在窗口内 4:3 取景；拍照后点左下角缩略图查看。拍摄照片与三指游戏截图都保存在应用内相册，不会自动加入系统照片库；可使用分享按钮导出。"),
            ("垃圾桶与恢复","相册删除图片会移入垃圾桶。打开垃圾桶，选择图片后可查看、恢复或彻底删除。恢复后返回相册查看；彻底删除需要确认，完成后无法在应用内恢复。删除游戏不经过这个图片垃圾桶。"),
            ("计算器、日历、备忘录","计算器支持基本四则运算、百分比和键盘输入。日历可切换月份、选择日期并填写当天日程；备忘录可新建、编辑和删除，自动保存在本机。这些工具不是系统日历／备忘录同步服务，当前不提供提醒通知或跨设备同步。")]),
        .init(id:"saves",title:"存档与资源",icon:"externaldrive",sections:[
            ("游戏保存与同步是两件事","先在游戏菜单内创建存档，再在 NUKE BOY 设置中同步存档。同步负责把模拟环境中的已有存档保存到本机，不会替你创建游戏进度。重要进度建议在退出前手动同步。"),
            ("导出备份","游戏管理条目在存在存档时会显示分享／导出入口，可导出存档 JSON。将其保存到应用外的可靠位置。当前界面尚无通用存档导入还原按钮，不要把导出功能理解成完整的一键迁移。"),
            ("删除游戏前","游戏管理中可查看名称、大小并删除。确认框会提示删除游戏资源、缓存和本地存档；原始导入 ZIP 不受影响。删除前先保存并备份需要的进度，图片垃圾桶不能恢复已删除游戏。"),
            ("本机存储","游戏文件、照片、备忘录和日程在本机应用中保存。不要把它们当作云端备份。卸载应用前，先导出你需要保留的资料。")]),
        .init(id:"trouble",title:"遇到问题",icon:"questionmark.circle",sections:[
            ("文件格式错误／导入失败","先确认 ZIP 下载完整、不是密码包／分卷／ZIP64。重新用普通 ZIP、UTF-8 文件名、存储或 Deflate 压缩。检查剩余空间和包内是否有且仅有一款对应主程序。"),
            ("首次载入慢／停在 Loading","资源优化和音乐准备会增加首次等待时间；不能只凭等待时间判断已死机。如果长时间没有进展，记录游戏名、来源版本、包大小及错误提示，保存信息后重试。不要连续后台切换或重复导入。"),
            ("黑屏、无音乐、无法确认","检查完整资源、版本与输出设置；先用原生分辨率复测。确认当前是触摸屏点按、左键还是右键，某些游戏需要右键取消／确认或先结束当前操作。能进入主菜单不代表所有资源都齐全。"),
            ("旋转、相机与截图","横竖屏不切换时检查系统旋转锁定；相机无画面时检查系统相机权限。三指截图只在游戏画面区域触发。相册中的照片可恢复，彻底删除后不能恢复。"),
            ("反馈时提供什么","说明游戏与版本、从哪个界面开始、逐步操作、是否稳定复现，附应用截图和报错。性能参数能帮助定位；不要公开个人存档或账号敏感信息。")])
    ]
}
private struct NukeGuideView:View {
    let light:Bool
    @Binding var selected:String
    var showIllustration=true
    let showLicenses:()->Void
    let showLogs:()->Void
    private var topic:NukeGuideTopic {NukeGuideTopic.all.first {$0.id==selected} ?? NukeGuideTopic.all[0]}
    var body:some View {
        VStack(spacing:8) {
            ScrollView(.horizontal,showsIndicators:false) {
                HStack(spacing:6) {ForEach(NukeGuideTopic.all) {item in
                    Button {selected=item.id} label: {Label(item.title,systemImage:item.icon).font(.system(size:12,weight:.semibold)).padding(.horizontal,10).padding(.vertical,8).background(selected==item.id ? Color.primary.opacity(0.14) : Color.primary.opacity(0.04),in:Capsule())}.buttonStyle(.plain).accessibilityIdentifier("guide_"+item.id)
                }}
            }
            ScrollViewReader {proxy in
                ScrollView {
                    VStack(alignment:.leading,spacing:14) {
                        Color.clear.frame(height:0).id("guideTop")
                        if showIllustration {NukeGuideDiagram(kind:topic.id,light:light).frame(height:100).accessibilityLabel("操作步骤示意图")}
                        Text(topic.title).font(.system(size:21,weight:.bold))
                        if topic.id=="support" {
                            ForEach(GameProfile.supported,id:\.id) {game in
                                HStack {Image(systemName:"gamecontroller");VStack(alignment:.leading,spacing:3) {Text(game.title).font(.system(size:13,weight:.semibold));Text(game.fc ? "*.nes（无需改名）":game.executableName).font(.system(size:12,design:.monospaced)).textSelection(.enabled)}}.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(Color.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:9))
                            }
                        }
                        ForEach(Array(topic.sections.enumerated()),id:\.offset) {_,section in
                            VStack(alignment:.leading,spacing:6) {Text(section.0).font(.system(size:15,weight:.semibold));Text(section.1).font(.system(size:13)).fixedSize(horizontal:false,vertical:true).lineSpacing(4).textSelection(.enabled)}.frame(maxWidth:.infinity,alignment:.leading)
                        }
                        Button {showLogs()} label: {Label("诊断日志",systemImage:"doc.text.magnifyingglass")}.font(.system(size:13,weight:.semibold)).accessibilityIdentifier("diagnosticLogs")
                        Button("隐私与开源声明",action:showLicenses).font(.system(size:13,weight:.semibold)).padding(.vertical,8)
                        Text("NUKE BOY · 使用指南 · \(Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "") (\(Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? ""))").font(.system(size:10)).foregroundStyle(.secondary)
                    }.padding(12)
                }.onChange(of:selected) {_,_ in proxy.scrollTo("guideTop",anchor:.top)}
            }
        }.foregroundStyle(light ? Color(white:0.14) : Color(white:0.92)).accessibilityIdentifier("nukeUserGuide")
    }
}
private struct NukeGuideDiagram:View {
    let kind:String
    let light:Bool
    private func tile(_ icon:String,_ label:String)->some View {VStack(spacing:8) {Image(systemName:icon).font(.system(size:25));Text(label).font(.system(size:11,weight:.semibold)).multilineTextAlignment(.center)}.frame(maxWidth:.infinity)}
    var body:some View {
        Group {
            if kind=="package" || kind=="support" {
                HStack(spacing:12) {
                    tile("folder.fill","完整游戏文件夹")
                    VStack(alignment:.leading,spacing:5) {Label("主程序.exe",systemImage:"app");Label("数据／音乐／动画",systemImage:"folder");Label("保留目录结构",systemImage:"checkmark.circle")}.font(.system(size:11))
                    Image(systemName:"arrow.right");tile("doc.zipper","一款游戏.zip")
                }
            } else if kind=="import" || kind=="start" {
                HStack(spacing:4) {tile("folder","文件 App\n本地 ZIP");Image(systemName:"chevron.right");tile("gearshape","设置\n游戏管理");Image(systemName:"chevron.right");tile("square.and.arrow.down","导入\n等待完成");Image(systemName:"chevron.right");tile("play.rectangle","点击封面\n开始游戏")}
            } else if kind=="controls" || kind=="display" {
                HStack(spacing:16) {
                    VStack(spacing:3) {RoundedRectangle(cornerRadius:5).fill(Color.blue.opacity(0.24)).overlay(Text("游戏显示区").font(.caption));Rectangle().fill(.secondary).frame(height:5);HStack {Image(systemName:"l.joystick");Spacer();Text("A B X Y").font(.caption)}.padding(8).background(Color.primary.opacity(0.08))}.frame(width:110)
                    VStack(alignment:.leading,spacing:8) {Label("点按：左键",systemImage:"hand.tap");Label("双指拖动：视角",systemImage:"hand.draw");Label("三指轻点：截图",systemImage:"camera.viewfinder")}.font(.system(size:11))
                }
            } else if kind=="desktop" {
                HStack {tile("camera","拍照／截图");Image(systemName:"arrow.right");tile("photo.on.rectangle","应用内相册");Image(systemName:"arrow.right");tile("trash","垃圾桶");Image(systemName:"arrow.uturn.backward");tile("photo","恢复到相册")}
            } else if kind=="saves" {
                HStack {tile("gamecontroller","游戏内保存");Image(systemName:"chevron.right");tile("arrow.triangle.2.circlepath","同步存档");Image(systemName:"chevron.right");tile("square.and.arrow.up","导出备份")}
            } else {
                HStack {tile("doc.zipper","核对完整 ZIP");tile("display","还原画面设置");tile("camera.viewfinder","截图记录问题")}
            }
        }.padding(12).frame(maxWidth:.infinity,maxHeight:.infinity).background(LinearGradient(colors:light ? [Color.white.opacity(0.9),Color(white:0.86)] : [Color(white:0.22),Color(white:0.12)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:12)).overlay(alignment:.topTrailing) {Text("示意图").font(.system(size:9)).foregroundStyle(.secondary).padding(7)}
    }
}

private struct NukeGuideExperience:View {
    let light:Bool
    @Binding var selected:String
    let close:()->Void
    let backToSettings:()->Void
    let showLicenses:()->Void
    let showLogs:()->Void
    @AppStorage("portraitUpperFraction",store:.standard) private var split=0.50
    @State private var detail:String?
    @State private var step=0
    private let groups=[("start","快速开始"),("import","导入游戏"),("controls","操控指南"),("trouble","常见问题")]
    private var ink:Color {light ? Color(white:0.10) : Color(white:0.94)}
    private var secondary:Color {ink.opacity(0.55)}
    private var accent:Color {light ? Color(red:0.08,green:0.36,blue:0.25) : Color(white:0.83)}
    private var basic:Bool {selected=="start" || selected=="import"}
    private var cards:[(String,String,String,String)] {
        if selected=="controls" {return [("controls","play","触摸与按键","找到适合你的操控方式"),("display","play","画面与声音","比例、分辨率与音量"),("desktop","archive","桌面工具","相机、相册与日常工具")]}
        if selected=="trouble" {return [("trouble","import","遇到问题","按症状逐步排查"),("saves","archive","存档与备份","保存进度，妥善保留"),("support","play","支持的游戏","核对版本与文件要求")]}
        return [("package","archive","准备游戏","完整游戏文件夹压缩为 ZIP"),("import","import","导入文件","设置 → 游戏管理 → 导入游戏"),("start","play","开始游玩","等待完成，点击游戏封面")]
    }
    private var topic:NukeGuideTopic {NukeGuideTopic.all.first {$0.id==(detail ?? cards[min(step,2)].0)} ?? NukeGuideTopic.all[0]}
    private var heading:String {basic ? "导入你的第一款游戏" : selected=="controls" ? "以你习惯的方式游玩" : "找到问题的答案"}
    private var subtitle:String {basic ? "准备完整文件，三步开始。" : selected=="controls" ? "手柄、键盘和触摸板，自由选择。" : "从文件到存档，一步步确认。"}
    private func selectGroup(_ id:String) {selected=id;detail=nil;step=0}
    private func asset(_ name:String)->some View {
        Group {if let image=GuideArtwork.image(name) {Image(uiImage:image).resizable().scaledToFit()} else {Color.clear}}
            .accessibilityHidden(true)
    }
    private func surface<Content:View>(@ViewBuilder content:()->Content)->some View {
        content().background(LinearGradient(colors:light ? [Color.white.opacity(0.9),Color(white:0.97)] : [Color(white:0.20),Color(white:0.13)],startPoint:.topLeading,endPoint:.bottomTrailing),in:RoundedRectangle(cornerRadius:16))
            .overlay(RoundedRectangle(cornerRadius:16).strokeBorder(ink.opacity(light ? 0.05 : 0.1),lineWidth:0.5))
            .shadow(color:.black.opacity(light ? 0.07 : 0.18),radius:8,y:4)
    }
    var body:some View {
        GeometryReader {g in
            let portrait=g.size.width<g.size.height
            Group {if portrait {portraitLayout(g.size)} else {landscapeLayout(g.size)}}
                .frame(width:g.size.width,height:g.size.height)
        }.foregroundStyle(ink)
            .background(LinearGradient(colors:light ? [Color(red:0.986,green:0.983,blue:0.977),Color(red:0.947,green:0.944,blue:0.937)] : [Color(white:0.12),Color(white:0.055)],startPoint:.topLeading,endPoint:.bottomTrailing))
            .onAppear {if !groups.contains(where:{$0.0==selected}) {selected="import"}}

    }
    private func landscapeLayout(_ size:CGSize)->some View {
        HStack(spacing:0) {
            VStack(alignment:.leading,spacing:size.height<480 ? 8 : 16) {
                Text("使用指南").font(.system(size:25,weight:.bold)).padding(.bottom,12)
                ForEach(groups,id:\.0) {id,title in
                    Button {selectGroup(id)} label: {Text(title).font(.system(size:15,weight:.medium)).frame(maxWidth:.infinity,alignment:.leading).padding(.horizontal,12).frame(height:42).background(selected==id ? accent : .clear,in:RoundedRectangle(cornerRadius:10)).foregroundStyle(selected==id ? (light ? Color.white : Color.black) : ink)}.buttonStyle(.plain).accessibilityIdentifier("guide_group_"+id)
                }
                Button(action:showLogs) {Label("诊断日志",systemImage:"doc.text.magnifyingglass").font(.system(size:14,weight:.medium)).frame(maxWidth:.infinity,alignment:.leading).padding(12).background(ink.opacity(0.045),in:RoundedRectangle(cornerRadius:10))}.buttonStyle(.plain).accessibilityIdentifier("diagnosticLogs")
                Spacer(minLength:12)
                Button("返回设置",action:backToSettings).font(.system(size:12,weight:.medium)).foregroundStyle(secondary)
                Text("NUKE BOY").font(.system(size:13,weight:.bold))
            }.padding(size.height<480 ? 16 : 22).frame(width:min(218,max(160,size.width*0.19)))
            Rectangle().fill(ink.opacity(0.07)).frame(width:0.5)
            VStack(alignment:.leading,spacing:12) {
                HStack(alignment:.top) {
                    VStack(alignment:.leading,spacing:5) {
                        Text(detail==nil ? heading : topic.title).font(.system(size:size.height<480 ? 25 : 31,weight:.bold))
                        if detail==nil {Text(subtitle).font(.system(size:14)).foregroundStyle(secondary)}
                    }
                    Spacer()
                    Button("完成",action:close).buttonStyle(SatinControlStyle(light:light,primary:true)).accessibilityIdentifier("settingsDone")
                }
                if detail != nil {
                    detailReader
                    Button {detail=nil} label: {Label("返回指南",systemImage:"chevron.left")}.font(.system(size:13,weight:.medium)).accessibilityIdentifier("guideBack")
                } else {
                    HStack(spacing:12) {
                        ForEach(Array(cards.enumerated()),id:\.offset) {i,card in
                            Button {detail=card.0;step=i} label: {
                                surface {
                                    VStack(alignment:.leading,spacing:8) {
                                        asset(card.1).frame(maxWidth:.infinity,maxHeight:.infinity).padding(8)
                                        Text(String(format:"%02d  ",i+1)+card.2).font(.system(size:18,weight:.bold)).lineLimit(1).minimumScaleFactor(0.75)
                                        Text(card.3).font(.system(size:12)).foregroundStyle(secondary).lineLimit(2).frame(height:30,alignment:.top)
                                    }.padding(14)
                                }
                            }.buttonStyle(.plain).accessibilityIdentifier("guide_card_"+card.0)
                        }
                    }.frame(maxHeight:.infinity)
                    supportLink
                    Text(basic ? "每个 ZIP 只放一款游戏。" : "点击卡片，查看完整操作说明。").font(.system(size:11)).foregroundStyle(secondary)
                }
            }.padding(size.height<480 ? 20 : 28)
        }
    }
    private func portraitLayout(_ size:CGSize)->some View {
        let compact=size.height<780
        let top=size.height*min(0.60,max(0.25,split))
        return VStack(spacing:0) {
            VStack(spacing:4) {
                HStack {Text(detail==nil ? (basic ? "导入游戏" : groups.first {$0.0==selected}?.1 ?? "使用指南") : topic.title).font(.system(size:25,weight:.bold));Spacer();Text("\(step+1) / 3").font(.system(size:14,weight:.medium)).foregroundStyle(secondary)}.padding(.horizontal,18).padding(.top,10)
                asset(cards[min(step,2)].1).frame(maxWidth:.infinity,maxHeight:.infinity).padding(.horizontal,42)
                Text(cards[min(step,2)].2).font(.system(size:21,weight:.bold))
                Text(cards[min(step,2)].3).font(.system(size:13)).foregroundStyle(secondary)
            }.padding(.bottom,14).frame(height:max(100,top-9))
            MechanicalHinge(ivory:light).frame(height:18)
            VStack(spacing:compact ? 7 : 10) {
                HStack(spacing:6) {
                    ForEach(groups,id:\.0) {id,title in
                        Button {selectGroup(id)} label: {Text(id=="controls" ? "操控" : title).font(.system(size:12,weight:.semibold)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth:.infinity).frame(height:34).background(selected==id ? accent : ink.opacity(0.045),in:RoundedRectangle(cornerRadius:12)).foregroundStyle(selected==id ? (light ? Color.white : Color.black) : ink)}.buttonStyle(.plain).accessibilityIdentifier("guide_group_"+id)
                    }
                }
                if detail != nil {detailReader}
                else {
                    VStack(spacing:compact ? 7 : 10) {
                        ForEach(Array(cards.enumerated()),id:\.offset) {i,card in
                            Button {detail=card.0;step=i} label: {
                                surface {
                                    HStack(spacing:12) {
                                        Text("\(i+1)").font(.system(size:19,weight:.semibold)).foregroundStyle(accent).frame(width:29,height:29).background(accent.opacity(0.12),in:Circle())
                                        Rectangle().fill(ink.opacity(0.10)).frame(width:0.5,height:28)
                                        VStack(alignment:.leading,spacing:3) {Text(i==0 && basic ? "压缩完整游戏文件夹" : card.2).font(.system(size:14,weight:.semibold));Text(card.3).font(.system(size:11)).foregroundStyle(secondary).lineLimit(2)}
                                        Spacer(minLength:0)
                                    }.padding(.horizontal,12).frame(maxWidth:.infinity,minHeight:compact ? 48 : 57)
                                }
                            }.buttonStyle(.plain).accessibilityIdentifier("guide_card_"+card.0)
                        }
                    }
                    if selected=="trouble" {
                        Button(action:showLogs) {HStack {Image(systemName:"doc.text.magnifyingglass");Text("诊断日志");Spacer();Image(systemName:"chevron.right")}.font(.system(size:13,weight:.semibold)).padding(12).background(ink.opacity(0.045),in:RoundedRectangle(cornerRadius:12))}.buttonStyle(.plain).accessibilityIdentifier("diagnosticLogs")
                    } else {supportLink}
                    Spacer(minLength:0)
                }
                HStack {
                    Button(detail==nil ? "返回" : "返回指南") {if detail==nil {backToSettings()} else {detail=nil}}.buttonStyle(SatinControlStyle(light:light)).accessibilityIdentifier("guideBack")
                    Spacer()
                    Button(detail==nil && step<2 ? "下一步" : "完成") {if detail != nil || step==2 {close()} else {step+=1}}.buttonStyle(SatinControlStyle(light:light,primary:true)).accessibilityIdentifier("settingsDone")
                }
            }.padding(.horizontal,12).padding(.top,12).padding(.bottom,12).frame(maxWidth:.infinity,maxHeight:.infinity)
        }
    }
    private var supportLink:some View {
        Button {detail="support"} label: {
            surface {HStack {VStack(alignment:.leading,spacing:3) {Text("哪些游戏可以导入？").font(.system(size:14,weight:.semibold));Text("查看支持列表与文件要求").font(.system(size:11)).foregroundStyle(secondary)};Spacer();Image(systemName:"chevron.right").foregroundStyle(secondary)}.padding(.horizontal,14).padding(.vertical,10)}
        }.buttonStyle(.plain).accessibilityIdentifier("guideSupport")
    }
    private var detailReader:some View {
        ScrollViewReader {proxy in
            ScrollView {
                VStack(alignment:.leading,spacing:14) {
                    Color.clear.frame(height:0).id("top")
                    if detail=="support" {ForEach(GameProfile.supported,id:\.id) {game in
                        HStack {Image(systemName:"gamecontroller").foregroundStyle(secondary);VStack(alignment:.leading,spacing:3) {Text(game.title).font(.system(size:14,weight:.semibold));Text(game.fc ? "*.nes（无需改名）":game.executableName).font(.system(size:12,design:.monospaced)).foregroundStyle(secondary).textSelection(.enabled)}}.padding(10).frame(maxWidth:.infinity,alignment:.leading).background(ink.opacity(0.04),in:RoundedRectangle(cornerRadius:10))
                    }}
                    ForEach(Array(topic.sections.enumerated()),id:\.offset) {_,section in
                        VStack(alignment:.leading,spacing:7) {Text(section.0).font(.system(size:15,weight:.semibold));Text(section.1).font(.system(size:13)).lineSpacing(4).textSelection(.enabled)}.frame(maxWidth:.infinity,alignment:.leading)
                    }
                    if detail=="controls" {Button("继续了解画面与声音") {detail="display"}.font(.system(size:13,weight:.semibold))}
                    Button("隐私与开源声明",action:showLicenses).font(.system(size:12,weight:.medium)).padding(.top,4)
                }.padding(10)
            }.onChange(of:detail) {_,_ in proxy.scrollTo("top",anchor:.top)}
        }.frame(maxWidth:.infinity,maxHeight:.infinity).accessibilityIdentifier("guideDetails")
    }
}
private enum GuideArtwork {
    private static let cache=NSCache<NSString,UIImage>()
    static func image(_ name:String)->UIImage? {
        if let image=cache.object(forKey:name as NSString) {return image}
        guard let url=Bundle.main.url(forResource:name+"-v1",withExtension:"png",subdirectory:"Web/art/help"),let image=UIImage(contentsOfFile:url.path) else {return nil}
        cache.setObject(image,forKey:name as NSString);return image
    }
}

private struct RuntimePowerObserver:ViewModifier {
    @Binding var thermal:Int
    @Binding var lowPower:Bool
    func body(content:Content)->some View {
        content.onReceive(NotificationCenter.default.publisher(for:ProcessInfo.thermalStateDidChangeNotification)) {_ in thermal=ProcessInfo.processInfo.thermalState.rawValue}
            .onReceive(NotificationCenter.default.publisher(for:.NSProcessInfoPowerStateDidChange)) {_ in lowPower=ProcessInfo.processInfo.isLowPowerModeEnabled}
    }
}


private struct NukeLogDocument:FileDocument {
    static var readableContentTypes:[UTType] {[.plainText]}
    var text:String
    init(text:String) {self.text=text}
    init(configuration:ReadConfiguration) throws {text=String(decoding:configuration.file.regularFileContents ?? Data(),as:UTF8.self)}
    func fileWrapper(configuration:WriteConfiguration) throws -> FileWrapper {FileWrapper(regularFileWithContents:Data(text.utf8))}
}
private struct NukeLogTextView:UIViewRepresentable {
    let text:String
    func makeUIView(context:Context)->UITextView {
        let view=UITextView();view.isEditable=false;view.isSelectable=true
        view.font=UIFont.monospacedSystemFont(ofSize:12,weight:.regular)
        view.backgroundColor = .clear;view.textColor = .label
        view.textContainerInset=UIEdgeInsets(top:14,left:10,bottom:14,right:10)
        view.accessibilityLabel="日志内容";view.accessibilityIdentifier="diagnosticLogText"
        return view
    }
    func updateUIView(_ view:UITextView,context:Context) {if view.text != text {view.text=text;view.setContentOffset(.zero,animated:false)}}
}
private struct NukeLogViewer:View {
    @ObservedObject private var probes = ActiveDiagnostics.shared
    let games:[GameArchive]
    let selectedGameID:String?
    let light:Bool
    var autoStartGame: GameArchive? = nil
    @State private var didOpen = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    private var dense:Bool {verticalSizeClass == .compact}
    @State private var selection="all"
    @State private var text="正在读取日志…"
    @State private var shareURL:URL?
    @State private var exporting=false
    @State private var busy=false
    @State private var requestID=UUID()
    @State private var exportAfterRefresh=false
    @State private var message:String?
    @AppStorage("portraitUpperFraction",store:.standard) private var split=0.50
    private var chosen:GameArchive? {games.first {$0.id==selection}}
    private var ink:Color {Color(white:light ? 0.13 : 0.93)}
    private var filename:String {"NUKEBOY-日志-"+(selection=="all" ? "全部诊断" : chosen?.profileID ?? "application")}
    private func refresh() {
        busy=true;shareURL=nil;message=nil
        let request=UUID();requestID=request
        let scope=selection
        let game=chosen,title=selection=="all" ? "全部诊断" : game?.profile.title ?? "应用与启动",url=game.map {ArchiveStore.root(for:$0).appendingPathComponent("runtime.log")} ?? RuntimeLogs.appURL
        let version=Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "?"
        let build=Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "?"
        let header="NUKE BOY 诊断日志\n版本：\(version) (\(build))\n系统：\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)\n硬件型号：\(DeviceHardware.identifier)\n范围：\(title)\n导出时间：\(ISO8601DateFormatter().string(from:Date()))\n\n"
        Task {
            let result=await Task.detached(priority:.utility) {header+(scope=="all" ? NukeDiagnostics.allLogs() : RuntimeLogs.read(url))}.value
            guard requestID==request,selection==scope else {return}
            text=result
            do {
                let folder=FileManager.default.temporaryDirectory.appendingPathComponent("NukeLogExports",isDirectory:true).appendingPathComponent(UUID().uuidString,isDirectory:true)
                try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
                let file=folder.appendingPathComponent(filename+".txt")
                try Data(result.utf8).write(to:file,options:.atomic);shareURL=file
            } catch {message="无法准备分享文件："+error.localizedDescription}
            busy=false
            if exportAfterRefresh {exportAfterRefresh=false;exporting=true}
        }
    }
    private var accent:Color {light ? Color(red:0.08,green:0.34,blue:0.25) : Color(white:0.88)}
    private var panel:LinearGradient {LinearGradient(colors:light ? [Color.white.opacity(0.95),Color(white:0.97)] : [Color(white:0.18),Color(white:0.12)],startPoint:.topLeading,endPoint:.bottomTrailing)}
    private var preview:some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                Image(systemName:"text.alignleft").foregroundStyle(accent)
                Text("日志预览").font(.system(size:13,weight:.semibold))
                Spacer()
                Text(selection=="all" ? "全部诊断" : chosen?.profile.title ?? "应用与启动").font(.system(size:11)).foregroundStyle(.secondary).lineLimit(1)
            }.padding(14)
            Rectangle().fill(ink.opacity(0.07)).frame(height:0.5)
            NukeLogTextView(text:selection=="all" && text.count>32000 ? String(text.prefix(32000))+"\n\n【此处为汇总预览，导出文件包含全部日志。】" : text)
                .frame(maxWidth:.infinity,maxHeight:.infinity).accessibilityIdentifier("diagnosticLogText")
        }.background(panel,in:RoundedRectangle(cornerRadius:18))
            .clipShape(RoundedRectangle(cornerRadius:18))
            .overlay(RoundedRectangle(cornerRadius:18).strokeBorder(ink.opacity(0.08),lineWidth:0.6))
            .shadow(color:.black.opacity(light ? 0.04 : 0.15),radius:10,y:4)
    }
    private var controls:some View {
        VStack(alignment:.leading,spacing:dense ? 8 : 14) {
            HStack(spacing:12) {
                Image(systemName:"doc.text.magnifyingglass").font(.system(size:22,weight:.medium)).foregroundStyle(accent).frame(width:dense ? 36 : 46,height:dense ? 36 : 46).background(accent.opacity(0.08),in:RoundedRectangle(cornerRadius:14))
                VStack(alignment:.leading,spacing:4) {Text("诊断日志").font(.system(size:dense ? 20 : 23,weight:.bold));Text("将问题发生前后的记录，一次整理好。").font(.system(size:11)).foregroundStyle(.secondary)}
            }
            Button(probes.running ? probes.status : "运行《三国志11》启动诊断") {
                probes.start(games, selected: autoStartGame)
            }.disabled(probes.running || busy).accessibilityIdentifier("activeStartupDiagnostics")
            if !probes.running && !probes.status.isEmpty { Text(probes.status).font(.caption) }
            if probes.running {
                ActiveProbeSurface(runner:probes).frame(height:110).allowsHitTesting(false)
                Button("停止并保留结果") { probes.cancel() }
            }
            Button {exportAfterRefresh=true;selection="all";refresh()} label: {
                HStack {Image(systemName:"square.and.arrow.up");VStack(alignment:.leading,spacing:3) {Text(probes.running ? "诊断进行中" : "一键导出全部诊断").font(.system(size:14,weight:.semibold));Text("应用 · 所有游戏 · 异常记录").font(.system(size:10)).opacity(0.75)};Spacer();if busy {ProgressView().controlSize(.small)} else {Image(systemName:"arrow.up.right")}}
                    .padding(.vertical,5).frame(maxWidth:.infinity)
            }.buttonStyle(SatinControlStyle(light:light,primary:true)).disabled(busy || probes.running).accessibilityIdentifier("exportAllDiagnostics")
            VStack(alignment:.leading,spacing:8) {
                Text("查看记录").font(.system(size:11,weight:.semibold)).foregroundStyle(.secondary)
                Picker("日志范围",selection:$selection) {
                    Text("全部诊断（推荐）").tag("all")
                    Text("应用与启动").tag("application")
                    ForEach(games) {game in Text(game.profile.title).tag(game.id)}
                }.pickerStyle(.menu).tint(accent).accessibilityIdentifier("diagnosticLogScope")
                HStack(spacing:8) {
                    if let shareURL, !probes.running {ShareLink(item:shareURL) {Label("分享",systemImage:"square.and.arrow.up").frame(maxWidth:.infinity)}.accessibilityIdentifier("shareDiagnosticLog")}
                    Button {exporting=true} label: {Label("保存",systemImage:"folder").frame(maxWidth:.infinity)}.disabled(busy || probes.running).accessibilityIdentifier("saveDiagnosticLog")
                }.font(.system(size:12,weight:.semibold)).buttonStyle(SatinControlStyle(light:light))
            }.padding(dense ? 10 : 14).background(panel,in:RoundedRectangle(cornerRadius:16)).overlay(RoundedRectangle(cornerRadius:16).strokeBorder(ink.opacity(0.06),lineWidth:0.5))
            HStack(alignment:.top,spacing:7) {Image(systemName:"lock.shield");Text("仅保存在本机，不会自动上传。系统异常报告可能稍后补充；导出时包含当前可获取的全部记录。").fixedSize(horizontal:false,vertical:true)}.font(.system(size:10)).foregroundStyle(.secondary)
            HStack {
                Button {refresh()} label: {Label("刷新",systemImage:"arrow.clockwise")}.disabled(busy).accessibilityIdentifier("refreshDiagnosticLog")
                Spacer()
                Button("完成") {dismiss()}.buttonStyle(SatinControlStyle(light:light,primary:true)).accessibilityIdentifier("closeDiagnosticLogs").disabled(probes.running)
            }.font(.system(size:12,weight:.semibold)).tint(accent)
            if let message {Text(message).font(.caption).foregroundStyle(.secondary)}
        }.padding(dense ? 12 : 16).frame(maxWidth:.infinity)
    }
    var body:some View {
        GeometryReader {g in
            if g.size.width<g.size.height {
                VStack(spacing:12) {preview.frame(height:max(120,g.size.height*min(0.6,max(0.25,split))-12));ScrollView {controls}.frame(maxHeight:.infinity)}.padding(12)
            } else {
                HStack(spacing:16) {preview;ScrollView {controls}.frame(width:min(360,max(280,g.size.width*0.38)))}.padding(16)
            }
        }.foregroundStyle(ink).background(LinearGradient(colors:light ? [Color(red:0.975,green:0.97,blue:0.96),Color(white:0.93)] : [Color(white:0.12),Color(white:0.055)],startPoint:.topLeading,endPoint:.bottomTrailing))
            .preferredColorScheme(light ? .light : .dark)
            .onAppear {
                guard !didOpen else { return }
                didOpen = true
                if let autoStartGame, !probes.needsResume {
                    probes.start(games, selected: autoStartGame)
                } else {
                    probes.resume(games)
                }
                #if INTERNAL_DIAGNOSTICS
                if ProcessInfo.processInfo.arguments.contains("--active-probes") && !probes.running {probes.start(games)}
                #endif
                selection="all";refresh()
            }
            .onChange(of:probes.running) { _, active in if !active {refresh()} }
            .onChange(of:selection) {_,_ in refresh()}
            .interactiveDismissDisabled(probes.running)
            .fileExporter(isPresented:$exporting,document:NukeLogDocument(text:text),contentType:.plainText,defaultFilename:filename) {result in
                switch result {case .success:message="日志已保存。";case .failure(let error):message="未能保存："+error.localizedDescription}
            }
    }
}
