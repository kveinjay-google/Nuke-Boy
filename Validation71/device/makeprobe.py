import base64,json,sys,zipfile
from pathlib import Path
app,probe,tone=map(Path,sys.argv[1:])
rt=app/'Web/runtime'
def enc(b):return base64.b64encode(b).decode()
with zipfile.ZipFile(rt/'wine-root.zip') as z:
 files={n:enc(z.read(n)) for n in ['lib/ld-linux.so.2','lib/libm.so.6','lib/libpthread.so.0','lib/libc.so.6','lib/libdl.so.2','usr/local/lib/libavutil.so.56.70.100']}
 for n in json.loads((Path(__file__).resolve().parents[2]/"Wine/public-base.json").read_text())["libraries"]:files[n]=enc(z.read(n))
files['avtest']=enc(probe.read_bytes())
(app/'probe.html').write_text('''<!doctype html><meta charset=utf-8><script src="Web/compat/san9/decoder/nuke-wma.js"></script><script src="probe.js"></script>''')
(app/'probe.js').write_text('const files='+json.dumps(files)+', tone="'+enc(tone.read_bytes())+'", wma="'+enc((app/'Web/compat/san9/decoder/nuke-wma.wasm').read_bytes())+'", core="'+enc((rt/'boxedwine.wasm').read_bytes())+'";\n'+'''
const report=x=>webkit.messageHandlers.probe.postMessage(String(x));
window.onerror=(e,u,l)=>report(e+" at "+l);
window.onunhandledrejection=e=>report(e.reason);
const bin=s=>Uint8Array.from(atob(s),c=>c.charCodeAt(0));
var Module;
(async()=>{
report("begin");
const m=await createNukeWmaModule({wasmBinary:bin(wma)});
for(const data of [bin(tone),new Uint8Array(1024)]){
 const p=m._malloc(data.length);m.HEAPU8.set(data,p);
 const r=m._nuke_decode(p,data.length);m._free(p);
 if(r<0) report(m.UTF8ToString(m._nuke_error()));
 else {
 const n=m._nuke_output_bytes(),ptr=m._nuke_output_ptr();
 const pcm=m.HEAPU8.slice(ptr,ptr+n);
 report("PCM "+n+" "+m._nuke_sample_rate()+" "+m._nuke_channels()+" "+Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256",pcm)),b=>b.toString(16).padStart(2,"0")).join(""));
 m._nuke_free();
 }
}
Module={print:report,printErr:report,wasmBinary:bin(core),arguments:['-nosound','-novideo','-root','/root','/avtest'],preRun:[()=>{
for(const [name,data] of Object.entries(files)){
const p='/root/'+name;FS.mkdirTree(p.slice(0,p.lastIndexOf('/')));FS.writeFile(p,bin(data));FS.chmod(p,511);
}
}]};
const s=document.createElement("script");s.src="Web/runtime/boxedwine.js";document.head.append(s);
})();
''')
