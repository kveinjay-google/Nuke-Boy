from pathlib import Path
import zipfile,shutil,hashlib,json,sys
r=Path(__file__).parent;web=Path('work/NukeBoyRelease/FJTX4Launcher/Web');target=web/'runtime/wine-root.zip';original=r/'wine-root-before54.zip'
if not original.exists():shutil.copy2(target,original)
overlay=r/'overlay'
for alias,destination in [('libgstcodecparsers-1.0.so.0','libgstcodecparsers-1.0.so.0.1602.0'),('libmpeg2.so.0','libmpeg2.so.0.1.0')]:
 for d in ['usr/local/lib','usr/lib']:
  p=overlay/d/(alias+'.link');p.parent.mkdir(parents=True,exist_ok=True);p.write_text('/usr/local/lib/'+destination)
files={str(p.relative_to(overlay)):p.read_bytes() for p in overlay.rglob('*') if p.is_file()}
probe='--probe' in sys.argv
if probe:
 for p in (r/'probe-overlay').rglob('*'):
  if p.is_file():files[str(p.relative_to(r/'probe-overlay'))]=p.read_bytes()
new=r/('wine-root-probe54.zip' if probe else 'wine-root-mpeg54.zip')
with zipfile.ZipFile(original) as src,zipfile.ZipFile(new,'w',compression=zipfile.ZIP_DEFLATED,compresslevel=6) as dest:
 for info in src.infolist():
  assert info.filename not in files,'Unexpected replacement: '+info.filename
  dest.writestr(info,src.read(info))
 for name,data in sorted(files.items()):
  info=zipfile.ZipInfo(name,(2026,12,4,0,0,0));info.compress_type=zipfile.ZIP_DEFLATED;info.external_attr=(0o100755 if '.so' in name and not name.endswith('.link') or '/bin/' in name else 0o100644)<<16;dest.writestr(info,data)
with zipfile.ZipFile(original) as src,zipfile.ZipFile(new) as dest:
 assert dest.testzip() is None
 for info in src.infolist():assert src.read(info)==dest.read(info.filename)
print('added',len(files),'bytes',sum(map(len,files.values())),new,flush=True)
shutil.copy2(new,target)
(r/('probe-files.json' if probe else 'runtime-files.json')).write_text(json.dumps({n:{'bytes':len(d),'sha256':hashlib.sha256(d).hexdigest()} for n,d in files.items()},indent=2))
