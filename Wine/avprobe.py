"""Silent guest test using Node 24, two development roots and an i386 probe."""
import base64,json,subprocess,sys,tempfile,zipfile
from pathlib import Path
rt,modified,probe=map(Path,sys.argv[1:])
members=['lib/ld-linux.so.2','lib/libm.so.6','lib/libpthread.so.0','lib/libc.so.6','lib/libdl.so.2','usr/local/lib/libavutil.so.56.70.100']
harness="""
process.on('uncaughtException',e=>{console.error(e.stack);process.exit(2)});
globalThis.document={title:'',getElementById:()=>null};
globalThis.AudioContext=class {};
var Module={
 print:line=>{
  console.log(line);
  if(line.includes('[NUKE_PROCESS_EXIT]')&&line.includes('code=0 exe=/avtest '))setImmediate(()=>process.exit(0));
 },
 arguments:['-nosound','-novideo','-root','/root','/avtest'],
 preRun:[()=>{
  for(const [name,data] of Object.entries(guestFiles)){
   const p='/root/'+name;
   FS.mkdirTree(p.slice(0,p.lastIndexOf('/')));
   FS.writeFile(p,Buffer.from(data,'base64'));
   FS.chmod(p,511);
  }
 }],
 wasmBinary:require('fs').readFileSync(wasmFile),
 onExit:code=>process.exit(code)
};
"""
for name in [rt/'wine-root.zip',modified]:
 with zipfile.ZipFile(name) as z:
  files={k:base64.b64encode(z.read(k)).decode() for k in members}
 files['avtest']=base64.b64encode(probe.read_bytes()).decode()
 js='const guestFiles='+json.dumps(files)+',wasmFile='+json.dumps(str((rt/'boxedwine.wasm').resolve()))+';\n'
 with tempfile.TemporaryDirectory() as tmp:
  script=Path(tmp)/'avprobe.cjs'
  script.write_text(js+harness+(rt/'boxedwine.js').read_text())
  p=subprocess.run(['node',str(script)],timeout=15,capture_output=True)
 log=(p.stdout+p.stderr).decode(errors='replace')
 lines=[s for s in log.splitlines() if s.startswith('AVTEST 3688036 ')]
 if p.returncode or 'code=0 exe=/avtest ' not in log or len(lines)!=1 or ('zig cc' in lines[0])!=(name==modified):
  raise RuntimeError(log[-350:])
 print(name.name,lines[0][:110],p.returncode)
