# Integration notes · build 73

For the current physical-device build start with [DEVICE.md](DEVICE.md). The historical staging workflow is for comparison only.

Use a clean checkout on Apple Silicon with Xcode and the iOS SDK. Paths below start at the repository root. No game media are needed.

## FBNeo

The original libretro/FBNeo master tarball has Git archive ID 0f5d20dc8d202b508f188aeb3a84da2467d95ac8. Its original compressed digest is in Arcade/sources.sha256. A pinned codeload URL can produce a different archive prefix and gzip digest. Verify the Git archive ID before extracting. Both known SHA-256 values are pinned in Arcade/sources.sha256. A new digest requires review before extraction.

    cd Arcade
    rev=0f5d20dc8d202b508f188aeb3a84da2467d95ac8
    curl -fL "https://codeload.github.com/libretro/FBNeo/tar.gz/$rev" -o fb.tgz
    test "$(gzip -dc fb.tgz | git get-tar-commit-id)" = "$rev" || exit 1
    bash build-core.sh iphoneos
    python3 pack-source.py . ../NukeBoyRelease/FJTX4Launcher/Web/legal/FBNeo-source.zip
    diff -u reference/src/burner/libretro/Makefile.nuke iphoneos/src/burner/libretro/Makefile.nuke
    diff -u reference/src/dep/generated/driverlist.h iphoneos/src/dep/generated/driverlist.h
    cd ..

The local recipe combines CPS and Neo Geo rules. The only changed upstream regular files were gamelist.txt and src/dep/generated/driverlist.h. The added Makefile.nuke and both generated files are under reference. The app uses Arcade/Private.xcconfig to select this static build. Review the separate FBNeo and legacy MAME terms before distributing any binaries.

## PC integration

    git clone https://github.com/danoon2/Boxedwine.git Boxedwine-upstream
    bash Boxedwine/build.sh Boxedwine-upstream /tmp/nuke-generic generic
    bash Boxedwine/build.sh Boxedwine-upstream /tmp/nuke-san11 san11

Activate Emscripten 5.0.7 (263db4cffa6f9fc2ec514a70abac81362ea41849) before running the scripts. Choose new output directories outside this checkout. Each command exports a clean copy at the commit in BASE. The generic build uses generic.patch. The san11 build uses local.patch and additions, then restores two JS-only admission checks after linking. The script fixes the compilation timestamp and remaps the assertion source path. Compare project/emscripten/Build/Jit/boxedwine.{js,wasm} in each output with [the expected hashes](Boxedwine/sha256.json). For the second pair use the -san11 filenames under Web/runtime.

[Wine package inventory](Wine/tinycore.json) distinguishes byte matches from path-only candidates. The Wine filesystem is fetched separately.

Wine source is wine-mirror/wine commit db11d0fe6a169c457e23d007e20404643d067aa8. Put the corresponding Git archive with a single root directory at Loading59/LinuxBuild/wine.tar.gz. Inspect compile.sh before use in an isolated Linux build environment. It installs system dependencies and cross-compiles the DirectSound module. The four patches are applied in script order. Wine/media.json lists the upstream web-v48 archive digest, changed files and pinned media inputs. Use the CRLF header under Wine for the X11 bridge.

Use San9WmaDecoder with FFmpeg 6.1.2 and Emscripten. The independent i386 FFmpeg 4.4.6 recipe is in tools/buildWine/build_media_base.py. MPEG1Fix/build-plugins.py generates local compile commands before the native bridge build. Historical work/ paths in those notes refer to this checkout root.

## Remaining build inputs

Supply compatible Godot 4.7.2 iOS and MoltenVK static XCFrameworks under GodotNative/Templates. Some Web runtime files, overlays and media must be built or fetched separately. Configure your own signing team and identifier for local development. No binary release is provided here.

[Signed device validation and supplementary input manifest](Validation71/README.md)

## Build 73 resource recovery

Run `python3 Validation71/resources.py` to generate the font overlay and fetch the pinned sound bank. The GeneralUser license and font notices are under Web/music and Web/legal. All downloaded bytes are verified against the historical SHA256 list.

    export LLVM_BIN="$EMSDK/upstream/bin"
    (cd San9Probe/shim && bash build.sh)
    cp San9Probe/shim/koeiwma.dll NukeBoyRelease/FJTX4Launcher/Web/compat/san9/

This uses Apple clang and Emscripten 5.0.7 LLD. The PE timestamp is fixed to that of the original link. The development bridge matched the reference SHA256. See [device verification](Validation71/device/README.md).
