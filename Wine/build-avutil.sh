#!/bin/bash
set -eo pipefail
export ZIG_GLOBAL_CACHE_DIR="$PWD/cache" ZIG_LOCAL_CACHE_DIR="$PWD/localcache"
cd ffmpeg-4.4.6
./configure --enable-cross-compile --target-os=linux --arch=x86 --cpu=pentium4 --cc='zig cc -target x86-linux-gnu.2.19' --ar='zig ar' --ranlib='zig ranlib' --disable-x86asm --disable-asm --disable-autodetect --disable-everything --disable-programs --disable-doc --disable-debug --disable-network --enable-shared --disable-static --enable-pic --disable-avdevice --disable-avfilter --disable-swscale --disable-postproc --extra-cflags='-Wno-error=incompatible-function-pointer-types'
sed -i.bak "s/^#define HAVE_SYSCTL 1/#define HAVE_SYSCTL 0/" config.h
make -j3 libavutil/libavutil.so
