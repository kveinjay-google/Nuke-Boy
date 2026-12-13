#!/bin/bash
set -eu
b="${LLVM_BIN:?set LLVM_BIN to Emscripten upstream/bin}"
"$b/lld" -flavor link /lib /machine:x86 /def:kernel32.def /out:kernel32.lib
clang -target i686-pc-windows-msvc -O2 -ffreestanding -fno-stack-protector -c wma.c -o wma.obj
opts=()
for s in GetTickCount@0 CreateFileA@28 ReadFile@20 WriteFile@20 CloseHandle@4 GetStdHandle@4; do
 opts+=("/alternatename:__imp__${s}=__imp__${s%@*}")
done
"$b/lld" -flavor link /dll /machine:x86 /noentry /base:0x6f000000 /timestamp:1796054284 /nodefaultlib /def:wma.def /out:koeiwma.dll wma.obj kernel32.lib "${opts[@]}"
shasum -a256 koeiwma.dll
