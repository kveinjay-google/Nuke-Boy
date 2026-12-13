from pathlib import Path
import urllib.request,concurrent.futures,hashlib,json,subprocess
r=Path(__file__).parent
names=['gst-plugins-bad','gst-plugins-good','gst-plugins-ugly','libmpeg2']
def fetch(name):
 out=[]
 for suffix in ['.tcz','.tcz.md5.txt','.tcz.dep']:
  u='https://distro.ibiblio.org/tinycorelinux/15.x/x86/tcz/'+name+suffix
  try:
   p=r/(name+suffix);subprocess.run(['curl','-fsSL','--connect-timeout','10','--max-time','40',u,'-o',str(p)],check=True);data=p.read_bytes();out.append({'url':u,'file':p.name,'bytes':len(data),'sha256':hashlib.sha256(data).hexdigest()})
  except Exception as e:out.append({'url':u,'error':str(e)})
 return out
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:result=list(pool.map(fetch,names))
(r/'downloads.json').write_text(json.dumps(result,indent=2));print(json.dumps(result,indent=2))
