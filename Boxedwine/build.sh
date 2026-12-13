#!/bin/bash
# Run with Emscripten 5.0.7 on PATH. Use a fresh destination outside this repo.
set -euo pipefail
src="$(cd "$(dirname "$0")" && pwd)"
repo=${1:?provide Boxedwine checkout}
out=${2:?provide new build directory}
profile=${3:?generic or san11}
case "$profile" in
 generic) export SOURCE_DATE_EPOCH=1796151836; hits=64; bytes=524288 ;;
 san11) export SOURCE_DATE_EPOCH=1796455725; hits=1024; bytes=1048576 ;;
 *) exit 2 ;;
esac
mkdir "$out"
git -C "$repo" archive "$(cat "$src/BASE")" | tar -xf - -C "$out"
cd "$out"
if [ "$profile" = generic ]; then
 git apply --whitespace=nowarn "$src/generic.patch"
else
 git apply --whitespace=nowarn "$src/local.patch"
 cp -R "$src/additions/." .
 # The two admission checks were added to the JS wrapper after linking.
 python3 "$src/wrapper.py" prepare
fi
root="$(pwd -P)"
prefix=/build/nuke-boy/ios/pc-runtime/source/v1.0/071/Boxedwine-upstream
cd project/emscripten
make -j4 jit make_jobs=4 GCC_EXTRA_FLAGS="-DBOXEDWINE_WASM_BATCH_PENDING_HITS=$hits -DBOXEDWINE_WASM_BATCH_MAX_BYTES=$bytes -ffile-prefix-map=$root=$prefix"
if [ "$profile" = san11 ]; then python3 "$src/wrapper.py" finish; fi
shasum -a 256 Build/Jit/boxedwine.{js,wasm}
