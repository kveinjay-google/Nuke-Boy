"""Assemble the pinned device guest from the verified public base."""
import hashlib,json,sys,zipfile
from pathlib import Path
here=Path(__file__).resolve().parent
manifest=json.loads((here/'media.json').read_text())
base,overlay,bridge,dsound,out=map(Path,sys.argv[1:])
def checked(path,expected):
    data=path.read_bytes()
    if hashlib.sha256(data).hexdigest()!=expected:raise ValueError(path)
    return data
release=json.loads((here/'public-base.json').read_text())
checked(base,release['sha256'])
manifest['changedOrAdded'].update({
    'usr/local/lib/gstreamer-1.0/libgstmpeg2dec.so':'269c6bb34652b61c41b21e6db34c13398a726a992c11d9cac70e8b2be46f27fa',
    'usr/local/lib/gstreamer-1.0/libgstmpg123.so':'b62c0140d6f4dd5e17014bbbeac7800a8f18fe74bc7835586f0ebbf699d0167f'
})
changes={}
for name,digest in manifest['changedOrAdded'].items():
    src=overlay/name
    if name.endswith('/libgstmpeg2dec.so'):src=bridge
    if name.endswith('/dsound.dll.so'):src=dsound
    if name.endswith('.link'):
        target='libmpeg2.so.0.1.0' if 'libmpeg2' in name else 'libgstcodecparsers-1.0.so.0.1602.0'
        data=('/usr/local/lib/'+target).encode()
        if hashlib.sha256(data).hexdigest()!=digest:raise ValueError(name)
        changes[name]=data
    else:
        changes[name]=checked(src,digest)
for name,item in release['libraries'].items():
    changes[name]=checked(here/'x11/built'/item['name'],item['sha256'])
omit=set(release['omit'])
with zipfile.ZipFile(base) as src, zipfile.ZipFile(out,'x') as dest:
    if not omit.issubset(src.namelist()):raise ValueError('base file inventory changed')
    for i in src.infolist():
        if i.filename in omit:continue
        data=changes.pop(i.filename,None)
        dest.writestr(i,src.read(i) if data is None else data)
    for name,data in sorted(changes.items()):
        i=zipfile.ZipInfo(name,(2026,12,4,0,0,0))
        i.external_attr=(0o100644 if name.endswith('.link') else 0o100755)<<16
        dest.writestr(i,data,compress_type=8)
print(hashlib.sha256(out.read_bytes()).hexdigest())
checked(out,release['assembled'])
