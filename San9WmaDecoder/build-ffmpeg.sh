#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source ../emsdk/emsdk_env.sh >/dev/null 2>&1
cd ffmpeg-6.1.2
./configure --cc=emcc --ar=emar --ranlib=emranlib --nm=emnm \
 --enable-cross-compile --target-os=none --arch=wasm32 --cpu=generic \
 --disable-everything --disable-programs --disable-doc --disable-network \
 --disable-pthreads --disable-w32threads --disable-os2threads --disable-x86asm \
 --disable-inline-asm --disable-asm --disable-autodetect --disable-avdevice \
 --disable-avfilter --disable-swscale --enable-avformat --enable-avcodec \
 --enable-avutil --enable-swresample --enable-demuxer=asf \
 --enable-decoder=wmav1,wmav2 --enable-protocol=file --extra-cflags=-O3
make -j12
