"""Fetch pinned source candidates or check an existing directory. Never executes inputs."""
import argparse,hashlib,json,subprocess,tempfile
from pathlib import Path
p=argparse.ArgumentParser(description=__doc__)
p.add_argument('directory',type=Path)
p.add_argument('--check',action='store_true')
p.add_argument('--graphics',action='store_true',help='Select v59 graphics sources instead of the Tiny Core ledger')
args=p.parse_args()
items=json.loads(Path(__file__).with_name('graphics.json' if args.graphics else 'inputs.json').read_text())
for name,item in items.items():
 path=args.directory/name
 if not path.resolve().is_relative_to(args.directory.resolve()):raise ValueError(name)
 def check(f):
  if f.stat().st_size!=item['bytes'] or hashlib.sha256(f.read_bytes()).hexdigest()!=item['sha256']:raise ValueError(name)
 if path.exists() or args.check:
  check(path)
  continue
 path.parent.mkdir(parents=True,exist_ok=True)
 with tempfile.TemporaryDirectory(dir=path.parent) as t:
  f=Path(t)/'download'
  subprocess.run(['curl','--proto','=https','--proto-redir','=https','-fsSL','--retry','2','--max-time','300','-o',str(f),'--',item['url']],check=True)
  check(f)
  f.rename(path)
print(len(items),'verified')
