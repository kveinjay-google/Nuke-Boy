"""Fetch pinned source and SDK packages, optionally from a verified offline cache."""
import json,sys,hashlib,subprocess
from pathlib import Path
r=Path(__file__).resolve().parent
items=json.loads((r/'verified-inputs.json').read_text())
items.append(dict(url='https://boxedwine.org/v2/48/TinyCore15Wine11.0-web.zip',file='wine-root-before54.zip',sha256=json.loads((r.parent/'Wine/media.json').read_text())['original']))
for item in items:
    n=item['file']
    if not n.endswith(('.tar.xz','.tcz','.zip')):continue
    p=r/n
    url=item['url'].replace('http://tinycorelinux.net/','https://distro.ibiblio.org/tinycorelinux/')
    if p.exists():data=p.read_bytes()
    elif len(sys.argv)>1:data=(Path(sys.argv[1])/n).read_bytes()
    else:data=subprocess.check_output(['curl','--proto','=https','--proto-redir','=https','--retry','2','-fsSL','--max-time','240',url])
    if hashlib.sha256(data).hexdigest()!=item['sha256']:raise ValueError(n)
    if not p.exists():p.write_bytes(data)
    print(n)
