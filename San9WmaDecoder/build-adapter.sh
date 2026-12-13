#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
source ../emsdk/emsdk_env.sh >/dev/null 2>&1
mkdir -p dist
emcc nuke-wma.c -I ffmpeg-6.1.2 -O3 \
 ffmpeg-6.1.2/libavformat/libavformat.a ffmpeg-6.1.2/libavcodec/libavcodec.a ffmpeg-6.1.2/libswresample/libswresample.a ffmpeg-6.1.2/libavutil/libavutil.a \
 -lm -sMODULARIZE=1 -sEXPORT_NAME=createNukeWmaModule -sENVIRONMENT=web,node \
 -sALLOW_MEMORY_GROWTH=1 -sINITIAL_MEMORY=33554432 -sMAXIMUM_MEMORY=536870912 \
 -sEXPORTED_FUNCTIONS='["_malloc","_free","_nuke_decode","_nuke_free","_nuke_output_ptr","_nuke_output_bytes","_nuke_sample_rate","_nuke_channels","_nuke_error"]' \
 -sEXPORTED_RUNTIME_METHODS='["UTF8ToString","HEAPU8"]' -o dist/nuke-wma.js
