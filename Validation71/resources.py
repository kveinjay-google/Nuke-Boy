"""Materialize public resources. Verify exact historical bytes before writing."""
from pathlib import Path
import io,json,zipfile,hashlib,subprocess
here=Path(__file__).resolve().parent
pins=json.loads((here/'supplement.json').read_text())
prefix='NukeBoyRelease/FJTX4Launcher/Web/'
root=here.parent/prefix
def store(name,data):
    if hashlib.sha256(data).hexdigest()!=pins[prefix+name]:raise ValueError(name)
    dst=root/name
    dst.parent.mkdir(exist_ok=True,parents=True)
    if dst.exists():
        if dst.read_bytes()!=data:raise ValueError(dst)
    else:
        with dst.open('xb') as f:f.write(data)
    print('Verified',name)
b=io.BytesIO()
with zipfile.ZipFile(b,'w') as archive:
    for n in ['NativeFonts/NotoSansCJKtc-Regular.otf','legal/Noto-OFL.txt']:
        entry=zipfile.ZipInfo('home/username/.wine/drive_c/windows/Fonts/'+Path(n).name,(2026,1,1,0,0,0))
        entry.create_system=3
        archive.writestr(entry,(root/n).read_bytes(),compress_type=8,compresslevel=6)
store('overlay/traditional-fonts.zip',b.getvalue())
for name,url in {
    'runtime/wine-overlay.zip':'https://www.boxedwine.org/boxedwine/apps/wine1.7.55-v8-min-online.zip',
    'music/GeneralUser-GS.sf2':'https://raw.githubusercontent.com/mrbumpy409/GeneralUser-GS/684543d5e5efaef08d02be50dcda8d552478fa60/GeneralUser-GS.sf2'
}.items():
    p=root/name
    store(name,p.read_bytes() if p.exists() else subprocess.check_output(['curl','-fsSL','--proto','=https','--proto-redir','=https','--retry','2','--max-time','180',url]))
