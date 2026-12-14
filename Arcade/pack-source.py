"""Collect the FBNeo iOS subset from a completed, non-incremental build."""
import sys,zipfile,hashlib,subprocess,collections,shlex,json
from pathlib import Path
if not __debug__:raise SystemExit('run without -O')
here=Path(__file__).resolve().parent
arcade=Path(sys.argv[1]).resolve()
tree=arcade/'iphoneos'
lib=tree/'src/burner/libretro'
def sha(data):return hashlib.sha256(data).hexdigest()
accepted={line.split()[0] for line in (here/'sources.sha256').read_text().splitlines() if line.endswith('.tgz')}
assert sha((arcade/'fb.tgz').read_bytes()) in accepted, 'Unverified FBNeo archive'
objects=sorted(tree.rglob('*.o'))
listed=subprocess.check_output(['ar','t',arcade/'iphoneos.a'],text=True).splitlines()
assert objects and collections.Counter(p.name for p in objects)==collections.Counter(n for n in listed if not n.startswith('__.SYMDEF'))
files=set()
manifest={}
for obj in objects:
 deps=obj.with_suffix('.d').read_text().replace('\\\n',' ')
 paths=[]
 for dep in shlex.split(deps.split(':',1)[1].splitlines()[0]):
  if dep.startswith('/Applications/Xcode.app/') and '/SDKs/' in dep:continue
  p=(lib/dep).resolve()
  assert p.is_file() and p.is_relative_to(tree),p
  files.add(p)
  paths.append(p.relative_to(tree).as_posix())
 assert paths and any(Path(p).stem==obj.stem for p in paths),obj
 manifest[obj.relative_to(tree).as_posix()]=paths
files.update(lib.glob('Makefile*'))
files.update((tree/'src/dep/scripts').glob('*.pl'))
files.update([tree/'LICENSE.md',tree/'src/license.txt',tree/'gamelist.txt'])
for path in ('src/burner/libretro/Makefile.nuke','src/dep/generated/driverlist.h','gamelist.txt'):
 assert (tree/path).read_bytes()==(here/'reference'/path).read_bytes()
 files.add(tree/path)
with zipfile.ZipFile(sys.argv[2],'w') as z:
 def add(name,data):
  i=zipfile.ZipInfo(name)
  z.writestr(i,data,compress_type=8)
 for p in sorted(files):
  add('Arcade/iphoneos/'+p.relative_to(tree).as_posix(),p.read_bytes())
 for n in ('build-core.sh','EXCEPTION.txt','Private.xcconfig'):
  add('Arcade/'+n,(here/n).read_bytes())
 add('dependencies.json',json.dumps(manifest,indent=2,sort_keys=True).encode())
 add('README.txt',b'FinalBurn Neo libretro/FBNeo 0f5d20dc8d202b508f188aeb3a84da2467d95ac8. NUKE BOY iOS CPS/Neo Geo subset. See Arcade/iphoneos/src/license.txt and LICENSE.md. Rebuild on macOS with Xcode: cd Arcade && bash build-core.sh iphoneos. Changes: Makefile.nuke, generated driver list and game list. This archive covers the arcade subset only.\n')
print(len(objects),'object files;',len(files),'source/build files')
