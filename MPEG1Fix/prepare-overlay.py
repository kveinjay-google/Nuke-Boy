from pathlib import Path
from PySquashfsImage import SquashFsImage
import hashlib,json
r=Path(__file__).parent
expected={entry['file']:entry['sha256'] for entry in json.loads((r/'verified-inputs.json').read_text())}
selection={'gst-plugins-bad':['libgstmpegpsdemux.so','libgstvideoparsersbad.so','libgstcodecparsers-1.0.so.0.1602.0'],'gst-plugins-good':['libgstaudioparsers.so'],'libmpeg2':['libmpeg2.so.0.1.0']}
for package,names in selection.items():
 p=r/(package+'.tcz');assert hashlib.file_digest(p.open('rb'),'sha256').hexdigest()==expected[p.name]
 image=SquashFsImage.from_file(p);found=set()
 try:
  for n in image.root.riter():
   if n.is_file and n.name in names:
    target=r/'overlay'/str(n.path).lstrip('/');target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(n.read_bytes());found.add(n.name)
 finally:image.close()
 assert found==set(names),(package,found)
