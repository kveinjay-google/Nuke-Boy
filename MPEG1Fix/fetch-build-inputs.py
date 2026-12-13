from pathlib import Path
import subprocess,json,concurrent.futures,hashlib
r=Path(__file__).parent
def curl(url,path):
 if not path.exists():subprocess.run(['curl','-fsSL','--connect-timeout','10','--max-time','120',url,'-o',str(path)],check=True)
 return {'file':path.name,'url':url,'sha256':hashlib.file_digest(path.open('rb'),'sha256').hexdigest(),'bytes':path.stat().st_size}
curl('https://ziglang.org/download/index.json',r/'zig-index.json');zig=json.loads((r/'zig-index.json').read_text())['0.13.0']['aarch64-macos']
inputs=[(zig['tarball'],'zig.tar.xz')]
for p in ['glib2-dev','gstreamer-dev','gst-plugins-base-dev','libmpeg2-dev','mpg123-dev']:
 inputs.append((('http://tinycorelinux.net/15.x/x86/tcz/' if p=='gstreamer-dev' else 'https://distro.ibiblio.org/tinycorelinux/15.x/x86/tcz/')+p+'.tcz',p+'.tcz'))
for p in ['good','bad','ugly']:
 n='gst-plugins-'+p+'-1.16.2.tar.xz';inputs.append(('https://gstreamer.freedesktop.org/src/gst-plugins-'+p+'/'+n,n))
inputs.append(('https://distfiles.macports.org/libmpeg2/libmpeg2-0.5.1.tar.gz','libmpeg2-0.5.1.tar.gz'))
with concurrent.futures.ThreadPoolExecutor(max_workers=5) as pool:
 futures=[pool.submit(curl,u,r/n) for u,n in inputs];result=[]
 for f in futures:
  try:result.append(f.result())
  except Exception as e:result.append({'error':str(e)})
(r/'build-inputs.json').write_text(json.dumps(result,indent=2));assert hashlib.file_digest((r/'zig.tar.xz').open('rb'),'sha256').hexdigest()==zig['shasum'];print(json.dumps(result,indent=2))
