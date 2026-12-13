#!/bin/bash
set -euo pipefail
shared=$(dirname "$(realpath "$0")")
sudo cloud-init status --wait || true
for i in {1..20}; do sudo apt-get update -qq && break; sleep 4; done
sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y build-essential flex bison gcc-i686-linux-gnu g++-i686-linux-gnu pkg-config
sudo apt-get install -y --no-install-recommends clang lld llvm
export PATH="/usr/lib/llvm-14/bin:$PATH"
# Use an empty build tree to keep the applied patch set reproducible.
tree=$(mktemp -d "$HOME/wine59.XXXXXXXX")
mkdir "$tree"/{src,host,target}
cd "$tree/src"
tar -xf "$shared/wine.tar.gz" --strip-components=1
for name in sse_resampler resampler_bounds pcm_inline primary_owner; do
    patch -p1 < "$shared/wine11_dsound_${name}.patch"
done
cd ../host
../src/configure --enable-win64 --without-x --without-freetype --without-fontconfig --disable-tests
make -j4 tools/winebuild/all tools/winegcc/all tools/wrc/all tools/widl/all
cd ../target
export CFLAGS="-O2 -DNDEBUG -msse2 -march=pentium4 -mfpmath=sse"
export LD=i686-linux-gnu-ld AR=i686-linux-gnu-ar NM=i686-linux-gnu-nm STRIP=i686-linux-gnu-strip
../src/configure --host=i686-linux-gnu --with-wine-tools="$tree/host" --without-mingw --without-x --without-freetype --without-fontconfig --disable-tests
make -j4 dlls/dsound/all
find dlls/dsound -name dsound.dll.so -exec i686-linux-gnu-strip --strip-unneeded {} \; -exec cp '{}' "$shared/" \;
test -s "$shared/dsound.dll.so"
