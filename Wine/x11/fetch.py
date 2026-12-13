from pathlib import Path
import hashlib,json,subprocess
root=Path(__file__).resolve().parent
for n,digest in json.loads((root/'sources.json').read_text()).items():
    rev,name=n.split('/')
    dst=root/n
    dst.parent.mkdir(exist_ok=True)
    url=f'https://raw.githubusercontent.com/danoon2/Boxedwine/{rev}/tools/x11/{name}'
    data=dst.read_bytes() if dst.exists() else subprocess.check_output(['curl','--proto','=https','--proto-redir','=https','-fsSL','--max-time','45','--retry','2',url])
    if hashlib.sha256(data).hexdigest()!=digest:raise ValueError(n)
    if not dst.exists():dst.write_bytes(data)
