"""Build an offline license index from verified public source archives."""
import hashlib,json,re,subprocess,sys
from pathlib import Path
root=Path(__file__).resolve().parent
cache=Path(sys.argv[1])
out=Path(sys.argv[2])
special={'glu-':'include/GL/glu.h','attr-':'libattr/attr_copy_action.c','acl-':'libacl/acl_init.c'}
extras={'freetype-':['docs/FTL.TXT'],'libjpeg-turbo-':['README.ijg']}
texts={}
index=[]
for key,meta in sorted(json.loads((root/'inputs.json').read_text()).items()):
    p=cache/key
    if '.tar.' not in p.name or key.startswith('historical/') or p.name.startswith('squashfs'):continue
    if hashlib.sha256(p.read_bytes()).hexdigest()!=meta['sha256']:raise ValueError(key)
    paths=subprocess.check_output(['tar','tf',p],text=True).splitlines()
    selected=[n for n in paths if n.count('/')==1 and re.fullmatch('(?:COPYING|COPYRIGHT|LICEN[CS]ES?|NOTICE)(?:[.].*|v[23])?',n.split('/')[1],re.I)]
    headers=[]
    if p.name=="glib-2.78.4.tar.xz":selected=["glib-2.78.4/LICENSES/LGPL-2.1-or-later.txt"]
    for prefix,name in special.items():
        if p.name.startswith(prefix):headers.extend(n for n in paths if n.endswith('/'+name))
    for prefix,names in extras.items():
        if p.name.startswith(prefix):selected.extend(n for n in paths if n.split('/',1)[-1] in names)
    if not selected+headers:raise ValueError(p)
    ids=[]
    for n in sorted(set(selected+headers)):
        raw=subprocess.check_output(['tar','xOf',p,n])
        if n in headers:
            if not raw.startswith(b'/*') or b'*/' not in raw:raise ValueError(n)
            raw=raw[:raw.index(b'*/')+2]
        if not raw.strip() or b'\0' in raw:raise ValueError(n)
        try:text=raw.decode()
        except UnicodeDecodeError:text=raw.decode('latin1')
        number=texts.setdefault(text,len(texts)+1)
        ids.append(f'{n.split("/",1)[1]} [{number}]')
    index.append(p.name+'   '+'   '.join(ids))
result='NUKE BOY · 运行库许可索引\n\n按源码包列出上游许可文件。方括号中的编号对应下方全文。上游包的多种许可可能适用于不同模块。\nhttps://github.com/kveinjay-google/Nuke-Boy/blob/main/Wine/inputs.json\n\n'+'\n'.join(index)
for text,i in texts.items():result+=f'\n\n[{i}]\n\n'+text
out.write_text(result,encoding='utf-8')
print(len(index),'archives',len(texts),'texts',hashlib.sha256(out.read_bytes()).hexdigest())
