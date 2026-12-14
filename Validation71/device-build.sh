#!/bin/bash
# Run in a disposable clean checkout after the prerequisites in DEVICE.md.
set -euo pipefail
cd "$(dirname "$0")/.."
: "${GENERIC:?}" "${SAN11:?}" "${GODOT_TAR:?}" "${IOS_ZIP:?}" "${TEAM:?}" "${QA_ID:?}" "${DERIVED:?}"
web=NukeBoyRelease/FJTX4Launcher/Web
python3 Validation71/resources.py
export LLVM_BIN="$PWD/emsdk/upstream/bin"
(cd San9Probe/shim && bash build.sh)
cp San9Probe/shim/koeiwma.dll "$web/compat/san9/"
cp San9WmaDecoder/dist/nuke-wma.wasm "$web/compat/san9/decoder/"
for suffix in js wasm; do
    cp "$GENERIC/project/emscripten/Build/Jit/boxedwine.$suffix" "$web/runtime/"
    cp "$SAN11/project/emscripten/Build/Jit/boxedwine.$suffix" "$web/runtime/boxedwine-san11.$suffix"
done
python3 MPEG1Fix/inputs.py
mkdir MPEG1Fix/toolchain
tar xf MPEG1Fix/zig.tar.xz -C MPEG1Fix/toolchain
for step in extract-build-inputs prepare-overlay build-plugins native-bridge/build; do python3 "MPEG1Fix/$step.py"; done
python3 Wine/assemble.py MPEG1Fix/wine-root-before54.zip MPEG1Fix/overlay MPEG1Fix/native-bridge/libgstmpeg2dec.so Loading59/LinuxBuild/dsound.dll.so "$web/runtime/wine-root.zip"
python3 GodotNative/device.py "$GODOT_TAR" "$IOS_ZIP" GodotNative/Templates
python3 Validation71/complete.py
(cd Arcade && bash build-core.sh iphoneos)
bash Validation71/local-device.sh build
