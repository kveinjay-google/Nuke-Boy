import pathlib,sys,json,plistlib,zipfile,subprocess,hashlib
app=pathlib.Path(sys.argv[1]);expected=sys.argv[2];info=plistlib.loads((app/'Info.plist').read_bytes());assert info['CFBundleVersion']=='54';assert info['CFBundleIdentifier']==expected
assert not list(app.rglob('*.pck'))
assert not list(app.rglob('game.zip'))
assert not list(app.rglob('saves.json'))
assert not list(app.rglob('runtime.log'))
strings=subprocess.check_output(['strings',str(app/'FJTX4Launcher')],text=True);assert 'restartAfterExit' not in strings and 'nativeQuit' not in strings
web=app/'Web';js=(web/'launcher.js').read_text();assert 'nuke-mpeg-probe' not in js and 'GST_DEBUG=' not in js
with zipfile.ZipFile(web/'runtime/wine-root.zip') as z:
 names=z.namelist();assert not any('nuke-mpeg-probe' in n or n.lower().endswith(('.mpg','.pck','.s11')) for n in names)
 for plugin in ['mpeg2dec','mpg123','mpegpsdemux','videoparsersbad','audioparsers']:assert 'usr/local/lib/gstreamer-1.0/libgst'+plugin+'.so' in names
report={'build':'54','bundle':expected,'gamePayloads':0,'probePayloads':0,'internalQAExcluded':True,'mpegPluginsPresent':True,'san11CoreSHA256':hashlib.file_digest((web/'runtime/boxedwine-san11.wasm').open('rb'),'sha256').hexdigest()}
print(json.dumps(report,indent=2))
