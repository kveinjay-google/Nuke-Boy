from pathlib import Path
import sys
p=Path(sys.argv[1])
s=p.read_text()
key='NukeBoyBootRoot { LibraryRoot() }.environmentObject(model)'
assert s.count(key)==1
p.write_text(s.replace(key,'DeviceProbe()')+Path(__file__).with_name('DeviceProbe.swift').read_text())
