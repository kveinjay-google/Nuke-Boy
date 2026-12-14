# NUKE BOY 73 · source inputs and relinking

This development snapshot supplies two tested component-level workflows. It does not include an installable application or claim complete corresponding source for the whole distribution. Run in a fresh checkout. Do not modify a signed app in place.

## Source inputs

Run from the checkout root with Python 3.11+, curl and space for approximately 265 MiB of downloaded inputs.

    python3 Wine/fetch-inputs.py inputs
    python3 Wine/fetch-inputs.py --check inputs

[The manifest](Wine/inputs.json) pins archive and recipe bytes by SHA-256. The script downloads only missing files and checks them before use. Review historical notes before applying patches. Many are human-readable build records, not executable scripts. Hashes document the observed files, not an independent authentication of the upstream publishers. Third-party mirrors may change. This inventory is not a written source offer.

[Tiny Core inventory](Wine/tinycore.json) covers 274 ELF members outside the Wine installation under opt and home. 50 matched the 15.x base, 201 matched 15.x extensions, and four more matched 12.x and 13.x packages. The 19 remaining entries are grouped by likely runtime provenance. Four of these also match the Boxedwine graphics manifest. The package index alone does not establish binary origin.

Known gaps include unpinned SquashFS 4.3-git sources in an old build note, older base utilities, and the X11 bridge build history. The gst-libav 15.x extension information says 1.14.4, while the binary reports 1.16.2 and matches the extension bytes. The 11.x 1.16.2 recipe is a candidate. Do not infer source identity from its name alone.

## WMA decoder · LGPL FFmpeg 6.1.2

Use Emscripten 5.0.7 installed at emsdk/ in the checkout root, Node on PATH, GNU make and a host ffmpeg with the wmav2 encoder. The test generates a synthetic tone without playing it.

    tar xf inputs/upstream/ffmpeg-6.1.2.tar.xz -C San9WmaDecoder
    bash San9WmaDecoder/build-ffmpeg.sh
    bash San9WmaDecoder/build-adapter.sh
    shasum -a 256 San9WmaDecoder/dist/nuke-wma.{js,wasm}
    ffmpeg -nostdin -loglevel error -f lavfi -i 'sine=frequency=440:duration=0.4' -ar 44100 -ac 2 -c:a wmav2 tone.wma
    bash San9WmaDecoder/test-relink.sh "$PWD/tone.wma"

The first two scripts reproduce the baseline. The test saves that baseline, edits the error string in a disposable libavutil source tree, rebuilds the static library and relinks the original C adapter. It verifies a changed error message, different WASM bytes and identical decoded PCM within the same test. [Observed results](San9WmaDecoder/relink-test.json). To use your own compatible changes instead, skip the test and rebuild the library and adapter after editing. Copy both nuke-wma.js and nuke-wma.wasm from dist to NukeBoyRelease/FJTX4Launcher/Web/compat/san9/decoder before building. The [LGPL text](San9WmaDecoder/COPYING.LGPLv2.1) applies to FFmpeg.

## Wine guest shared library · LGPL FFmpeg 4.4.6

Tested on macOS with Zig 0.13.0, Python with pyelftools, and Node 24.19.0. Use a separate development copy of the build 71 Web/runtime folder with boxedwine.js, boxedwine.wasm and wine-root.zip. The folder is not included in this repository. Set RT to its absolute path.

    tar xf inputs/upstream/ffmpeg-4.4.6.tar.xz
    bash Wine/build-avutil.sh
    python3 Wine/replace-avutil.py "$RT/wine-root.zip" ffmpeg-4.4.6/libavutil/libavutil.so.56 relinked-root.zip
    zig cc -target x86-linux-gnu.2.19 Wine/avtest.c -ldl -o avtest
    python3 Wine/avprobe.py "$RT" relinked-root.zip avtest

The Zig cross build disables sysctl because its target headers omit sys/sysctl.h. It is a replacement build, not a reproduction of the original GCC output. The replacement utility checks ELF identity, SONAME, exports, dependency filenames and each ZIP member. These checks are not a full ABI proof. The silent probe boots the generic Boxedwine core with a minimal file system extracted from each root, loads libavutil using dlopen and checks its version and configuration. The guest exits before the host harness stops. The test expects the original GCC configuration and the alternate Zig configuration. It does not run Windows games or validate all Wine plugins.

For local integration, use the new ZIP as Web/runtime/wine-root.zip in an unsigned development project. Rebuild and sign with your own development identity. See Validation71/device for the two physical-device runs. For the physical-device reconstruction workflow see DEVICE.md. Do not upload the test ZIP, build folders, generated audio or game content.
