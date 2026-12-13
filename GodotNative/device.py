"""Build only the physical-device slice of both XCFrameworks."""
import hashlib,os,plistlib,subprocess,sys,tarfile,tempfile,zipfile
from pathlib import Path
here=Path(__file__).resolve().parent
archive,template,dest=[Path(n).resolve() for n in sys.argv[1:]]
def verify(p,d):
    with p.open('rb') as f:
        if hashlib.file_digest(f,'sha256').hexdigest()!=d:raise ValueError(p)
verify(archive,'e607e9985e1c201bc9cdc1aec8a120f0c3f53b9603f1f828e2b748534a2471ef')
verify(template,'fd3280d10dc75356dded006f6f8813f40a5aebd32d128592b781256d8ffbdff4')
if dest.exists():raise FileExistsError(dest)
with tempfile.TemporaryDirectory() as temp:
    src=Path(temp)
    def run(*args):
        subprocess.run(args,cwd=src,check=True,env=dict(os.environ,ZERO_AR_DATE='1'))
    run('tar','xzf',archive,'--strip-components','1')
    run('git','apply',here/'godot-4.7.2-nukeboy.patch')
    objects=['main/main','core/config/project_settings','core/io/resource_uid','scene/main/scene_tree',
             'drivers/apple_embedded/godot_view_apple_embedded','drivers/apple_embedded/godot_view_renderer','drivers/apple_embedded/os_apple_embedded']
    objs=['bin/obj/'+n+'.ios.template_release.arm64.o' for n in objects]
    run('scons','-j3','platform=ios','arch=arm64','target=template_release','disable_path_overrides=no',*objs)
    with zipfile.ZipFile(template) as z:
        for name,lib in [('libgodot.ios.release','libgodot.a'),('MoltenVK','libMoltenVK.a')]:
            fw=name+'.xcframework'
            info=plistlib.loads(z.read(fw+'/Info.plist'))
            info['AvailableLibraries']=[i for i in info['AvailableLibraries'] if i['LibraryIdentifier']=='ios-arm64']
            p=dest/fw/'ios-arm64'/lib
            p.parent.mkdir(parents=True)
            (dest/fw/'Info.plist').write_bytes(plistlib.dumps(info))
            data=z.read(fw+'/ios-arm64/'+lib)
            if lib=='libMoltenVK.a':
                p.write_bytes(data)
                continue
            (src/'stage.a').write_bytes(data)
            run('ar','-d','stage.a','app.ios.template_release.arm64.o')
            run('ar','-r','stage.a',*objs)
            run('xcrun','libtool','-static','-o',p,'stage.a')
            verify(p,'11fe5adc2dfd3160348b1c8e0f4a6d39d6633d31b9aa2fdeb56f4b31798fd149')
