"""Fetch and verify the four external source archives for the device guide."""
import argparse
import hashlib
import json
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument('--check', action='store_true', help='Verify without downloading')
args = parser.parse_args()
ffmpeg = json.loads((root/'Wine/inputs.json').read_text())['upstream/ffmpeg-6.1.2.tar.xz']
fb_hashes = {s.split()[0] for s in (root/'Arcade/sources.sha256').read_text().splitlines() if s.endswith('.tgz')}
github = 'https://codeload.github.com/'
items = [
    ('Arcade/fb.tgz', github+'libretro/FBNeo/tar.gz/0f5d20dc8d202b508f188aeb3a84da2467d95ac8', fb_hashes),
    ('inputs/upstream/ffmpeg-6.1.2.tar.xz', ffmpeg['url'], {ffmpeg['sha256']}),
    ('Loading59/LinuxBuild/wine.tar.gz', github+'wine-mirror/wine/tar.gz/db11d0fe6a169c457e23d007e20404643d067aa8',
     {'18aaee150ad540885b9706ae73ccf6febca904049de2792199a9dc18a2772e6a'}),
    ('inputs/godot.tgz', github+'godotengine/godot/tar.gz/ed1daf0bf001b61586d9930840f2f1394092c079',
     {'e607e9985e1c201bc9cdc1aec8a120f0c3f53b9603f1f828e2b748534a2471ef'}),
]

def verify(path, expected):
    with path.open('rb') as stream:
        actual = hashlib.file_digest(stream, 'sha256').hexdigest()
    if actual not in expected:
        raise SystemExit(f'{path}: unexpected SHA-256 {actual}. Do not extract this archive.')

for name, url, expected in items:
    path = root/name
    if path.exists() or args.check:
        verify(path, expected)
    else:
        path.parent.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=path.parent) as tmp:
            archive = Path(tmp)/'archive'
            subprocess.run(['curl','--proto','=https','--proto-redir','=https','--retry','2',
                            '-fsSL','--max-time','420','-o',str(archive),url], check=True)
            verify(archive, expected)
            path.hardlink_to(archive)
    print('Verified',name)
