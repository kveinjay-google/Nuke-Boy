// NUKE BOY original portions only: GPL-2.0-or-later with FBNeo linking exception (Web/legal/FBNeo-Linking-Exception.txt).
import SwiftUI
import AVFAudio
import CryptoKit

private struct BoardSave:Codable {
    let version:Int
    let archive:String
    let data:Data
    let digest:Data
}

@MainActor final class ArcadeRuntime:NSObject {
    private var board:OpaquePointer?
    private var workDir:URL?
    private var fbOpen=false
    // Capture edges between display callbacks. Each action advances independently
    // on emulated frames, including catch-up frames on a slow display.
    private struct ActionLatch {
        var held=false, active=false
        var presses=0, extraFrame=false
        mutating func set(_ down:Bool) {
            if down && !held {presses=min(presses+1,8)}
            held=down
        }
        mutating func sample()->Bool {
            if extraFrame {extraFrame=false;return true}
            if active && (presses>0 || !held) {active=false;return false}
            if !active && presses>0 {presses-=1;active=true;extraFrame=true}
            return active
        }
    }
    private var actions=[ActionLatch](repeating:ActionLatch(),count:10)
    private func sampleActions()->UInt32 {
        var pad:UInt32=0
        for bit in [0,1,8,9] where actions[bit].sample() {pad |= 1<<bit}
        return pad
    }
    private var hz=60.0
    private var size:Int {fbOpen ? nf_size():nb_state_size()}
    private let game:GameArchive
    private let engine=AVAudioEngine()
    private let player=AVAudioPlayerNode()
    private var format=AVAudioFormat(standardFormatWithSampleRate:48000,channels:1)!
    private var pixels=[UInt32](repeating:0,count:512*256)
    private var samples=[Float](repeating:0,count:2048)
    private var link:CADisplayLink?
    private var last=0.0, pending=0.0
    private var frames=0, queued=0, generation=0
    private var stick:UInt32=0, keys:UInt32=0
    private var coin=0,start=0
    private var saveURL:URL {ArchiveStore.root(for:game).appendingPathComponent("saves.json")}
    private let quiet=ProcessInfo.processInfo.arguments.contains("--quiet-test")
    let view=UIImageView()
    var onError:((String)->Void)?
    var fps:((Double)->Void)?
    private var fpsTime=0.0, fpsCount=0
    private var stopped=false
    init(game:GameArchive)throws {
        self.game=game
        let zip=try GameZIP(ArchiveStore.root(for:game).appendingPathComponent("game.zip"))
        super.init()
        if game.profileID=="pacman" {
            let bytes=try ArchiveStore.arcadeData(zip)
            board=bytes.withUnsafeBytes{nb_create($0.bindMemory(to:UInt8.self).baseAddress,bytes.count)}
            guard board != nil else {throw LauncherError.message("街机主板初始化失败")}
        } else {
            #if NUKE_FB
            try ArchiveStore.verifyBoard(zip,id:game.profileID)
            let fm=FileManager.default
            // FBNeo has 260-byte paths. Leave headroom for its configuration filenames.
            let root=fm.temporaryDirectory.appendingPathComponent("nb"+UUID().uuidString.prefix(8))
            guard root.path.utf8.count<208 else {throw LauncherError.message("街机临时目录路径过长。")}
            try fm.createDirectory(at:root,withIntermediateDirectories:false)
            workDir=root
            let path=root.appendingPathComponent(game.profile.executableName)
            // Create local aliases with the canonical short names used by libretro.
            func alias(_ original:URL,_ destination:URL)throws {
                try fm.linkItem(at:original,to:destination)
            }
            if game.profileID=="wofa" {
                try alias(ArchiveStore.wofParent(),root.appendingPathComponent("wof.zip"))
            }
            if game.profileID=="mslug" {
                guard fm.fileExists(atPath:ArchiveStore.neoBIOS.path) else {throw LauncherError.message("请在游戏管理中导入自备的 neogeo.zip BIOS，再启动合金弹头。")}
                try alias(ArchiveStore.neoBIOS,root.appendingPathComponent("neogeo.zip"))
            }
            try alias(zip.url,path)
            var launch=path
            let patches=ArchiveStore.root(for:game).appendingPathComponent("wofa")
            if game.profileID=="wofa",fm.fileExists(atPath:patches.path) {
                let local=root.appendingPathComponent("wofa")
                try fm.createDirectory(at:local,withIntermediateDirectories:false)
                for (file,bytes) in try ArchiveStore.translation(patches) {
                    try bytes.write(to:local.appendingPathComponent(file))
                }
                launch=local.appendingPathComponent("wofa.dat")
            }
            guard nf_open(launch.path) else {throw LauncherError.message("FBNeo 无法载入 "+game.profile.executableName+"，请检查母版和 BIOS。")}
            fbOpen=true
            hz=nf_fps()
            guard hz>40,hz<75,nf_rate()>8000,nf_rate()<96000,let pcm=AVAudioFormat(standardFormatWithSampleRate:nf_rate(),channels:1) else {throw LauncherError.message("街机音画参数异常")}
            format=pcm
            #else
            throw LauncherError.message("此构建不含 FBNeo。")
            #endif
        }
        view.layer.magnificationFilter = .nearest
        view.clipsToBounds=true
        if !quiet {engine.attach(player);engine.connect(player,to:engine.mainMixerNode,format:format)}
    }
    func run()throws {
        if FileManager.default.fileExists(atPath:saveURL.path) {
            let state=try JSONDecoder().decode(BoardSave.self,from:Data(contentsOf:saveURL))
            guard state.version==1,state.archive==game.id,state.data.count==size,Data(SHA256.hash(data:state.data))==state.digest else {throw LauncherError.message("街机存档版本或校验不符，原存档已保留。")}
            if fbOpen {
                guard state.data.withUnsafeBytes({nf_load($0.baseAddress,$0.count)}) else {throw LauncherError.message("FBNeo 存档加载失败。")}
            } else {state.data.withUnsafeBytes {nb_load(board,$0.baseAddress)}}
        }
        let timer=CADisplayLink(target:self,selector:#selector(update(_:)))
        timer.preferredFramesPerSecond=60
        timer.add(to:.main,forMode:.common)
        link=timer
        pause(false)
    }
    func configure(_ prefs:RuntimePreferences) {
        view.contentMode=fbOpen || prefs.aspect=="screen" ? .scaleToFill:.scaleAspectFit
        player.volume=prefs.muted ? 0:Float(prefs.volume)
    }
    func pause(_ paused:Bool) {
        guard !stopped else{return}
        link?.isPaused=paused
        last=0;fpsTime=0;fpsCount=0;pending=0
        if paused {
            clear();save();generation+=1;queued=0
            if !quiet {player.stop();engine.pause()}
        } else if !quiet && !engine.isRunning {
            do {try engine.start();player.play()} catch {onError?("街机音频启动失败："+error.localizedDescription)}
        }
    }
    func save() {
        guard !stopped,frames>0 else{return}
        let length=size
        guard length>0,length<32*1024*1024 else {onError?("街机存档大小异常");return}
        var data=Data(count:length)
        if fbOpen {
            guard data.withUnsafeMutableBytes({nf_save($0.baseAddress,length)}) else {onError?("街机存档失败");return}
        } else {data.withUnsafeMutableBytes {nb_save(board,$0.baseAddress)}}
        let state=BoardSave(version:1,archive:game.id,data:data,digest:Data(SHA256.hash(data:data)))
        do {try JSONEncoder().encode(state).write(to:saveURL,options:.atomic)}
        catch {onError?("街机存档失败："+error.localizedDescription)}
    }
    func stop() {
        pause(true);link?.invalidate();link=nil;stopped=true;if fbOpen {nf_close();fbOpen=false}
    }
    deinit {
        if fbOpen {nf_close()}
        nb_free(board)
        if let workDir {try? FileManager.default.removeItem(at:workDir)}
    }
    func clear(){stick=0;keys=0;actions=Array(repeating:ActionLatch(),count:10);coin=0;start=0}
    func move(_ v:CGSize) {
        if fbOpen {
            stick=(v.width < -0.32 ? 2:v.width>0.32 ? 4:0)
            stick |= (v.height < -0.32 ? 1:v.height>0.32 ? 8:0)
            return
        }
        if max(abs(v.width),abs(v.height))<0.28 {stick=0}
        else if abs(v.width)>abs(v.height) {stick=v.width<0 ? 2:4}
        else {stick=v.height<0 ? 1:8}
    }
    func key(_ code:Int,_ down:Bool) {
        if let name=[90:"A",88:"B",67:"C",86:"D"][code] {button(name,down);return}
        if code==53 || code==49 || code==13 {if down {pulse(code==53 ? "投币":"开始")};return}
        guard let mask=([38:1,37:2,39:4,40:8] as [Int:UInt32])[code] else{return}
        if down {keys |= mask} else {keys &= ~mask}
    }
    func button(_ name:String,_ down:Bool) {
        guard let bit=([ "A":0,"B":8,"C":1,"D":9] as [String:Int])[name] else {if down {pulse(name)};return}
        actions[bit].set(down)
    }
    func pulse(_ name:String) {
        if name=="投币" {coin=5}
        if name=="开始" {start=5}
    }
    @objc private func update(_ timer:CADisplayLink) {
        pending += last==0 ? 1:min(3,max(0,(timer.timestamp-last)*hz))
        last=timer.timestamp
        guard pending>=0.999 else{return}
        while pending>=0.999 {
            pending-=1
            var mask=stick==0 ? keys:stick
            if coin>0 {mask|=32;coin-=1}
            if start>0 {mask|=64;start-=1}
            var pad=sampleActions()
            for (source,dest) in [(0,4),(1,6),(2,7),(3,5),(5,2),(6,3)] where mask & (1<<source) != 0 {pad |= 1<<dest}
            let count=fbOpen ? nf_frame(pad,&pixels,&samples):nb_frame(board,mask,&pixels,&samples)
            if count>0,engine.isRunning,queued<4,let buf=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:AVAudioFrameCount(count)) {
                buf.frameLength=buf.frameCapacity
                samples.withUnsafeBufferPointer {buf.floatChannelData![0].update(from:$0.baseAddress!,count:Int(count))}
                queued+=1
                let epoch=generation
                player.scheduleBuffer(buf) {[weak self] in
                    Task { @MainActor in if let self,self.generation==epoch {self.queued-=1} }
                }
            }
            frames+=1;fpsCount+=1
            if frames%900==0 {save()}
        }
        if fpsTime==0 {fpsTime=last}
        if last-fpsTime>=1 {fps?(Double(fpsCount)/(last-fpsTime));fpsTime=last;fpsCount=0}
        let w=fbOpen ? Int(nf_width()):224,h=fbOpen ? Int(nf_height()):288
        guard w>0,h>0 else{return}
        let data=pixels.withUnsafeBytes {Data($0.prefix(w*h*4))}
        if let provider=CGDataProvider(data:data as CFData),let frame=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:32,bytesPerRow:w*4,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.noneSkipLast.rawValue),provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) {
            view.image=UIImage(cgImage:frame)
        }
    }
}

struct ArcadeScreen:UIViewRepresentable {
    let runtime:ArcadeRuntime
    let prefs:RuntimePreferences
    func makeUIView(context:Context)->UIImageView {runtime.view}
    func updateUIView(_ uiView:UIImageView,context:Context){runtime.configure(prefs)}
}
