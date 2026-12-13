"""Verify the latest completed run from each devicectl copy of Documents/probe.txt."""
from pathlib import Path
import json,sys
def read(path,modified):
    log=Path(path).read_text().rsplit("begin\n",1)[-1].splitlines()
    if "X11 loaded 7" not in log:raise ValueError("guest X11 load")
    config,=[l for l in log if l.startswith('AVTEST 3688036 ')]
    marker='RELINKED ' if modified else ''
    if marker+'Invalid data found when processing input' not in log: raise ValueError('WMA marker')
    if ("--cc='zig cc " if modified else "--cc='gcc -m32'") not in config: raise ValueError('compiler')
    if not any('[NUKE_PROCESS_EXIT]' in l and 'code=0 exe=/avtest ' in l for l in log):raise ValueError('guest exit')
    pcm,=[l for l in log if l.startswith('PCM 65536 44100 2 ')]
    digest=pcm.split()[-1]
    if len(bytes.fromhex(digest))!=32: raise ValueError('PCM hash')
    return dict(x11_loaded=7,version=3688036,compiler='zig cc' if modified else 'gcc -m32',pcm_sha256=digest,marker=bool(marker),exit=0)
base=read(sys.argv[1],False)
alt=read(sys.argv[2],True)
if base['pcm_sha256']!=alt['pcm_sha256']:raise ValueError('PCM mismatch')
print(json.dumps(dict(base=base,modified=alt),indent=2))
