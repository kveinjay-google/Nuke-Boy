from pathlib import Path
from PySquashfsImage import SquashFsImage
import tarfile,zipfile
r=Path(__file__).parent;sdk=r/'sdk'
for name in ['glib2-dev','gstreamer-dev','gst-plugins-base-dev','libmpeg2-dev','mpg123-dev']:
 p=r/(name+'.tcz')
 if not p.exists():print('missing',name);continue
 image=SquashFsImage.from_file(p)
 for node in image.root.riter():
  dest=sdk/str(node.path).lstrip('/')
  if node.is_file:dest.parent.mkdir(parents=True,exist_ok=True);dest.write_bytes(node.read_bytes())
 image.close()
for name in ['gst-plugins-good-1.16.2','gst-plugins-ugly-1.16.2']:
 with tarfile.open(r/(name+'.tar.xz')) as t:t.extractall(r/'sources',filter='data')
with zipfile.ZipFile('work/NukeBoyRelease/FJTX4Launcher/Web/runtime/wine-root.zip') as z:
 for name in z.namelist():
  if name.startswith('usr/local/lib/') and '/' not in name[len('usr/local/lib/'):] and '.so' in name and not name.endswith('/'):
   p=sdk/name
   if name.endswith('.link'):
    p=sdk/name[:-5];target=z.read(name).decode().strip().rstrip('\x00');target=target if not target.startswith('/') else str((sdk/target.lstrip('/')).resolve())
    p.parent.mkdir(parents=True,exist_ok=True)
    if not p.exists() and not p.is_symlink():p.symlink_to(target)
   else:p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(z.read(name))
