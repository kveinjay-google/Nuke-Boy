"""Verify every Build 71 supplementary input required on physical iOS devices."""
from pathlib import Path
import json,hashlib
here=Path(__file__).resolve().parent
pins=json.loads((here/'supplement.json').read_text())
pins={k:v for k,v in pins.items() if not k.startswith('GodotNative/Templates/')}
pins['NukeBoyRelease/FJTX4Launcher/Web/runtime/wine-root.zip']=json.loads((here.parent/'Wine/public-base.json').read_text())['assembled']
for archived in ('overlay/chinese.zip','runtime/wine-overlay.zip'):
    name='NukeBoyRelease/FJTX4Launcher/Web/'+archived
    del pins[name]
    if (here.parent/name).exists():raise ValueError('Use a clean checkout without '+archived)
for file in (here.parent/'GodotNative/Templates').rglob('*'):
    if file.is_file() and file.name!='.DS_Store':
        key=file.relative_to(here.parent).as_posix()
        if key not in json.loads((here/'device-hashes.json').read_text()):raise ValueError(key)
pins.update(json.loads((here/'device-hashes.json').read_text()))
errors=[]
for n,d in pins.items():
    p=here.parent/n
    if not p.is_file() or hashlib.sha256(p.read_bytes()).hexdigest()!=d:errors.append(n)
if errors:raise SystemExit('Missing or changed inputs\n'+'\n'.join(errors))
print(len(pins),'verified physical-device inputs')
