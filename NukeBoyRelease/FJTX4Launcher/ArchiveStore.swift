// NUKE BOY original portions only: GPL-2.0-or-later with FBNeo linking exception (Web/legal/FBNeo-Linking-Exception.txt).
import Foundation
import CoreFoundation
import CryptoKit
import zlib

enum GamePlatform:String {
    case pc="PC", fc="FC", gba="GBA", arcade="街机", other="其他"
    var symbol:String {
        switch self {case .pc:return "desktopcomputer";case .gba:return "gamecontroller";case .fc:return "gamecontroller.fill";case .arcade:return "arcade.stick";case .other:return "square.stack.3d.up"}
    }
}

struct GameProfile: Codable, Equatable {
    let id: String
    let title: String
    let executableName: String
    let width: Int
    let height: Int
    let musicMode: String
    let primaryAction: String
    let readyReference: String
    let storedResources: Bool
    var platform:GamePlatform {
        switch id {
        case "pacman","mslug","wof","wofa","dino","dynwar":return .arcade
        case "gba":return .gba
        case "fc":return .fc
        case "m3k41hd","m3k4196","fjtx4","rich4","san11pk","san9pk","mm7":return .pc
        default:return .other
        }
    }
    var arcade:Bool {platform == .arcade}
    var gba:Bool {platform == .gba}
    var fc:Bool {platform == .fc}
    var nativeGodot:Bool {["m3k4196","m3k41hd"].contains(id)}
    #if NUKE_FB
    static let extraBoards:[GameProfile]=[
        GameProfile(id:"mslug",title:"合金弹头",executableName:"mslug.zip",width:320,height:224,musicMode:"arcade",primaryAction:"arcade",readyReference:"",storedResources:false),
        GameProfile(id:"dino",title:"恐龙快打",executableName:"dino.zip",width:384,height:224,musicMode:"arcade",primaryAction:"arcade",readyReference:"",storedResources:false),
        GameProfile(id:"dynwar",title:"吞食天地",executableName:"dynwar.zip",width:384,height:224,musicMode:"arcade",primaryAction:"arcade",readyReference:"",storedResources:false),
        GameProfile(id:"wofa",title:"吞食天地 II · 赤壁之战（亚洲版）",executableName:"wofa.zip",width:384,height:224,musicMode:"arcade",primaryAction:"arcade",readyReference:"",storedResources:false),
        GameProfile(id:"wof",title:"吞食天地 II · 赤壁之战",executableName:"wof.zip",width:384,height:224,musicMode:"arcade",primaryAction:"arcade",readyReference:"",storedResources:false)
    ]
    #else
    static let extraBoards:[GameProfile]=[]
    #endif
    static let supported: [GameProfile] = extraBoards + [

        GameProfile(id:"pacman",title:"吃豆人",executableName:"pacman.zip",width:224,height:288,musicMode:"arcade",primaryAction:"arcade",readyReference:"",storedResources:false),
        GameProfile(id:"gba",title:"Game Boy Advance",executableName:"game.gba",width:240,height:160,musicMode:"gba",primaryAction:"gba",readyReference:"",storedResources:false),
        GameProfile(id:"fc",title:"FC / NES",executableName:"game.nes",width:256,height:240,musicMode:"fc",primaryAction:"fc",readyReference:"",storedResources:false),
        GameProfile(id:"m3k41hd",title:"富甲天下4.1高清版",executableName:"m3k4launcher-0.13.39-portable.exe",width:1280,height:720,musicMode:"native",primaryAction:"click",readyReference:"",storedResources:false),
        GameProfile(id:"m3k4196",title:"富甲天下四高清版",executableName:"m3k4.1.196.exe",width:1280,height:720,musicMode:"native",primaryAction:"click",readyReference:"",storedResources:false),
        GameProfile(id:"fjtx4",title:"富甲天下4",executableName:"m3k4.exe",width:800,height:600,musicMode:"guest",primaryAction:"portrait",readyReference:"fjtx4-ready-reference.json",storedResources:false),
        GameProfile(id:"rich4",title:"大富翁4",executableName:"rich4.exe",width:640,height:480,musicMode:"midi-cache",primaryAction:"click",readyReference:"rich4-ready-reference.json",storedResources:true),
        GameProfile(id:"san11pk",title:"三国志11威力加强版",executableName:"san11pk.exe",width:1024,height:768,musicMode:"guest",primaryAction:"click",readyReference:"san11-ready-reference.json",storedResources:true),
        GameProfile(id:"san9pk",title:"三国志9威力加强版",executableName:"san9pk.exe",width:1024,height:768,musicMode:"wma-cache",primaryAction:"click",readyReference:"san9-ready-reference.json",storedResources:true),
        GameProfile(id:"mm7",title:"魔法门7",executableName:"mm7.exe",width:640,height:480,musicMode:"guest",primaryAction:"rpg",readyReference:"mm7-ready-reference.json",storedResources:true)
    ]
}
struct GameArchive: Codable, Identifiable {
    let id: String
    let profileID: String
    let name: String
    let bytes: Int64
    let entries: Int
    let executable: String
    let importedAt: Date
    let packageID:String?
    init(id:String,profileID:String,name:String,bytes:Int64,entries:Int,executable:String,importedAt:Date,packageID:String?=nil) {
        self.id=id;self.profileID=profileID;self.name=name;self.bytes=bytes;self.entries=entries;self.executable=executable;self.importedAt=importedAt;self.packageID=packageID
    }
    var profile: GameProfile {
        let base=GameProfile.supported.first { $0.id == profileID }!
        guard base.fc || base.gba else {return base}
        return GameProfile(id:base.id,title:(name as NSString).deletingPathExtension,executableName:base.executableName,width:base.width,height:base.height,musicMode:base.musicMode,primaryAction:base.primaryAction,readyReference:base.readyReference,storedResources:base.storedResources)
    }
}
enum LauncherError: LocalizedError {
    case message(String)
    var errorDescription: String? {if case .message(let s)=self {return s};return nil}
}
struct GameZIPEntry {
    let name:String
    let method:UInt16
    let modTime:UInt16
    let modDate:UInt16
    let crc:UInt32
    let size:UInt32
    let compressedSize:UInt32
    let offset:UInt32
}
struct GameZIP {
    let url:URL
    let bytes:Int64
    let entries:[GameZIPEntry]
    init(_ url:URL) throws {
        self.url=url
        let h=try FileHandle(forReadingFrom:url);defer {try? h.close()}
        let size=try h.seekToEnd();bytes=Int64(size)
        guard size>=22 else {throw LauncherError.message("文件不是有效的 ZIP。")}
        let length=Int(min(size,65557));try h.seek(toOffset:size-UInt64(length));let tail=try h.read(upToCount:length) ?? Data()
        func u16(_ d:Data,_ o:Int)->UInt16 {UInt16(d[o])|UInt16(d[o+1])<<8}
        func u32(_ d:Data,_ o:Int)->UInt32 {UInt32(u16(d,o))|UInt32(u16(d,o+2))<<16}
        guard let e=stride(from:tail.count-22,through:0,by:-1).first(where:{u32(tail,$0)==0x06054b50 && $0+22+Int(u16(tail,$0+20))==tail.count}) else {throw LauncherError.message("ZIP 目录缺失，文件可能未下载完整。")}
        let count=Int(u16(tail,e+10)),directorySize=UInt64(u32(tail,e+12)),offset=UInt64(u32(tail,e+16))
        guard u16(tail,e+4)==0,u16(tail,e+6)==0,count<65535,directorySize<32*1024*1024,offset+directorySize<=size else {throw LauncherError.message("暂不支持 ZIP64 或分卷 ZIP。")}
        try h.seek(toOffset:offset);let directory=try h.read(upToCount:Int(directorySize)) ?? Data()
        var cursor=0,found:[GameZIPEntry]=[],names=Set<String>()
        for _ in 0..<count {
            guard cursor+46<=directory.count,u32(directory,cursor)==0x02014b50 else {throw LauncherError.message("ZIP 目录损坏。")}
            let n=Int(u16(directory,cursor+28)),extra=Int(u16(directory,cursor+30)),comment=Int(u16(directory,cursor+32))
            guard cursor+46+n+extra+comment<=directory.count else {throw LauncherError.message("ZIP 目录损坏。")}
            let nameData=directory.subdata(in:cursor+46..<cursor+46+n)
            let legacyEncoding=String.Encoding(rawValue:CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue)))
            guard let raw=String(data:nameData,encoding:.utf8) ?? (u16(directory,cursor+8)&0x0800 == 0 ? String(data:nameData,encoding:legacyEncoding):nil) else {throw LauncherError.message("ZIP 文件名编码无效，请使用 UTF-8 重新压缩。")}
            let name=raw.replacingOccurrences(of:"\\",with:"/")
            guard !name.isEmpty,!name.hasPrefix("/"),!name.contains(":"),!name.contains("\0"),!name.split(separator:"/").contains(".."),u16(directory,cursor+8)&1==0 else {throw LauncherError.message("ZIP 路径无效或文件已加密。")}
            guard names.insert(name.lowercased()).inserted else {throw LauncherError.message("ZIP 包含重复文件名。")}
            let method=u16(directory,cursor+10),uncompressed=u32(directory,cursor+24),compressed=u32(directory,cursor+20),local=u32(directory,cursor+42)
            guard method==0||method==8,uncompressed<UInt32.max,compressed<UInt32.max,UInt64(local)+30+UInt64(compressed)<=size else {throw LauncherError.message("ZIP 压缩格式不受支持或文件损坏。")}
            found.append(GameZIPEntry(name:name,method:method,modTime:u16(directory,cursor+12),modDate:u16(directory,cursor+14),crc:u32(directory,cursor+16),size:uncompressed,compressedSize:compressed,offset:local));cursor+=46+n+extra+comment
        }
        entries=found
    }
    func stream(_ entry:GameZIPEntry,receive:(Data)throws->Void) throws {
        let h=try FileHandle(forReadingFrom:url);defer {try? h.close()}
        try h.seek(toOffset:UInt64(entry.offset));let header=try h.read(upToCount:30) ?? Data()
        guard header.count==30,header[0...3]==Data([0x50,0x4b,0x03,0x04])[0...3] else {throw LauncherError.message("ZIP 本地文件头损坏。")}
        let nameLength=Int(header[26])|Int(header[27])<<8,extraLength=Int(header[28])|Int(header[29])<<8
        try h.seek(toOffset:UInt64(entry.offset)+30+UInt64(nameLength+extraLength))
        var remaining=Int(entry.compressedSize),written=0,crc:uLong=0
        func emit(_ data:Data) throws {written+=data.count;guard written<=Int(entry.size) else {throw LauncherError.message("ZIP 解压长度异常。")};crc=data.withUnsafeBytes {crc32(crc,$0.bindMemory(to:Bytef.self).baseAddress,uInt(data.count))};try receive(data)}
        if entry.method==0 {
            while remaining>0 {let data=try h.read(upToCount:min(262144,remaining)) ?? Data();guard !data.isEmpty else {throw LauncherError.message("ZIP 内容不完整。")};remaining-=data.count;try emit(data)}
        } else {
            var state=z_stream();guard inflateInit2_(&state,-MAX_WBITS,ZLIB_VERSION,Int32(MemoryLayout<z_stream>.size))==Z_OK else {throw LauncherError.message("无法初始化解压器。")};defer {inflateEnd(&state)}
            var ended=false;let capacity=262144;var buffer=[UInt8](repeating:0,count:capacity)
            while remaining>0 {
                let data=try h.read(upToCount:min(capacity,remaining)) ?? Data();guard !data.isEmpty else {throw LauncherError.message("ZIP 内容不完整。")};remaining-=data.count
                try data.withUnsafeBytes { raw in
                    state.next_in=UnsafeMutablePointer(mutating:raw.bindMemory(to:Bytef.self).baseAddress);state.avail_in=uInt(data.count)
                    repeat {
                        let status=buffer.withUnsafeMutableBufferPointer { output->Int32 in state.next_out=output.baseAddress;state.avail_out=uInt(capacity);return inflate(&state,Z_NO_FLUSH)}
                        // A full output block can coincide with the end of an input chunk.
                        if status == Z_BUF_ERROR && state.avail_in == 0 && state.avail_out == uInt(capacity) && remaining > 0 { break }
                        guard status==Z_OK||status==Z_STREAM_END else {throw LauncherError.message("ZIP 解压失败：\(status)")}
                        let count=capacity-Int(state.avail_out);if count>0 {try emit(Data(buffer.prefix(count)))}
                        if status==Z_STREAM_END {ended=true;break}
                    } while state.avail_in>0 || state.avail_out==0
                }
            }
            guard ended else {throw LauncherError.message("ZIP 压缩流不完整。")}
        }
        guard written==Int(entry.size),UInt32(crc)==entry.crc else {throw LauncherError.message("ZIP 文件校验失败：\(entry.name)")}
    }
    func data(_ entry:GameZIPEntry,maximumBytes:UInt32=1024*1024) throws -> Data {
        guard entry.size<=maximumBytes else {throw LauncherError.message("音乐文件过大。")}
        var data=Data();try stream(entry) {data.append($0)};return data
    }
    func writeStored(to destination:URL,progress:(Double)->Void) throws {
        FileManager.default.createFile(atPath:destination.path,contents:nil)
        let out=try FileHandle(forWritingTo:destination);defer {try? out.close()}
        var central=Data(),position:UInt64=0
        let total=max(1,entries.reduce(UInt64(0)) {$0+UInt64($1.size)});var done:UInt64=0
        for e in entries {
            let name=Data(e.name.utf8);guard position<UInt32.max,name.count<65536 else {throw LauncherError.message("准备后的游戏超过普通 ZIP 容量。")}
            let local=UInt32(position);var header=Data();header.le32(0x04034b50);header.le16(20);header.le16(0x800);header.le16(0);header.le16(e.modTime);header.le16(e.modDate);header.le32(e.crc);header.le32(e.size);header.le32(e.size);header.le16(UInt16(name.count));header.le16(0);header.append(name);try out.write(contentsOf:header);position+=UInt64(header.count)
            try stream(e) {data in try out.write(contentsOf:data);position+=UInt64(data.count);done+=UInt64(data.count);progress(Double(done)/Double(total))}
            central.le32(0x02014b50);central.le16(20);central.le16(20);central.le16(0x800);central.le16(0);central.le16(e.modTime);central.le16(e.modDate);central.le32(e.crc);central.le32(e.size);central.le32(e.size);central.le16(UInt16(name.count));central.le16(0);central.le16(0);central.le16(0);central.le16(0);central.le32(0);central.le32(local);central.append(name)
        }
        guard position<UInt32.max else {throw LauncherError.message("准备后的 ZIP 过大。")}
        try out.write(contentsOf:central);var end=Data();end.le32(0x06054b50);end.le16(0);end.le16(0);end.le16(UInt16(entries.count));end.le16(UInt16(entries.count));end.le32(UInt32(central.count));end.le32(UInt32(position));end.le16(0);try out.write(contentsOf:end);try out.synchronize()
    }
}
/// Reads just the requested window while inflating a ZIP entry. Import still verifies
/// the complete entry CRC; this inspection helper deliberately stops once it has its window.
private enum ZIPInspectionStop: Error { case complete }
extension GameZIP {
    func inspectionBytes(_ entry:GameZIPEntry,offset:Int,count:Int)throws->Data {
        guard offset>=0,count>=0,count<=2*1024*1024,UInt64(offset)+UInt64(count)<=UInt64(entry.size) else {throw LauncherError.message("程序信息超出有效范围。")}
        if count==0 {return Data()}
        var cursor=0,result=Data();result.reserveCapacity(count)
        do {
            try stream(entry) {chunk in
                let begin=max(offset,cursor),end=min(offset+count,cursor+chunk.count)
                if begin<end {result.append(chunk.subdata(in:begin-cursor..<end-cursor))}
                cursor+=chunk.count
                if result.count==count {throw ZIPInspectionStop.complete}
            }
        } catch ZIPInspectionStop.complete {}
        guard result.count==count else {throw LauncherError.message("程序信息不完整。")}
        return result
    }
}

/// A renamed program is accepted only when its real Win32 VERSION resource identifies
/// the PK executable. No package-name, language, exact CRC or fixed client-size whitelist.
private enum San11ExecutableProbe {
    static func u16(_ d:Data,_ p:Int)->UInt16? {
        guard p>=0,p<=d.count-2 else {return nil};return UInt16(d[p])|UInt16(d[p+1])<<8
    }
    static func u32(_ d:Data,_ p:Int)->UInt32? {
        guard let lo=u16(d,p),let hi=u16(d,p+2) else {return nil};return UInt32(lo)|UInt32(hi)<<16
    }
    static func align(_ p:Int)->Int {(p+3) & ~3}
    static func matches(_ zip:GameZIP,_ entry:GameZIPEntry)throws->Bool {
        guard entry.size>=256 else {return false}
        let h=try zip.inspectionBytes(entry,offset:0,count:min(Int(entry.size),65536))
        guard u16(h,0)==0x5a4d,let rawPE=u32(h,60) else {return false}
        let pe=Int(rawPE)
        guard u32(h,pe)==0x00004550,u16(h,pe+4)==0x014c,let sectionCount=u16(h,pe+6),sectionCount>0,sectionCount<=96,let optionalSize=u16(h,pe+20),optionalSize>=120 else {return false}
        let optional=pe+24,table=optional+Int(optionalSize)
        guard u16(h,optional)==0x010b,let directoryCount=u32(h,optional+92),directoryCount>2,let resourceRVA=u32(h,optional+112),let resourceSize=u32(h,optional+116),resourceRVA>0,resourceSize>=16,resourceSize<=2*1024*1024,table+Int(sectionCount)*40<=h.count else {return false}
        func fileOffset(_ rva:UInt32,_ size:UInt32)->Int? {
            for i in 0..<Int(sectionCount) {
                let at=table+i*40
                guard let address=u32(h,at+12),let rawSize=u32(h,at+16),let rawOffset=u32(h,at+20) else {continue}
                if rva>=address,UInt64(rva-address)+UInt64(size)<=UInt64(rawSize),UInt64(rawOffset)+UInt64(rva-address)+UInt64(size)<=UInt64(entry.size) {return Int(rawOffset)+Int(rva-address)}
            }
            return nil
        }
        guard let resourceOffset=fileOffset(resourceRVA,resourceSize) else {return false}
        let resources=try zip.inspectionBytes(entry,offset:resourceOffset,count:Int(resourceSize))
        func entries(_ offset:Int)->[(UInt32,UInt32)] {
            guard let named=u16(resources,offset+12),let ids=u16(resources,offset+14) else {return []}
            let count=Int(named)+Int(ids)
            guard count<=512,offset>=0,offset+16+count*8<=resources.count else {return []}
            return (0..<count).compactMap {i in
                guard let key=u32(resources,offset+16+i*8),let value=u32(resources,offset+20+i*8) else {return nil};return (key,value)
            }
        }
        var visitedResourceEntries=Set<UInt32>(),resourceBudget=2048
        func versionLeaves(_ value:UInt32,_ depth:Int)->[(UInt32,UInt32)] {
            guard depth<=3,resourceBudget>0,visitedResourceEntries.insert(value).inserted else {return []}
            resourceBudget-=1
            if value&0x80000000 != 0 {return entries(Int(value&0x7fffffff)).flatMap {versionLeaves($0.1,depth+1)}}
            let p=Int(value)
            guard let rva=u32(resources,p),let size=u32(resources,p+4),size>=6,size<=262144 else {return []}
            return [(rva,size)]
        }
        for (_,type) in entries(0).filter({$0.0==16}) {
            for (rva,size) in versionLeaves(type,0) {
                guard rva>=resourceRVA,UInt64(rva-resourceRVA)+UInt64(size)<=UInt64(resources.count) else {continue}
                let version=resources.subdata(in:Int(rva-resourceRVA)..<Int(rva-resourceRVA+size))
                if versionMatches(version) {return true}
            }
        }
        return false
    }
    static func versionMatches(_ d:Data)->Bool {
        var filename:String?,major:UInt32?
        func walk(_ at:Int,_ limit:Int,_ depth:Int) {
            guard depth<=5,let length=u16(d,at),length>=6,at+Int(length)<=limit,let valueLength=u16(d,at+2),let type=u16(d,at+4) else {return}
            let end=at+Int(length);var p=at+6,keyUnits:[UInt16]=[]
            while p+2<=end,keyUnits.count<=256 {
                guard let v=u16(d,p) else {return};p+=2
                if v==0 {break};keyUnits.append(v)
            }
            guard p>=2,u16(d,p-2)==0 else {return}
            let key=String(decoding:keyUnits,as:UTF16.self),value=align(p),bytes=Int(valueLength)*(type==1 ? 2:1)
            guard value<=end,bytes<=end-value else {return}
            if key=="VS_VERSION_INFO",bytes>=52,u32(d,value)==0xfeef04bd,let ms=u32(d,value+8) {major=ms>>16}
            if key=="OriginalFilename",type==1 {
                let text=String(data:d.subdata(in:value..<value+bytes),encoding:.utf16LittleEndian)?.trimmingCharacters(in:CharacterSet(charactersIn:"\0"))
                filename=text?.replacingOccurrences(of:"\\",with:"/").split(separator:"/").last.map(String.init)?.lowercased()
            }
            var child=align(value+bytes)
            while child+6<=end {
                guard let childLength=u16(d,child),childLength>=6,child+Int(childLength)<=end else {break}
                walk(child,end,depth+1);child=align(child+Int(childLength))
            }
        }
        walk(0,d.count,0)
        return filename=="san11pk.exe" && major==1
    }
}

private extension Data {
    mutating func le16(_ v:UInt16) {append(UInt8(v&255));append(UInt8(v>>8))}
    mutating func le32(_ v:UInt32) {le16(UInt16(v&65535));le16(UInt16(v>>16))}
}
enum ArchiveStore {
    #if TESTING
    static var testingDocuments:URL?
    #endif
    static var documents:URL {
        #if TESTING
        if let testingDocuments {return testingDocuments}
        #endif
        return FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
    }
    static var libraryURL:URL {documents.appendingPathComponent("Games",isDirectory:true)}
    static func root(for game:GameArchive)->URL {libraryURL.appendingPathComponent(game.id,isDirectory:true)}
    static func nativePackageRoot(for game:GameArchive)->URL {
        let key=game.packageID ?? game.id
        let safe=key.count==64 && key.allSatisfy({$0.isHexDigit}) ? key:game.id
        return documents.appendingPathComponent("NativePackages",isDirectory:true).appendingPathComponent(safe,isDirectory:true)
    }
    private static let libraryLock=NSRecursiveLock()
    private static let preferenceLock=NSLock()
    private static var stores:[String:UserDefaults]=[:]
    static func preferences(for game:GameArchive)->UserDefaults {
        preferenceLock.lock();defer {preferenceLock.unlock()}
        let store=stores[game.id] ?? UserDefaults(suiteName:"ClassicHandheld.game.\(game.id)")!
        let migration=root(for:game).appendingPathComponent("settings-import.json")
        if !store.bool(forKey:"legacySettingsImported"),let data=try? Data(contentsOf:migration),let values=try? JSONSerialization.jsonObject(with:data) as? [String:Any] {
            let keys=["joystickMode","confirmAction","cursorSpeed","buttonLayout","handheldTheme","controlLighting","handheldLayout","outputResolution","displayAspect","gameVolume","gameMuted","showPerformance","defaultControls","customControlsEnabled","customControlsPhone","customControlsTablet","controlDeckMode","handheldScreenFill"]
            for key in keys {if let value=values[key] {store.set(value,forKey:key)}}
            store.set(true,forKey:"legacySettingsImported")
        }
        stores[game.id]=store;return store
    }
    private static func rawLibrary()->[GameArchive] {
        let dirs=(try? FileManager.default.contentsOfDirectory(at:libraryURL,includingPropertiesForKeys:nil)) ?? []
        return dirs.compactMap {dir->GameArchive? in
            guard let data=try? Data(contentsOf:dir.appendingPathComponent("game.json")),let game=try? JSONDecoder().decode(GameArchive.self,from:data),game.id==dir.lastPathComponent,game.id.count==64,game.id.allSatisfy({$0.isHexDigit}),GameProfile.supported.contains(where:{$0.id==game.profileID}),FileManager.default.fileExists(atPath:dir.appendingPathComponent(game.profileID == "gba" ? "game.gba":game.profileID == "fc" ? "game.nes":"game.zip").path) else {return nil};return game
        }.sorted {a,b in a.importedAt==b.importedAt ? a.id<b.id:a.importedAt>b.importedAt}
    }
    static func library()->[GameArchive] {
        libraryLock.lock();defer {libraryLock.unlock()}
        // Existing imports acquire the second entry once. Explicit deletion is
        // respected; only a fresh import recreates a deliberately removed entry.
        for game in rawLibrary() where game.profileID=="m3k4196" && !FileManager.default.fileExists(atPath:root(for:game).appendingPathComponent(".hd-variants-v1").path) {
            if let zip=try? GameZIP(root(for:game).appendingPathComponent("game.zip")),let variants=try? hdEntries(zip),variants.count==2 {try? ensureHDEntries(game,variants:variants)}
        }
        return rawLibrary()
    }
    private static func ensureHDEntries(_ primary:GameArchive,variants:[(GameProfile,String)])throws {
        guard variants.count==2,primary.profileID=="m3k4196" else {return}
        libraryLock.lock();defer {libraryLock.unlock()}
        let package=primary.packageID ?? primary.id
        let id=SHA256.hash(data:Data((package+":m3k41hd:v1").utf8)).map {String(format:"%02x",$0)}.joined()
        let target=libraryURL.appendingPathComponent(id,isDirectory:true),fm=FileManager.default
        var created=false
        do {
        if !fm.fileExists(atPath:target.path) {
            let staging=libraryURL.appendingPathComponent(".import-variants-\(UUID().uuidString)",isDirectory:true)
            try fm.createDirectory(at:staging,withIntermediateDirectories:true);defer {try? fm.removeItem(at:staging)}
            // Both independent entries retain an ownership link to one ZIP inode.
            // Removing either entry cannot remove the other entry's game body.
            try fm.linkItem(at:root(for:primary).appendingPathComponent("game.zip"),to:staging.appendingPathComponent("game.zip"))
            let game=GameArchive(id:id,profileID:"m3k41hd",name:primary.name,bytes:primary.bytes,entries:primary.entries,executable:variants[1].1,importedAt:primary.importedAt.addingTimeInterval(-0.001),packageID:package)
            try JSONEncoder().encode(game).write(to:staging.appendingPathComponent("game.json"),options:.atomic)
            try fm.moveItem(at:staging,to:target);created=true
        }
        try Data("1".utf8).write(to:root(for:primary).appendingPathComponent(".hd-variants-v1"),options:.atomic)
        } catch {if created {try? fm.removeItem(at:target)};throw error}
    }
    static func diskUsage(for game:GameArchive)->Int64 {
        let keys:Set<URLResourceKey>=[.isRegularFileKey,.fileAllocatedSizeKey,.totalFileAllocatedSizeKey]
        guard let files=FileManager.default.enumerator(at:root(for:game),includingPropertiesForKeys:Array(keys),options:[]) else {return game.bytes}
        var total:Int64=0
        for case let file as URL in files {
            if let info=try? file.resourceValues(forKeys:keys),info.isRegularFile==true {
                total+=Int64(info.totalFileAllocatedSize ?? info.fileAllocatedSize ?? 0)
            }
        }
        return total
    }
    static func deleteGame(_ game:GameArchive)throws {
        guard game.id.count==64,game.id.allSatisfy({$0.isHexDigit}) else {throw LauncherError.message("无效的游戏目录")}
        let folder=root(for:game).standardizedFileURL
        guard folder.deletingLastPathComponent()==libraryURL.standardizedFileURL else {throw LauncherError.message("无效的游戏目录")}
        try FileManager.default.removeItem(at:folder)
        if game.profile.nativeGodot,!library().contains(where:{($0.packageID ?? $0.id)==(game.packageID ?? game.id)}) {
            let cache=nativePackageRoot(for:game)
            if FileManager.default.fileExists(atPath:cache.path) {try FileManager.default.removeItem(at:cache)}
        }
        preferenceLock.lock()
        stores.removeValue(forKey:game.id)
        preferenceLock.unlock()
        let domain="ClassicHandheld.game.\(game.id)"
        UserDefaults(suiteName:domain)?.removePersistentDomain(forName:domain)
    }
    static func load()->GameArchive? {let games=library();return games.first {$0.id==UserDefaults.standard.string(forKey:"selectedGameID")} ?? games.first}
    static func select(_ game:GameArchive) {UserDefaults.standard.set(game.id,forKey:"selectedGameID")}
    static var activeRoot:URL {load().map {root(for:$0)} ?? documents}
    static var archiveURL:URL {activeRoot.appendingPathComponent("game.zip")}
    static var savesURL:URL {activeRoot.appendingPathComponent("saves.json")}
    static var logsURL:URL {activeRoot.appendingPathComponent("runtime.log")}
    static var musicURL:URL {activeRoot.appendingPathComponent("Music",isDirectory:true)}
    static func workingDirectory(_ zip:GameZIP,profileID:String,executable:String) throws -> String {
        let directory=executable.split(separator:"/").dropLast().joined(separator:"/")
        guard profileID=="san11pk" else {return directory}
        // Repacked editions may put the PK executable above the actual game folder.
        // Resolve the existing resource tree instead of moving or modifying user files.
        let resources=zip.entries.filter {$0.size>0 && ($0.name.lowercased().hasSuffix("/media/san11pkres.bin") || $0.name.lowercased()=="media/san11pkres.bin")}
        let parents=Set(resources.map {$0.name.split(separator:"/").dropLast(2).joined(separator:"/")})
        if let exact=parents.first(where:{$0.lowercased()==directory.lowercased()}) {return exact}
        if parents.count==1 {return parents.first!}
        guard !parents.isEmpty else {throw LauncherError.message("《三国志11》未找到必要资源 Media/san11pkres.bin。请导入包含完整 Media 目录的游戏 ZIP；主程序可以位于根目录或子目录。")}
        throw LauncherError.message("ZIP 内发现多套《三国志11》资源，请将对应主程序和同一套 Media 文件夹单独打包，避免版本混用。")
    }
    static func validateResources(_ zip:GameZIP,profileID:String,executable:String) throws {
        _ = try workingDirectory(zip,profileID:profileID,executable:executable)
    }
    static func hdEntries(_ zip:GameZIP)throws->[(GameProfile,String)] {
        let programs=zip.entries.filter {$0.size>0 && !$0.name.split(separator:"/").contains(where:{$0.lowercased()=="__macosx"}) && $0.name.split(separator:"/").last?.lowercased()=="m3k4.1.196.exe"}
        guard programs.count==1 else {return []}
        let executable=programs[0].name,parent=executable.split(separator:"/").dropLast().joined(separator:"/"),prefix=parent.isEmpty ? "":parent+"/"
        let names=Set(zip.entries.map {$0.name.lowercased()})
        let launcher=zip.entries.contains {entry in
            let path=entry.name.lowercased();return path.hasPrefix(prefix.lowercased()) && entry.name.split(separator:"/").dropLast().joined(separator:"/").lowercased()==parent.lowercased() && (path.split(separator:"/").last?.hasPrefix("m3k4launcher-") ?? false) && path.hasSuffix("-portable.exe")
        }
        guard launcher else {return []}
        guard let manifest=zip.entries.first(where:{$0.name.lowercased()==(prefix+"mods/play-modes.json").lowercased()}),let json=try JSONSerialization.jsonObject(with:zip.data(manifest)) as? [String:Any],let modes=json["modes"] as? [[String:Any]],let mode=modes.first(where:{$0["id"] as? String=="balance41"}),let enabled=mode["enabled"] as? [String],!enabled.isEmpty,enabled.contains("official-balance41") else {throw LauncherError.message("高清版游戏包缺少完整的4.1模式配置，请导入完整ZIP。")}
        for id in enabled {
            guard !id.isEmpty,!id.contains("/"),!id.contains("\\"),!id.contains(":"),id != ".",id != "..",names.contains((prefix+"content/mods/"+id+"/manifest.json").lowercased()) else {throw LauncherError.message("4.1模式缺少模块：\(id)。请导入完整游戏包。")}
        }
        return [(GameProfile.supported.first {$0.id=="m3k4196"}!,executable),(GameProfile.supported.first {$0.id=="m3k41hd"}!,executable)]
    }
    // Board socket order. Match file bytes, independent of ZIP name or subfolder.
    static let arcadeChips:[(name:String,size:UInt32,crc:UInt32,sha1:String)]=[
        ("pacman.6e",0x1000,0xc1e6ab10,"e87e059c5be45753f7e9f33dff851f16d6751181"),
        ("pacman.6f",0x1000,0x1a6fb2d4,"674d3a7f00d8be5e38b1fdc208ebef5a92d38329"),
        ("pacman.6h",0x1000,0xbcdd1beb,"8e47e8c2c4d6117d174cdac150392042d3e0a881"),
        ("pacman.6j",0x1000,0x817d94e3,"d4a70d56bb01d27d094d73db8667ffb00ca69cb9"),
        ("pacman.5e",0x1000,0x0c944964,"06ef227747a440831c9a3a613b76693d52a2f0a9"),
        ("pacman.5f",0x1000,0x958fedf9,"4a937ac02216ea8c96477d4a15522070507fb599"),
        ("82s123.7f",0x0020,0x2fc650bd,"8d0268dee78e47c712202b0ec4f1f51109b1f2a5"),
        ("82s126.4a",0x0100,0x3eb3a8e4,"19097b5f60d1030f8b82d9f1d3a241f93e5c75d6"),
        ("82s126.1m",0x0100,0xa9cc86bf,"bbcec0570aeceb582ff8238a4bc8546a23430081"),
        ("82s126.3m",0x0100,0x77245b66,"0c4d0bee858b97632411c440bea6948a74759746")
    ]
    static func arcadeData(_ zip:GameZIP)throws->Data {
        let files=zip.entries.filter {$0.size>0 && !$0.name.contains("__MACOSX") && !($0.name as NSString).lastPathComponent.hasPrefix(".")}
        guard zip.bytes<2097152,files.count<=10 else {throw LauncherError.message("街机请单独导入完整的美版 pacman.zip，不能混入其他程序。")}
        var result=Data()
        for chip in arcadeChips {
            let matches=files.filter {$0.size==chip.size && $0.crc==chip.crc}
            guard matches.count==1 else {throw LauncherError.message("街机芯片缺失、重复或版本不符："+chip.name+"。需要美版 pacman 独立完整包。")}
            let data=try zip.data(matches[0],maximumBytes:4096)
            guard Insecure.SHA1.hash(data:data).map({String(format:"%02x",$0)}).joined()==chip.sha1 else {throw LauncherError.message("芯片校验失败："+chip.name)}
            result.append(data)
        }
        return result
    }
    #if NUKE_FB
    static let fbChips:[String:[(String,UInt32,UInt32)]]=[
        "mslug":[
            ("201-p1.p1",0x200000,0x08d8daa5),
            ("201-s1.s1",0x020000,0x2f55958d),
            ("201-c1.c1",0x400000,0x72813676),
            ("201-c2.c2",0x400000,0x96f62574),
            ("201-c3.c3",0x400000,0x5121456a),
            ("201-c4.c4",0x400000,0xf4ad59a3),
            ("201-m1.m1",0x020000,0xc28b3253),
            ("201-v1.v1",0x400000,0x23d22ed1),
            ("201-v2.v2",0x400000,0x472cf9db)
        ],
        "dino":[
            ("cde_23a.8f",0x080000,0x8f4e585e),
            ("cde_22a.7f",0x080000,0x9278aa12),
            ("cde_21a.6f",0x080000,0x66d23de2),
            ("cd-1m.3a",0x080000,0x8da4f917),
            ("cd-3m.5a",0x080000,0x6c40f603),
            ("cd-2m.4a",0x080000,0x09c8fc2d),
            ("cd-4m.6a",0x080000,0x637ff38f),
            ("cd-5m.7a",0x080000,0x470befee),
            ("cd-7m.9a",0x080000,0x22bfb7a3),
            ("cd-6m.8a",0x080000,0xe7599ac4),
            ("cd-8m.10a",0x080000,0x211b4b15),
            ("cd_q.5k",0x020000,0x605fdb0b),
            ("cd-q1.1k",0x080000,0x60927775),
            ("cd-q2.2k",0x080000,0x770f4c47),
            ("cd-q3.3k",0x080000,0x2f273ffc),
            ("cd-q4.4k",0x080000,0x2c67821d)
        ],
        "dynwar":[
            ("30.11f",0x020000,0xf9ec6d68),
            ("35.11h",0x020000,0xe41fff2f),
            ("31.12f",0x020000,0xe3de76ff),
            ("36.12h",0x020000,0x7a13cfbf),
            ("tkm-9.8h",0x080000,0x93654bcf),
            ("tkm-5.7a",0x080000,0xf64bb6a0),
            ("tkm-8.9a",0x080000,0x21fe6274),
            ("tkm-6.3a",0x080000,0x0bf228cb),
            ("tkm-7.5a",0x080000,0x1255dfb1),
            ("tkm-1.8a",0x080000,0x44f7661e),
            ("tkm-4.10a",0x080000,0xa54c515d),
            ("tkm-2.4a",0x080000,0xca5c687c),
            ("tkm-3.6a",0x080000,0xf9fe6591),
            ("tke_17.12b",0x010000,0xb3b79d4f),
            ("tke_18.11c",0x020000,0xac6e307d),
            ("tke_19.12c",0x020000,0x068741db)
        ],
        "wofa":[("tk2a_23c.8f",0x080000,0x2e024628),("tk2a_22c.7f",0x080000,0x900ad4cd)],
        "wof":[
            ("tk2e_23c.8f",0x080000,0x0d708505),
            ("tk2e_22c.7f",0x080000,0x608c17e3),
            ("tk2-1m.3a",0x080000,0x0d9cb9bf),
            ("tk2-3m.5a",0x080000,0x45227027),
            ("tk2-2m.4a",0x080000,0xc5ca2460),
            ("tk2-4m.6a",0x080000,0xe349551c),
            ("tk2-5m.7a",0x080000,0x291f0f0b),
            ("tk2-7m.9a",0x080000,0x3edeb949),
            ("tk2-6m.8a",0x080000,0x1abd14d6),
            ("tk2-8m.10a",0x080000,0xb27948e3),
            ("tk2_qa.5k",0x020000,0xc9183a0d),
            ("tk2-q1.1k",0x080000,0x611268cf),
            ("tk2-q2.2k",0x080000,0x20f55ca9),
            ("tk2-q3.3k",0x080000,0xbfcf6f52),
            ("tk2-q4.4k",0x080000,0x36642e88)
        ]
    ]
    static func verifyBoard(_ zip:GameZIP,id:String)throws {
        guard let chips=fbChips[id],zip.bytes<100*1024*1024,zip.entries.count<=200,
              zip.entries.reduce(UInt64(0),{$0+UInt64($1.size)})<128*1024*1024,
              !zip.entries.contains(where:{$0.name.lowercased().hasSuffix(".exe")}) else {throw LauncherError.message("请单独导入街机母版 ZIP。")}
        for (name,size,crc) in chips {
            guard let entry=zip.entries.first(where:{$0.crc==crc && $0.size==size}) else {throw LauncherError.message(id+".zip 缺少或版本不符："+name)}
            try zip.stream(entry){_ in}
        }
    }
    static func wofParent()throws->URL {
        guard let parent=library().first(where:{$0.profileID=="wof"}) else {throw LauncherError.message("亚洲版需要同时导入母版 wof.zip。")}
        let url=root(for:parent).appendingPathComponent("game.zip")
        try verifyBoard(GameZIP(url),id:"wof")
        return url
    }
    static var neoBIOS:URL {documents.appendingPathComponent("neogeo.zip")}
    static func importBIOS(_ url:URL)throws {
        let scoped=url.startAccessingSecurityScopedResource()
        defer {if scoped {url.stopAccessingSecurityScopedResource()}}
        let zip=try GameZIP(url)
        guard zip.bytes<32*1024*1024,zip.entries.count<250,zip.entries.reduce(UInt64(0),{$0+UInt64($1.size)})<64*1024*1024 else {throw LauncherError.message("Neo Geo BIOS 包异常。")}
        for crc:UInt32 in [0x91b64be3,0x94416d67,0xc2ea0cfd] {
            guard let entry=zip.entries.first(where:{$0.size==131072 && $0.crc==crc}) else {throw LauncherError.message("需要完整 neogeo.zip，包含 sp-s3.sp1、sm1.sm1 和 sfix.sfix。")}
            try zip.stream(entry){_ in}
        }
        try Data(contentsOf:url).write(to:neoBIOS,options:.atomic)
    }
    #endif
    static func identifyEntries(_ zip:GameZIP)throws->[(GameProfile,String)] {
        #if NUKE_FB
        let stem=zip.url.deletingPathExtension().lastPathComponent.lowercased()
        if let board=GameProfile.extraBoards.first(where:{$0.id==stem || fbChips[$0.id]?.first.map {chip in zip.entries.contains {$0.crc==chip.2 && $0.size==chip.1}}==true}) {
            if board.id=="wofa" {_ = try wofParent()}
            try verifyBoard(zip,id:board.id)
            return [(board,board.executableName)]
        }
        #endif
        if zip.url.lastPathComponent.lowercased()=="pacman.zip" || zip.entries.contains(where:{$0.crc==arcadeChips[0].crc || $0.crc==arcadeChips[6].crc}) {
            _ = try arcadeData(zip)
            return [(GameProfile.supported.first{$0.id=="pacman"}!,"pacman.zip")]
        }
        let variants=try hdEntries(zip)
        return variants.isEmpty ? [try identify(zip)]:variants
    }
    static func identify(_ zip:GameZIP)throws->(GameProfile,String) {
        let variants=try hdEntries(zip)
        if !variants.isEmpty {return variants[0]}
        func usable(_ entry:GameZIPEntry)->Bool {
            entry.size>0 && !entry.name.split(separator:"/").contains(where:{$0.lowercased()=="__macosx"}) && !entry.name.split(separator:"/").last!.hasPrefix("._")
        }
        var found=zip.entries.compactMap {entry->(GameProfile,String)? in
            guard usable(entry) else {return nil}
            return GameProfile.supported.filter {$0.platform == .pc && $0.id != "m3k41hd"}.first {entry.name.split(separator:"/").last?.lowercased()==$0.executableName}.map {($0,entry.name)}
        }
        if found.isEmpty,let profile=GameProfile.supported.first(where:{$0.id=="san11pk"}),zip.entries.contains(where:{$0.size>0 && ($0.name.lowercased()=="media/san11pkres.bin" || $0.name.lowercased().hasSuffix("/media/san11pkres.bin"))}) {
            for entry in zip.entries where usable(entry) && entry.name.lowercased().hasSuffix(".exe") {
                if try San11ExecutableProbe.matches(zip,entry) {found.append((profile,entry.name))}
            }
        }
        var candidates=found
        if found.count>1,Set(found.map {$0.0.id})==["san11pk"] {
            let adjacent=found.filter {item in
                let directory=item.1.split(separator:"/").dropLast().joined(separator:"/")
                return (try? workingDirectory(zip,profileID:item.0.id,executable:item.1).lowercased())==directory.lowercased()
            }
            if adjacent.count==1 {candidates=adjacent}
            else {
                // Identical backups resolving to the same resource tree are not different clients.
                // Hash by streaming only in this ambiguous case, without allocating the full EXE.
                let pool=adjacent.isEmpty ? found:adjacent
                let directories=try pool.map {try workingDirectory(zip,profileID:$0.0.id,executable:$0.1).lowercased()}
                let entries=pool.compactMap {item in zip.entries.first(where:{$0.name==item.1})}
                if Set(directories).count==1,entries.count==pool.count,Set(entries.map {$0.size}).count==1,Set(entries.map {$0.crc}).count==1 {
                    var hashes=Set<String>()
                    for entry in entries {var hash=SHA256();try zip.stream(entry){hash.update(data:$0)};hashes.insert(hash.finalize().map {String(format:"%02x",$0)}.joined())}
                    if hashes.count==1 {candidates=[pool.sorted {a,b in
                        let ac=a.1.split(separator:"/").count,bc=b.1.split(separator:"/").count
                        return ac==bc ? a.1.lowercased()<b.1.lowercased():ac<bc
                    }[0]]}
                }
            }
        }
        guard candidates.count==1 else {throw LauncherError.message(candidates.isEmpty ? "尚未识别此游戏。目前支持《富甲天下4》《大富翁4》《三国志11威力加强版》《三国志9威力加强版》《魔法门7》《富甲天下4.1》的完整 ZIP。街机仅支持美版 pacman 独立完整包。" : "ZIP 中发现多套游戏主程序，无法唯一确定对应资源，请每款游戏单独打包。")}
        try validateResources(zip,profileID:candidates[0].0.id,executable:candidates[0].1);return candidates[0]
    }
    static let fcMappers:Set<Int>=[0,1,2,3,4,5,7,9,11,34,38,66,71,74,79,94,118,119,140,180,240,241]
    static func validateFC(_ data:Data,expectedID:String?=nil)throws {
        guard data.count>=16,data.prefix(4)==Data([0x4e,0x45,0x53,0x1a]) else {throw LauncherError.message("不是有效的 iNES ROM。暂不支持 FDS、UNIF 或加密文件。")}
        guard data.count<=16*1024*1024,(data[7]&0x0f)==0 else {throw LauncherError.message("首版支持普通 iNES ROM，暂不支持 NES 2.0 或特殊主机格式。")}
        let mapper=Int(data[6]>>4)|Int(data[7]&0xf0)
        guard fcMappers.contains(mapper) else {throw LauncherError.message("暂不支持此 FC ROM 的 Mapper \(mapper)。")}
        let expected=16+((data[6]&4) != 0 ? 512:0)+Int(data[4])*16384+Int(data[5])*8192
        guard data[4]>0,data.count>=expected else {throw LauncherError.message("FC ROM 数据不完整，请重新导出合法游戏文件。")}
        guard data[9]&1==0 else {throw LauncherError.message("首版采用 NTSC 时序，暂不支持 PAL ROM。")}
        if let expectedID {guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==expectedID else {throw LauncherError.message("FC ROM 已发生变化，请重新导入，避免读取另一版本的存档。")}}
    }
    static func loadFC(_ game:GameArchive)throws->Data {
        let handle=try FileHandle(forReadingFrom:root(for:game).appendingPathComponent("game.nes"));defer {try? handle.close()}
        let data=try handle.read(upToCount:16*1024*1024+1) ?? Data()
        try validateFC(data,expectedID:game.id)
        return data
    }
    static var gbaBIOS:URL {documents.appendingPathComponent("gba_bios.bin")}
    static func validGBABIOS(_ data:Data)->Bool {
        if data.count==220 {
            return SHA256.hash(data:data).map {String(format:"%02x",$0)}.joined()=="96f8016c6af4bd0f278bf8839c6995779e14009c696f542c6d7cfdd12ed26035"
        }
        return data.count==16384 && data.withUnsafeBytes {crc32(0,$0.bindMemory(to:Bytef.self).baseAddress,16384)}==0x81977335
    }
    static func importGBABIOS(_ url:URL)throws {
        let scoped=url.startAccessingSecurityScopedResource()
        defer {if scoped {url.stopAccessingSecurityScopedResource()}}
        let zip=try GameZIP(url)
        let files=zip.entries.filter {$0.size==16384 || $0.size==220}
        guard files.count==1,let entry=files.first,validGBABIOS(try zip.data(entry)) else {
            throw LauncherError.message("请单独打包 16 KiB 原机 BIOS 或 GBA.js 开源引导文件。")
        }
        try zip.data(entry).write(to:gbaBIOS,options:.atomic)
    }
    static func validateGBA(_ data:Data)throws {
        guard (192...33554432).contains(data.count),data[0xb2]==0x96,
              data[0xa0...0xbd].reduce(UInt8(0x19),&+)==0 else {
            throw LauncherError.message("GBA 卡带头校验失败或超过 32 MiB。")
        }
    }
    static func checkGBA(_ game:GameArchive)throws {
        let bytes=try Data(contentsOf:root(for:game).appendingPathComponent("game.gba"),options:.mappedIfSafe)
        try validateGBA(bytes)
        guard SHA256.hash(data:bytes).map({String(format:"%02x",$0)}).joined()==game.id else {throw LauncherError.message("卡带已变化，请重新导入。")}
        guard let bios=try? Data(contentsOf:gbaBIOS),validGBABIOS(bios) else {
            throw LauncherError.message("请先在游戏管理中导入自备的 gba_bios.zip（原机 BIOS 或 GBA.js 引导文件）。")
        }
    }
    static func importCartridge(_ data:Data,gba:Bool=false,name:String,progress:(Double,String)->Void)throws->GameArchive {
        if gba {try validateGBA(data)} else {try validateFC(data)}
        let file=gba ? "game.gba":"game.nes", system=gba ? "GBA":"FC"
        let id=SHA256.hash(data:data).map {String(format:"%02x",$0)}.joined()
        if let game=library().first(where:{$0.id==id}) {return game}
        try FileManager.default.createDirectory(at:libraryURL,withIntermediateDirectories:true)
        let stage=libraryURL.appendingPathComponent(".import-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:stage,withIntermediateDirectories:true)
        defer {try? FileManager.default.removeItem(at:stage)}
        progress(0.4,"正在导入 \(system) 卡带…")
        try data.write(to:stage.appendingPathComponent(file),options:.atomic)
        let game=GameArchive(id:id,profileID:gba ? "gba":"fc",name:name,bytes:Int64(data.count),entries:1,executable:file,importedAt:Date())
        try JSONEncoder().encode(game).write(to:stage.appendingPathComponent("game.json"),options:.atomic)
        try FileManager.default.moveItem(at:stage,to:libraryURL.appendingPathComponent(id,isDirectory:true))
        progress(1,"\(system) 卡带已添加")
        return game
    }
    // Accept only the matching Wofa translation manifest and its six patches.
    // Neither patch contents nor game data are bundled with the application.
    static let translationFiles=[
        "22.ips":"0cdb7622caae02de4f1b593ac77e35787f95a0fb5038b50c057bd1442b0a7388",
        "23.ips":"1797dec86e1225a6410646e2f4368aa079364448930274bfb89876360f13722b",
        "5.ips":"d04d4b05f6fb777cd940bda4db2d9c4305213204a3377bd229f0816b2e65ac1d",
        "6.ips":"167dee66864267b6eef1c1201453333c348a307ff282c9e4b465e35eb8e6857a",
        "7.ips":"c8d069ce4495b5af2c5c604808f7a3c0e5ac3e27d2347346205b0acea64d00a6",
        "8.ips":"385cc1ca21d4ed7436508580e649abce6b8842c96556c2a69bb310c0fe927498",
        "wofa.dat":"6278f0e37b73dd2ca78149d51c412ad50feb116c982ff5a66938d66b566d4ea0"
    ]
    static func translation(_ directory:URL)throws->[String:Data] {
        var result=[String:Data]()
        for (file,digest) in translationFiles {
            let url=directory.appendingPathComponent(file)
            let info=try url.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey,.isSymbolicLinkKey])
            guard info.isRegularFile==true,info.isSymbolicLink != true,(info.fileSize ?? Int.max)<100000 else {throw LauncherError.message("汉化补丁文件异常")}
            let data=try Data(contentsOf:url)
            guard SHA256.hash(data:data).map({String(format:"%02x",$0)}).joined()==digest else {throw LauncherError.message("汉化补丁版本不匹配")}
            result[file]=data
        }
        return result
    }
    static func installTranslation(_ url:URL)throws {
        guard let game=library().first(where:{$0.profileID=="wofa"}) else {throw LauncherError.message("汉化补丁需要先导入 wofa.zip 和 wof.zip")}
        let contents=try translation(url.deletingLastPathComponent())
        let destination=root(for:game).appendingPathComponent("wofa")
        if FileManager.default.fileExists(atPath:destination.path) {_ = try translation(destination);return}
        let temp=root(for:game).appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:temp,withIntermediateDirectories:false)
        defer {try? FileManager.default.removeItem(at:temp)}
        for (name,data) in contents {try data.write(to:temp.appendingPathComponent(name))}
        try FileManager.default.moveItem(at:temp,to:destination)
    }
    static func importCandidates(_ inputs:[URL])throws->[URL] {
        let fm=FileManager.default
        var files=[URL]()
        for input in inputs {
            if try input.resourceValues(forKeys:[.isDirectoryKey]).isDirectory != true {files.append(input);continue}
            guard let items=fm.enumerator(at:input,includingPropertiesForKeys:[.isRegularFileKey,.isSymbolicLinkKey],options:[.skipsHiddenFiles,.skipsPackageDescendants]) else {throw LauncherError.message("无法读取文件夹")}
            for case let item as URL in items {
                if item.lastPathComponent=="__MACOSX" {items.skipDescendants();continue}
                guard item.lastPathComponent=="wofa.dat" || ["gba","nes","zip"].contains(item.pathExtension.lowercased()) else {continue}
                let info=try item.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey])
                if info.isRegularFile==true && info.isSymbolicLink != true {files.append(item)}
            }
        }
        func order(_ url:URL)->Int {
            switch url.lastPathComponent.lowercased() {
            case "neogeo.zip","gba_bios.zip":return 0
            case "wofa.zip":return 2
            case "wofa.dat":return 3
            default:return 1
            }
        }
        return files.sorted {order($0)<order($1)}
    }
    static func importArchive(_ source:URL,progress:@escaping(Double,String)->Void)throws->GameArchive {
        let scoped=source.startAccessingSecurityScopedResource();defer {if scoped {source.stopAccessingSecurityScopedResource()}}
        if source.pathExtension.lowercased()=="gba" {
            let handle=try FileHandle(forReadingFrom:source)
            defer {try? handle.close()}
            return try importCartridge(handle.read(upToCount:33554433) ?? Data(),gba:true,name:source.lastPathComponent,progress:progress)
        }
        if source.pathExtension.lowercased() == "nes" {
            let size=try source.resourceValues(forKeys:[.fileSizeKey]).fileSize ?? 0
            guard size<=16*1024*1024 else {throw LauncherError.message("FC ROM 超过16 MiB限制。")}
            let handle=try FileHandle(forReadingFrom:source);defer {try? handle.close()}
            return try importCartridge(handle.read(upToCount:16*1024*1024+1) ?? Data(),name:source.lastPathComponent,progress:progress)
        }
        let zip=try GameZIP(source)
        let roms=zip.entries.filter {$0.name.lowercased().hasSuffix(".nes") && !$0.name.split(separator:"/").contains(where:{$0=="__MACOSX" || $0.hasPrefix("._")})}
        let gba=zip.entries.filter {$0.name.lowercased().hasSuffix(".gba") && !$0.name.split(separator:"/").contains(where:{$0=="__MACOSX" || $0.hasPrefix("._")})}
        if !gba.isEmpty {
            guard gba.count==1,roms.isEmpty,!zip.entries.contains(where:{$0.name.lowercased().hasSuffix(".exe")}) else {throw LauncherError.message("请单独打包一份 GBA 卡带。")}
            return try importCartridge(zip.data(gba[0],maximumBytes:33554432),gba:true,name:(gba[0].name as NSString).lastPathComponent,progress:progress)
        }
        if !roms.isEmpty {
            guard roms.count==1,roms[0].size<=16*1024*1024 else {throw LauncherError.message("请每次导入只含一份 .nes ROM 的 ZIP（最大16 MiB）。")}
            guard !zip.entries.contains(where:{$0.name.lowercased().hasSuffix(".exe")}) else {throw LauncherError.message("ZIP 同时含有 PC 程序和 FC ROM，请拆分后导入。")}
            return try importCartridge(zip.data(roms[0],maximumBytes:16777216),name:(roms[0].name as NSString).lastPathComponent,progress:progress)
        }
        let variants=try identifyEntries(zip)
        let identified=variants[0]
        try FileManager.default.createDirectory(at:libraryURL,withIntermediateDirectories:true)
        let staging=libraryURL.appendingPathComponent(".import-\(UUID().uuidString)",isDirectory:true);try FileManager.default.createDirectory(at:staging,withIntermediateDirectories:true);defer {try? FileManager.default.removeItem(at:staging)}
        let copied=staging.appendingPathComponent("original.zip");FileManager.default.createFile(atPath:copied.path,contents:nil)
        let input=try FileHandle(forReadingFrom:source),output=try FileHandle(forWritingTo:copied);defer {try? input.close();try? output.close()}
        var hash=SHA256(),count:Int64=0
        while let chunk=try input.read(upToCount:4*1024*1024),!chunk.isEmpty {hash.update(data:chunk);try output.write(contentsOf:chunk);count+=Int64(chunk.count);progress(Double(count)/Double(zip.bytes)*0.2,"正在导入\(identified.0.title)…")}
        try output.synchronize();guard count==zip.bytes else {throw LauncherError.message("游戏导入中断。")}
        let id=hash.finalize().map {String(format:"%02x",$0)}.joined()
        let destination=libraryURL.appendingPathComponent(id,isDirectory:true)
        if let existing=library().first(where:{$0.id==id}) {
            if identified.0.musicMode=="wma-cache",!FileManager.default.fileExists(atPath:root(for:existing).appendingPathComponent("Music/manifest.json").path) {
                try GameWmaPreparer.prepare(zip:zip,destination:root(for:existing).appendingPathComponent("Music")) {progress(0.2+$0*0.79,"正在准备背景音乐…")}
            }
            try ensureHDEntries(existing,variants:variants)
            return existing
        }
        let archive=staging.appendingPathComponent("game.zip")
        let local=try GameZIP(copied)
        if identified.0.storedResources {try local.writeStored(to:archive) {progress(0.2+$0*0.35,"正在优化游戏资源…")}} else {try FileManager.default.moveItem(at:copied,to:archive);progress(0.55,"正在准备游戏环境…")}
        if identified.0.musicMode=="midi-cache" {try GameMusicPreparer.prepare(zip:local,destination:staging.appendingPathComponent("Music",isDirectory:true)) {progress(0.55+$0*0.44,"正在准备背景音乐…")}}
        if identified.0.musicMode=="wma-cache" {try GameWmaPreparer.prepare(zip:local,destination:staging.appendingPathComponent("Music",isDirectory:true)) {progress(0.55+$0*0.44,"正在准备背景音乐…")}}
        let bytes=(try FileManager.default.attributesOfItem(atPath:archive.path)[.size] as? NSNumber)?.int64Value ?? zip.bytes
        let game=GameArchive(id:id,profileID:identified.0.id,name:source.lastPathComponent,bytes:bytes,entries:zip.entries.count,executable:identified.1,importedAt:Date())
        try JSONEncoder().encode(game).write(to:staging.appendingPathComponent("game.json"),options:.atomic)
        if FileManager.default.fileExists(atPath:copied.path) {try FileManager.default.removeItem(at:copied)}
        try FileManager.default.moveItem(at:staging,to:destination);progress(1,"准备完成")
        do {try ensureHDEntries(game,variants:variants)} catch {try? FileManager.default.removeItem(at:destination);throw error}
        progress(1,variants.count==2 ? "已添加两个高清版入口":"准备完成")
        return game
    }
}

import AVFAudio
import AudioToolbox

enum GameMusicPreparer {
    static func prepare(zip:GameZIP,destination:URL,progress:(Double)->Void)throws {
        let files=zip.entries.filter {$0.name.lowercased().hasSuffix(".mid") && !$0.name.hasPrefix("__MACOSX/")}
        try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:true)
        guard !files.isEmpty else {try Data("[]".utf8).write(to:destination.appendingPathComponent("manifest.json"));return}
        guard let bank=Bundle.main.url(forResource:"GeneralUser-GS",withExtension:"sf2",subdirectory:"Web/music") else {throw LauncherError.message("音乐音色库缺失，请重新安装启动器。")}
        let engine=AVAudioEngine()
        let synth=AVAudioUnitMIDIInstrument(audioComponentDescription:AudioComponentDescription(componentType:kAudioUnitType_MusicDevice,componentSubType:kAudioUnitSubType_MIDISynth,componentManufacturer:kAudioUnitManufacturer_Apple,componentFlags:0,componentFlagsMask:0))
        engine.attach(synth);engine.connect(synth,to:engine.mainMixerNode,format:nil)
        var bankURL=bank as CFURL
        let status=AudioUnitSetProperty(synth.audioUnit,kMusicDeviceProperty_SoundBankURL,kAudioUnitScope_Global,0,&bankURL,UInt32(MemoryLayout<CFURL>.size))
        guard status==noErr else {throw LauncherError.message("音色库加载失败：\(status)")}
        engine.mainMixerNode.outputVolume=0.14
        try engine.enableManualRenderingMode(.offline,format:AVAudioFormat(standardFormatWithSampleRate:44100,channels:2)!,maximumFrameCount:4096)
        defer {engine.stop()}
        var manifest:[[String:Any]]=[],names=Set<String>()
        for (index,entry) in files.enumerated() {
            let midi=try zip.data(entry),source=(entry.name as NSString).lastPathComponent.lowercased()
            guard names.insert(source).inserted else {throw LauncherError.message("音乐文件同名，无法确定对应曲目。")}
            engine.stop()
            for channel in UInt8(0)..<16 {synth.sendController(123,withValue:0,onChannel:channel);synth.sendController(121,withValue:0,onChannel:channel)}
            let sequence=AVAudioSequencer(audioEngine:engine);try sequence.load(from:midi,options:[])
            let seconds=sequence.tracks.map(\.lengthInSeconds).max() ?? 0
            guard seconds>0,seconds<1200 else {throw LauncherError.message("音乐长度无效：\(source)")}
            for track in sequence.tracks {track.destinationAudioUnit=synth;track.isLoopingEnabled=false}
            sequence.prepareToPlay()
            let name=(source as NSString).deletingPathExtension+".m4a",url=destination.appendingPathComponent(name)
            do {
                let audio=try AVAudioFile(forWriting:url,settings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:44100,AVNumberOfChannelsKey:2,AVEncoderBitRateKey:128000])
                let buffer=AVAudioPCMBuffer(pcmFormat:engine.manualRenderingFormat,frameCapacity:4096)!
                try engine.start();try sequence.start()
                let frames=Int64(ceil(seconds*44100));var written:Int64=0,retries=0
                while written<frames {
                    let result=try engine.renderOffline(AVAudioFrameCount(min(4096,frames-written)),to:buffer)
                    if result == .success {
                        if let channels=buffer.floatChannelData {for c in 0..<Int(buffer.format.channelCount) {for i in 0..<Int(buffer.frameLength) {channels[c][i]=max(-0.95,min(0.95,channels[c][i]))}}}
                        try audio.write(from:buffer);written+=Int64(buffer.frameLength);retries=0
                    } else {retries+=1;guard retries<100 else {throw LauncherError.message("音乐准备失败，请重试。")}}
                }
                sequence.stop();engine.stop()
            }
            let bytes=try Data(contentsOf:url)
            manifest.append(["source":source,"output":name,"seconds":seconds,"midiSha256":SHA256.hash(data:midi).map {String(format:"%02x",$0)}.joined(),"audioSha256":SHA256.hash(data:bytes).map {String(format:"%02x",$0)}.joined()])
            progress(Double(index+1)/Double(files.count))
        }
        try JSONSerialization.data(withJSONObject:manifest,options:[.prettyPrinted,.sortedKeys]).write(to:destination.appendingPathComponent("manifest.json"),options:.atomic)
        if let license=Bundle.main.url(forResource:"GeneralUser-LICENSE",withExtension:"txt",subdirectory:"Web/music") {try FileManager.default.copyItem(at:license,to:destination.appendingPathComponent("GeneralUser-LICENSE.txt"))}
    }
}

import Foundation
import WebKit
import AVFAudio
import CryptoKit

/// Called only from ArchiveStore's detached import task. All WebKit access is main-actor isolated.
enum GameWmaPreparer {
    static func prepare(zip:GameZIP,destination:URL,progress:@escaping(Double)->Void)throws {
        precondition(!Thread.isMainThread,"WMA import preparation must not block the main thread")
        let completion=DispatchSemaphore(value:0)
        let result=WmaPreparationResult()
        Task { @MainActor in
            do {
                let decoder=try WmaImportSession()
                defer {decoder.close()}
                try await decoder.prepare(zip:zip,destination:destination,progress:progress)
                result.value = .success(())
            } catch {result.value = .failure(error)}
            completion.signal()
        }
        completion.wait()
        try (result.value ?? .failure(NSError(domain:"NukeWmaImport",code:1,userInfo:[NSLocalizedDescriptionKey:"WMA preparation did not finish"])) ).get()
    }
}
private final class WmaPreparationResult: @unchecked Sendable {var value:Result<Void,Error>?}

private final class WmaImportAssets:NSObject,WKURLSchemeHandler {
    let root:URL
    init(root:URL) {self.root=root}
    func webView(_ webView:WKWebView,start task:WKURLSchemeTask) {
        guard let url=task.request.url,url.scheme=="wma-import",url.host=="localhost",["/index.html","/nuke-wma.js","/nuke-wma-bridge.js","/nuke-wma.wasm"].contains(url.path) else {
            task.didFailWithError(URLError(.unsupportedURL));return
        }
        do {
            let file=root.appendingPathComponent(String(url.path.dropFirst()))
            let data=try Data(contentsOf:file)
            let mime=url.path.hasSuffix(".wasm") ? "application/wasm" : url.path.hasSuffix(".js") ? "application/javascript" : "text/html; charset=utf-8"
            let response=HTTPURLResponse(url:url,statusCode:200,httpVersion:"HTTP/1.1",headerFields:["Content-Type":mime,"Content-Length":String(data.count),"Cache-Control":"no-store","X-Content-Type-Options":"nosniff"] )!
            task.didReceive(response);task.didReceive(data);task.didFinish()
        } catch {task.didFailWithError(error)}
    }
    func webView(_ webView:WKWebView,stop task:WKURLSchemeTask) {}
}

@MainActor private final class WmaImportSession:NSObject,WKNavigationDelegate {
    private var webView:WKWebView!
    private var loading:CheckedContinuation<Void,Error>?
    init(bundle:Bundle = .main)throws {
        super.init()
        guard let root=bundle.resourceURL?.appendingPathComponent("Web/compat/san9/decoder"),FileManager.default.fileExists(atPath:root.appendingPathComponent("nuke-wma.wasm").path) else {
            throw failure("离线 WMA 解码组件缺失")
        }
        let config=WKWebViewConfiguration()
        config.setURLSchemeHandler(WmaImportAssets(root:root),forURLScheme:"wma-import")
        webView=WKWebView(frame:.zero,configuration:config);webView.navigationDelegate=self
    }
    private func failure(_ text:String)->Error {NSError(domain:"NukeWmaImport",code:2,userInfo:[NSLocalizedDescriptionKey:text])}
    func close() {webView?.stopLoading();webView?.navigationDelegate=nil;webView=nil}
    func webView(_ webView:WKWebView,didFinish navigation:WKNavigation!) {let pending=loading;loading=nil;pending?.resume()}
    func webView(_ webView:WKWebView,didFail navigation:WKNavigation!,withError error:Error) {let pending=loading;loading=nil;pending?.resume(throwing:error)}
    func webView(_ webView:WKWebView,didFailProvisionalNavigation navigation:WKNavigation!,withError error:Error) {let pending=loading;loading=nil;pending?.resume(throwing:error)}
    func webViewWebContentProcessDidTerminate(_ webView:WKWebView) {let pending=loading;loading=nil;pending?.resume(throwing:failure("WMA 解码进程意外退出"))}
    func webView(_ webView:WKWebView,decidePolicyFor navigationAction:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void) {
        let url=navigationAction.request.url;decisionHandler(url?.scheme=="wma-import" && url?.host=="localhost" ? .allow : .cancel)
    }
    func prepare(zip:GameZIP,destination:URL,progress:(Double)->Void)async throws {
        try FileManager.default.createDirectory(at:destination,withIntermediateDirectories:true)
        let files=zip.entries.filter {entry in
            let basename=(entry.name as NSString).lastPathComponent.lowercased()
            return basename.range(of:"^bgm_[0-9]{2}\\.wma$",options:.regularExpression) != nil
        }.sorted {$0.name.lowercased()<$1.name.lowercased()}
        guard !files.isEmpty else {throw failure("游戏 ZIP 中没有找到 WMA 背景音乐")}
        try await withCheckedThrowingContinuation {continuation in
            loading=continuation
            webView.load(URLRequest(url:URL(string:"wma-import://localhost/index.html")!))
        }
        _ = try await webView.callAsyncJavaScript("await window.NukeWmaDecoder.ready; return true;",arguments:[:],in:nil,contentWorld:.page)
        var manifest:[[String:Any]]=[],names=Set<String>()
        for (index,entry) in files.enumerated() {
            let source=(entry.name as NSString).lastPathComponent.lowercased()
            guard names.insert(source).inserted else {throw failure("背景音乐文件同名，无法确定对应曲目")}
            let input=try zip.data(entry,maximumBytes:32*1024*1024)
            let result=try await webView.callAsyncJavaScript("return window.NukeWmaDecoder.decode(input);",arguments:["input":input.base64EncodedString()],in:nil,contentWorld:.page)
            guard let info=result as? [String:Any],let rate=info["sampleRate"] as? Int,let channels=info["channels"] as? Int,let bytes=info["bytes"] as? Int,
                  [1,2].contains(channels),rate>=8000,rate<=192000,bytes>0,bytes<=256*1024*1024,bytes%(channels*2)==0 else {throw failure("WMA 音频解码结果无效")}
            let output=(source as NSString).deletingPathExtension+".m4a",url=destination.appendingPathComponent(output)
            guard let format=AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:Double(rate),channels:AVAudioChannelCount(channels),interleaved:true) else {throw failure("无法创建背景音乐格式")}
            var writer:AVAudioFile?=try AVAudioFile(forWriting:url,settings:[AVFormatIDKey:kAudioFormatMPEG4AAC,AVSampleRateKey:rate,AVNumberOfChannelsKey:channels,AVEncoderBitRateKey:128000],commonFormat:.pcmFormatInt16,interleaved:true)
            var offset=0
            while offset<bytes {
                let count=min(524288,bytes-offset)
                let encoded=try await webView.callAsyncJavaScript("return window.NukeWmaDecoder.chunk(offset,size);",arguments:["offset":offset,"size":count],in:nil,contentWorld:.page)
                guard let base64=encoded as? String,let pcm=Data(base64Encoded:base64),pcm.count==count else {throw failure("背景音乐分块传输失败")}
                let frames=AVAudioFrameCount(count/(channels*2))
                guard let buffer=AVAudioPCMBuffer(pcmFormat:format,frameCapacity:frames),let destinationBytes=buffer.mutableAudioBufferList.pointee.mBuffers.mData else {throw failure("无法创建音乐缓冲")}
                buffer.frameLength=frames
                pcm.withUnsafeBytes {raw in if let base=raw.baseAddress {memcpy(destinationBytes,base,count)}}
                try writer?.write(from:buffer)
                offset+=count
                progress((Double(index)+Double(offset)/Double(bytes))/Double(files.count))
            }
            writer=nil // Close/flush AAC before hashing it.
            _ = try await webView.callAsyncJavaScript("window.NukeWmaDecoder.free(); return true;",arguments:[:],in:nil,contentWorld:.page)
            let audio=try Data(contentsOf:url)
            let sourceHash=SHA256.hash(data:input).map {String(format:"%02x",$0)}.joined()
            let audioHash=SHA256.hash(data:audio).map {String(format:"%02x",$0)}.joined()
            manifest.append(["source":source,"output":output,"sourceSha256":sourceHash,"audioSha256":audioHash,"sampleRate":rate,"channels":channels,"frames":bytes/(channels*2)])
            progress(Double(index+1)/Double(files.count))
        }
        try JSONSerialization.data(withJSONObject:manifest,options:[.sortedKeys]).write(to:destination.appendingPathComponent("manifest.json"),options:.atomic)
    }
}
