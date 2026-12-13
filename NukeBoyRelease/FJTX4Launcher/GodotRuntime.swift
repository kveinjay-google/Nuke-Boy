// NUKE BOY original portions only: GPL-2.0-or-later with FBNeo linking exception (Web/legal/FBNeo-Linking-Exception.txt).
import SwiftUI
import UIKit

/// One native engine instance owns the imported resource tree and its writable saves.
@MainActor final class GodotRuntime {
    static var resident:GodotRuntime?
    let directory:URL
    var controller:UIViewController?
    var monitor:((Double)->Void)?
    private var monitorTask:Task<Void,Never>?
    private var sequence=0
    private var pending:[[String:Any]]=[]
    private var flushTask:Task<Void,Never>?
    init(directory:URL){self.directory=directory}
    func start(game:GameArchive) throws {
        let saves=ArchiveStore.root(for:game).appendingPathComponent("Saves",isDirectory:true)
        try FileManager.default.createDirectory(at:saves,withIntermediateDirectories:true)
        NukeGodot.setSaveDirectory(saves.path)
        var options:[String:Any]=["mode":game.profileID=="m3k41hd" ? "balance41" : "original", "profile":game.profileID=="m3k41hd" ? "nuke-balance41" : "original", "name":game.profileID=="m3k41hd" ? "富甲天下4.1高清版" : "富甲天下四高清版"]
        let preferences=ArchiveStore.preferences(for:game)
        options["volume"]=(preferences.object(forKey:"gameVolume") as? NSNumber)?.doubleValue ?? 1.0
        options["muted"]=preferences.bool(forKey:"gameMuted")
        try JSONSerialization.data(withJSONObject:options).write(to:directory.appendingPathComponent("nuke-launch.json"),options:.atomic)
        try? FileManager.default.removeItem(at:directory.appendingPathComponent("nuke-status.json"))
        if controller != nil {
            send(["type":"begin"])
            NukeGodot.setSuspended(false)
            return
        }
        guard let script=Bundle.main.url(forResource:"nuke-godot",withExtension:"gd",subdirectory:"Web") else {throw LauncherError.message("Godot 启动脚本缺失。")}
        try? FileManager.default.removeItem(at:directory.appendingPathComponent("nuke-status.json"))
        try? FileManager.default.removeItem(at:directory.appendingPathComponent("nuke-input.json"))
        controller=try NukeGodot.start(at:directory.path,script:script.path,quiet:ProcessInfo.processInfo.arguments.contains("--quiet-test"))
        guard controller != nil else {throw LauncherError.message("Godot 初始化失败。")}
        Self.resident=self
    }
    func captureFrame() async throws -> UIImage {
        let file=directory.appendingPathComponent("nuke-screenshot.png")
        try? FileManager.default.removeItem(at:file)
        send(["type":"screenshot"])
        for _ in 0..<60 {
            try await Task.sleep(nanoseconds:50_000_000)
            guard controller != nil else {break}
            if let image=UIImage(contentsOfFile:file.path) {return image}
        }
        throw LauncherError.message("原生游戏截图尚未准备好。")
    }
    func waitUntilReady() async throws {
        let file=directory.appendingPathComponent("nuke-status.json")
        for _ in 0..<300 {
            try Task.checkCancellation()
            if let data=try? Data(contentsOf:file),let state=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any] {
                if let error=state["launch_error"] as? String,!error.isEmpty {throw LauncherError.message("游戏模式加载失败：\(error)")}
                guard (state["frames"] as? Int ?? 0)>0,state["ended"] as? Bool == false,!(state["scene"] as? String ?? "").isEmpty else {try await Task.sleep(nanoseconds:100_000_000);continue}
                monitorTask=Task { @MainActor [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(nanoseconds:1_000_000_000)
                        guard let self,self.controller != nil else{return}
                        if let data=try? Data(contentsOf:file),let state=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any] {self.monitor?(state["fps"] as? Double ?? 0)}
                    }
                }
                return
            }
            try await Task.sleep(nanoseconds:100_000_000)
        }
        let statusText=(try? String(contentsOf:file,encoding:.utf8)) ?? "<missing or unreadable>"
        let attached=controller?.viewIfLoaded?.window != nil
        NSLog("[godot-ready-timeout] path=%@ attached=%@ state=%ld status=%@",file.path,String(attached),UIApplication.shared.applicationState.rawValue,String(statusText.prefix(2048)))
        throw LauncherError.message("Godot 未能完成画面初始化，请导出诊断日志。")
    }
    func send(_ event:[String:Any]) {
        sequence+=1
        var queued=event;queued["id"]=sequence
        pending.append(queued)
        if pending.count>256 {pending.removeFirst(pending.count-256)}
        guard flushTask==nil else{return}
        flushTask=Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds:16_000_000)
            guard let self,!Task.isCancelled else{return}
            let value:[String:Any]=["sequence":self.sequence,"events":self.pending]
            if let data=try? JSONSerialization.data(withJSONObject:value) {try? data.write(to:self.directory.appendingPathComponent("nuke-input.json"),options:.atomic)}
            self.flushTask=nil
        }
    }
    func stop() async {
        monitorTask?.cancel();monitorTask=nil
        send(["type":"end"])
        // Wait for the engine to release the scene before pausing its display link.
        let status=directory.appendingPathComponent("nuke-status.json")
        for _ in 0..<30 {
            try? await Task.sleep(nanoseconds:50_000_000)
            if let data=try? Data(contentsOf:status),let state=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any],state["ended"] as? Bool == true {break}
        }
        flushTask?.cancel();flushTask=nil
        NukeGodot.stop()
    }

    nonisolated static func prepare(_ game:GameArchive,progress:@escaping @Sendable (Double,String)->Void={_,_ in})throws->URL {
        progress(0.08,"检查原生游戏资源")
        let base=ArchiveStore.root(for:game),package=ArchiveStore.nativePackageRoot(for:game),destination=package.appendingPathComponent("Godot",isDirectory:true)
        // Both entries share a package, but legacy saves belong to the original entry.
        // The enhanced entry may be opened first after the upgrade.
        let legacyOwner=ArchiveStore.libraryURL.appendingPathComponent(game.packageID ?? game.id,isDirectory:true)
        let owners=legacyOwner == base ? [base] : [legacyOwner,base]
        try FileManager.default.createDirectory(at:package,withIntermediateDirectories:true)
        for owner in owners {
            let old=owner.appendingPathComponent("Godot",isDirectory:true)
            let oldSaves=old.appendingPathComponent("Saves",isDirectory:true)
            let saves=owner.appendingPathComponent("Saves",isDirectory:true)
            if FileManager.default.fileExists(atPath:oldSaves.path) {
                if FileManager.default.fileExists(atPath:saves.path) {
                    // Retain both sets if an interrupted migration already created saves.
                    try FileManager.default.moveItem(at:oldSaves,to:saves.appendingPathComponent("Recovered-\(UUID().uuidString)",isDirectory:true))
                } else {try FileManager.default.moveItem(at:oldSaves,to:saves)}
            }
            if old != destination,FileManager.default.fileExists(atPath:old.path),!FileManager.default.fileExists(atPath:destination.path) {try FileManager.default.moveItem(at:old,to:destination)}
        }
        // Preserve any leftover legacy content if a shared cache already exists.
        // An old cache may contain user-added mods; it is not disposable scratch.
        try ensureModeProfile(destination)
        if FileManager.default.fileExists(atPath:destination.appendingPathComponent(".complete-v2").path){progress(0.72,"已读取缓存资源");return destination}
        if FileManager.default.fileExists(atPath:destination.appendingPathComponent(".complete-v1").path),
           ["game.pck","extracted/data/db.json"].allSatisfy({FileManager.default.fileExists(atPath:destination.appendingPathComponent($0).path)}),
           ["official-balance41","official-characters","skill-wangzuo","events-xunyu","events-zhouyu","official-enhanced","rule-extended-field","rule-dice-choice","rule-duel-simultaneous","rule-arrow-halved","rule-hire-pricing","rule-tavern-refresh"].allSatisfy({FileManager.default.fileExists(atPath:destination.appendingPathComponent("content/mods/\($0)/manifest.json").path)}) {
            try Data("4.7.2".utf8).write(to:destination.appendingPathComponent(".complete-v2"))
            return destination
        }
        let staging=package.appendingPathComponent(".godot-\(UUID().uuidString)",isDirectory:true)
        try FileManager.default.createDirectory(at:staging,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:staging)}
        let zip=try GameZIP(base.appendingPathComponent("game.zip"))
        let prefix=game.executable.split(separator:"/").dropLast().joined(separator:"/")
        let directoryPrefix=prefix.isEmpty ? "" : prefix+"/"
        guard let executable=zip.entries.first(where:{$0.name==game.executable}) else {throw LauncherError.message("找不到 Godot 游戏主程序。")}
        let binary=try zip.data(executable,maximumBytes:256*1024*1024)
        func word(_ p:Int)->UInt32 {binary[p..<p+4].enumerated().reduce(0){$0 | UInt32($1.element)<<($1.offset*8)}}
        guard binary.count>=12,word(binary.count-4)==0x43504447 else {throw LauncherError.message("游戏不含可读取的 Godot 资源包。")}
        let size=UInt64(word(binary.count-12)) | UInt64(word(binary.count-8))<<32
        guard size>32,size<=UInt64(binary.count-12) else {throw LauncherError.message("Godot 资源包长度无效。")}
        let start=binary.count-12-Int(size)
        guard word(start)==0x43504447,word(start+8)==4,word(start+12)==7,word(start+16)==2 else {throw LauncherError.message("此游戏需要不同版本的 Godot 引擎，目前支持 4.7.2。")}
        try binary.subdata(in:start..<binary.count-12).write(to:staging.appendingPathComponent("game.pck"))
        let totalBytes=max(1,zip.entries.filter{entry in entry.name.hasPrefix(directoryPrefix) && ["extracted/","content/","mods/"].contains(where:String(entry.name.dropFirst(directoryPrefix.count)).hasPrefix)}.reduce(0.0){$0+Double($1.size)})
        var copiedBytes=0.0,lastPercent = -1
        progress(0.12,"解压游戏资源")
        for entry in zip.entries where entry.name.hasPrefix(directoryPrefix) {
            let relative=String(entry.name.dropFirst(directoryPrefix.count))
            guard ["extracted/","content/","mods/"].contains(where:relative.hasPrefix) else {continue}
            let file=staging.appendingPathComponent(relative).standardizedFileURL
            guard file.path.hasPrefix(staging.path+"/") else {throw LauncherError.message("无效的游戏资源路径。")}
            if relative.hasSuffix("/"){try FileManager.default.createDirectory(at:file,withIntermediateDirectories:true);continue}
            try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true)
            FileManager.default.createFile(atPath:file.path,contents:nil)
            let h=try FileHandle(forWritingTo:file)
            do {try zip.stream(entry){chunk in
                try h.write(contentsOf:chunk);copiedBytes+=Double(chunk.count)
                let fraction=min(0.68,0.12+0.56*copiedBytes/totalBytes),percent=Int(fraction*100)
                if percent != lastPercent {lastPercent=percent;progress(fraction,"解压游戏资源")}
            };try h.close()} catch {try? h.close();throw error}
        }
        guard FileManager.default.fileExists(atPath:staging.appendingPathComponent("extracted").path) else {throw LauncherError.message("缺少 extracted 原版游戏素材，请导入完整 ZIP。")}
        progress(0.70,"配置游戏版本与内容模块")
        try ensureModeProfile(staging)
        try Data("4.7.2".utf8).write(to:staging.appendingPathComponent(".complete-v2"))
        if FileManager.default.fileExists(atPath:destination.path) {
            // Fill gaps in old extractions; preserve any additional imported content.
            for child in try FileManager.default.contentsOfDirectory(at:staging,includingPropertiesForKeys:nil) where child.lastPathComponent != ".complete-v2" {
                try mergeMissingResources(child,into:destination.appendingPathComponent(child.lastPathComponent))
            }
            try ensureModeProfile(destination)
            try Data("4.7.2".utf8).write(to:destination.appendingPathComponent(".complete-v2"))
            return destination
        }
        try FileManager.default.moveItem(at:staging,to:destination)
        return destination
    }
    nonisolated private static func mergeMissingResources(_ source:URL,into target:URL)throws {
        var isDirectory:ObjCBool=false
        if !FileManager.default.fileExists(atPath:target.path,isDirectory:&isDirectory) {
            try FileManager.default.moveItem(at:source,to:target)
        } else if isDirectory.boolValue,(try source.resourceValues(forKeys:[.isDirectoryKey])).isDirectory == true {
            for child in try FileManager.default.contentsOfDirectory(at:source,includingPropertiesForKeys:nil) {
                try mergeMissingResources(child,into:target.appendingPathComponent(child.lastPathComponent))
            }
        }
    }
    nonisolated private static func ensureModeProfile(_ directory:URL)throws {
        guard FileManager.default.fileExists(atPath:directory.path) else{return}
        let folder=directory.appendingPathComponent("content/profiles",isDirectory:true)
        try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
        // The launcher's official balance41 selection includes characters and events too.
        // Never inherit mods/play-modes.json's active mode (this distribution selects m35).
        let enabled=["official-balance41","official-characters","skill-wangzuo","events-xunyu","events-zhouyu","official-enhanced","rule-extended-field","rule-dice-choice","rule-duel-simultaneous","rule-arrow-halved","rule-hire-pricing","rule-tavern-refresh"]
        try JSONSerialization.data(withJSONObject:["enabled":enabled]).write(to:folder.appendingPathComponent("nuke-balance41.json"),options:.atomic)
    }
}
final class NativeGodotHostController:UIViewController {
    let engine:UIViewController?
    init(engine:UIViewController?){self.engine=engine;super.init(nibName:nil,bundle:nil)}
    required init?(coder:NSCoder){fatalError("init(coder:) has not been implemented")}
    override func viewDidLoad(){
        super.viewDidLoad();view.backgroundColor = .black;view.clipsToBounds=true
        if let engine {if engine.parent != nil {engine.willMove(toParent:nil);engine.view.removeFromSuperview();engine.removeFromParent()};addChild(engine);engine.view.frame=view.bounds;engine.view.autoresizingMask=[.flexibleWidth,.flexibleHeight];engine.view.clipsToBounds=true;view.addSubview(engine.view);engine.didMove(toParent:self)}
    }
    override func viewDidLayoutSubviews(){super.viewDidLayoutSubviews();engine?.view.frame=view.bounds}
}
struct NativeGodotView:UIViewControllerRepresentable {
    @ObservedObject var model:LauncherModel
    let preferences:RuntimePreferences
    final class Coordinator {var last:RuntimePreferences?}
    func makeCoordinator()->Coordinator {Coordinator()}
    func makeUIViewController(context:Context)->UIViewController {NativeGodotHostController(engine:model.nativeRuntime?.controller)}
    func updateUIViewController(_ controller:UIViewController,context:Context){
        if context.coordinator.last != preferences {context.coordinator.last=preferences;model.nativeRuntime?.send(["type":"preferences","volume":preferences.volume,"muted":preferences.muted,"powerMode":preferences.powerMode,"aspect":preferences.aspect,"resolution":preferences.resolution])}
    }
}
