from pathlib import Path
import subprocess,json
r=Path(__file__).parent.resolve();sdk=r/'sdk/usr/local';out=r/'overlay/usr/local/lib/gstreamer-1.0';out.mkdir(parents=True,exist_ok=True);build=r/'build';build.mkdir(exist_ok=True)
(build/'config.h').write_text('#define VERSION "1.16.2"\n#define PACKAGE "nukeboy-mpeg"\n#define GST_PACKAGE_NAME "NUKE BOY MPEG compatibility"\n#define GST_PACKAGE_ORIGIN "https://gstreamer.freedesktop.org/"\n#define HAVE_STDINT_H 1\n')
zig=r/'toolchain/zig-macos-aarch64-0.13.0/zig'
common=[str(zig),'cc','-target','x86-linux-gnu.2.19','-std=gnu99','-O2','-g0','-s','-fdebug-compilation-dir=/src','-ffile-prefix-map='+str(r.parent)+'=/src','-shared','-fPIC','-fvisibility=hidden','-DHAVE_CONFIG_H','-I'+str(build),'-I'+str(sdk/'include'),'-I'+str(sdk/'include/mpeg2dec'),'-I'+str(sdk/'include/gstreamer-1.0'),'-I'+str(sdk/'include/glib-2.0'),'-I'+str(sdk/'lib/glib-2.0/include'),'-L'+str(sdk/'lib'),'-Wl,--allow-shlib-undefined','-Wl,-z,noexecstack']
plugins=[('mpeg2dec',r/'sources/gst-plugins-ugly-1.16.2/ext/mpeg2dec/gstmpeg2dec.c',['-lgstvideo-1.0',str(r/'overlay/usr/local/lib/libmpeg2.so.0.1.0')]),('mpg123',r/'sources/gst-plugins-good-1.16.2/ext/mpg123/gstmpg123audiodec.c',['-lgstaudio-1.0','-lmpg123'])]
commands=[]
for name,source,libs in plugins:
 command=common+[str(source),'-lgstbase-1.0','-lgstreamer-1.0','-lgobject-2.0','-lglib-2.0',*libs,'-o',str(out/('libgst'+name+'.so'))];commands.append(command);print('building',name,flush=True);subprocess.run(command,check=True)
(r/'compile-commands.json').write_text(json.dumps(commands,indent=2))
