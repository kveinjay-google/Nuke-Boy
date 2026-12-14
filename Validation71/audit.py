from pathlib import Path
import json,io,re,zipfile,hashlib,zlib,plistlib
base=Path(__file__).resolve().parent
import sys
work=base.parent
project=work/'NukeBoyRelease'
app=Path(sys.argv[1])
if not __debug__:raise SystemExit("Run without -O")
assert plistlib.loads((app/'Info.plist').read_bytes())['CFBundleVersion']=='73'
def sha(d):return hashlib.sha256(d).hexdigest()
source=(project/'FJTX4Launcher/ArchiveStore.swift').read_text()
chips={int(c,16) for c in re.findall(r'\("[^"]+",0x\w+,0x(\w+)',source)}
chips.update([0x91b64be3,0x94416d67,0xc2ea0cfd,0x9036d879,0x5a86cff2])
names=set(re.findall(r'\("([^"]+)",0x',source))|set('neogeo.zip sm1.sm1 sp-s3.sp1 sfix.sfix 000-lo.lo pacman.zip mslug.zip dino.zip wof.zip dynwar.zip game.zip fixture.zip game.json saves.json probe.bin testflight.ipa'.split())
names.update(re.findall(r'executableName:"([^"]+)"',source))
names={n.lower() for n in names}
allowed=['Web/legal/FBNeo-source.zip','Web/runtime/wine-root.zip','Web/overlay/traditional-fonts.zip']
# Check named chip records in upstream drivers by size AND checksum.
roms=set()
for driver in (work/'Arcade/iphoneos/src/burn/drv').rglob('*.cpp'):
 for size,crc in re.findall(rb'\{\s*"[^"\n]+"\s*,\s*(0x[\da-fA-F]+|[1-9]\d*)\s*,\s*0x([\da-fA-F]{8})\s*,\s*BRF_',driver.read_bytes()):
  if int(crc,16):roms.add((int(size,0),int(crc,16)))
assert len(roms)>1000
records=[];issues=[];archives=[];codec=[]
def inspect(n,d,depth=0):
 p=Path(n.split('!')[-1]);key=p.name.lower()
 records.append(dict(path=n,bytes=len(d),sha256=sha(d)))
 shader=key.startswith('catmull-rom-') and sha(d) in {'18e89f829f4c82d5b1e0d1fa9b41d6698cf3fbd2d45ef8abb9f6d7a2452c9426','dfb3eaade1a03e6994769d999afb4cace2201aeca96cef89e353704ccea273a1'}
 if key in names or p.suffix.lower() in {'.rom','.bios','.nes','.fds','.unf','.unif','.iso','.cue','.chd','.pck','.sav','.state','.7z','.rar','.ips','.bin','.gba','.gb','.sfc','.gen','.smc','.gblorb','.pak','.neo','.n64','.img'} or not shader and re.search(r'(^|[-_.])(bios|fixture|roms?|test-[a-z]+)([-_.]|$)',key) or d.startswith((b'NES\x1a',b'FDS\x1a',b'MComprHD',b'7z\xbc\xaf\x27\x1c',b'Rar!')) or zlib.crc32(d) in chips or (len(d),zlib.crc32(d)) in roms:issues.append(n)
 if key.startswith(('libavcodec.so.','libavutil.so.')) and d.startswith(b'\x7fELF'):
  codec.append([n]+[s.decode() for s in re.findall(rb'[ -~]{15,}',d) if b'--enable-' in s or b'license: ' in s])
 if key.endswith('.zip') or d.startswith(b'PK\x03\x04'):
  if (depth==0 and n not in allowed) or (depth>0 and key!='shader-package.zip') or depth>=3:issues.append('unexpected archive '+n)
  if depth>=3:return
  with zipfile.ZipFile(io.BytesIO(d)) as z:
   archives.append([n,len(z.infolist())])
   for item in z.infolist():
    if not item.is_dir():inspect(n+'!'+item.filename,z.read(item),depth+1)
for f in sorted(app.rglob('*')):
 if f.is_file():inspect(str(f.relative_to(app)),f.read_bytes())
legal=app/'Web/legal'
linked=re.findall(r'"([^"]+.txt)"',(project/'FJTX4Launcher/App.swift').read_text().split('private struct NukeLegalView:View')[1].split('var body:')[0])
for f in (project/'FJTX4Launcher/Web/legal').glob('*.txt'):
 if f.name not in linked or f.read_bytes()!=(legal/f.name).read_bytes():issues.append('notice '+f.name)
notice='FBNeo-Linking-Exception.txt'
assert notice in linked
for f in (project/'FJTX4Launcher').iterdir():
 if f.suffix in ('.swift','.c','.h','.mm'):
  assert notice in f.read_text().splitlines()[0] and f.name in (legal/notice).read_text()
with zipfile.ZipFile(legal/'FBNeo-source.zip') as package:
    members=package.namelist()
    assert len(set(members))==len(members)
    assert all(not Path(n).is_absolute() and '..' not in Path(n).parts for n in members)
    deps=json.loads(package.read('dependencies.json'))
    assert len(deps)==131
    for group in deps.values():
        for dep in group:
            assert package.read('Arcade/iphoneos/'+dep)==(work/'Arcade/iphoneos'/dep).read_bytes(),dep
    assert package.read('Arcade/iphoneos/src/license.txt')==(legal/'FBNeo.txt').read_bytes()
assert (legal/'FBNeo.txt').read_bytes()==(work/'Arcade/iphoneos/src/license.txt').read_bytes()

assert b'FBNeo' in (app/'FJTX4Launcher').read_bytes()
for name,expected in json.loads((work/'Boxedwine/sha256.json').read_text()).items():
 data=(app/'Web/runtime'/name).read_bytes()
 assert sha(data)==expected and b'/Users/' not in data
pins=json.loads((base/'supplement.json').read_text())
for name in ['koeiwma.dll','decoder/nuke-wma.wasm']:
 path='Web/compat/san9/'+name
 assert sha((app/path).read_bytes())==pins['NukeBoyRelease/FJTX4Launcher/'+path]
assert len(chips)>=70
print(json.dumps(dict(files=len(records),archives=archives,chipCRCs=len(chips),driverSizeCRCs=len(roms),licenseLinks=len(linked),issues=issues),indent=2))
assert not issues
spec=json.loads((work/'Wine/public-base.json').read_text())
guest=app/'Web/runtime/wine-root.zip'
if sha(guest.read_bytes())!=spec['assembled']:raise ValueError('Unexpected guest archive')
with zipfile.ZipFile(guest) as z:
    if set(spec['omit']).intersection(z.namelist()):raise ValueError('Unexpected guest utility')
    for name,record in spec['libraries'].items():
        if sha(z.read(name))!=record['sha256']:raise ValueError(name)
