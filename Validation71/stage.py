"""Run inside an independent checkout with a mirror of the supplementary inputs."""
import argparse
import hashlib
import json
import shutil
from pathlib import Path

cli = argparse.ArgumentParser()
cli.add_argument("mirror", type=Path)
cli.add_argument("--check-only", action="store_true")
args = cli.parse_args()
here = Path(__file__).resolve().parent
pins = json.loads((here / "supplement.json").read_text())

def checked(root, name):
    path = root.resolve() / name
    if ".." in Path(name).parts or Path(name).is_absolute() or path.resolve() != path:
        raise ValueError(name)
    return path

def verify(path, digest):
    h = hashlib.sha256()
    with path.open("rb") as data:
        for chunk in iter(lambda: data.read(1048576), b""):
            h.update(chunk)
    if h.hexdigest() != digest:
        raise ValueError(f"Unexpected SHA256 for {path}")

pending = []
for name, digest in pins.items():
    src = checked(args.mirror, name)
    verify(src, digest)
    if not args.check_only:
        dst = checked(here.parent, name)
        if dst.exists():
            verify(dst, digest)
        else:
            pending.append((src, dst, digest))
for src, dst, digest in pending:
    dst.parent.mkdir(parents=True, exist_ok=True)
    with src.open("rb") as data, dst.open("xb") as target:
        shutil.copyfileobj(data, target)
    verify(dst, digest)
print(f"Verified {len(pins)} inputs, staged {len(pending)}")
