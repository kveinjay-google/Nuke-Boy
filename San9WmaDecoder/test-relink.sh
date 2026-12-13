#!/bin/bash
# Use only on a disposable, freshly built copy.
set -euo pipefail
cd "$(dirname "$0")"
source ../emsdk/emsdk_env.sh >/dev/null 2>&1
test ! -e baseline
test -f dist/nuke-wma.wasm
cp -R dist baseline
python3 - <<'PY'
from pathlib import Path
p=Path('ffmpeg-6.1.2/libavutil/error.c')
s=p.read_text()
marker='"Invalid data found when processing input"'
assert s.count(marker)==1
p.write_text(s.replace(marker,'"RELINKED Invalid data found when processing input"'))
PY
make -C ffmpeg-6.1.2 -j2 libavutil/libavutil.a >&2
bash build-adapter.sh
node verify.cjs "$1"
