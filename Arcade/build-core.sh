set -eu
sdk=$1
target=arm64-apple-ios17.0
if [ "$sdk" = iphonesimulator ]; then target=$target-simulator; fi
root=$PWD
path=$(xcrun --sdk "$sdk" --show-sdk-path)
if [ ! -d "$sdk" ]; then
 digest=$(shasum -a 256 fb.tgz | cut -d ' ' -f1)
 grep -Eq "^${digest}  fb(-0f5d20dc)?[.]tgz$" sources.sha256 || { echo "FBNeo archive checksum mismatch" >&2; exit 1; }
 mkdir "$sdk"
 tar xzf fb.tgz -C "$sdk" --strip-components=1
fi
cd "$sdk/src/burner/libretro"
cat > Makefile.nuke <<'MAKE'
include Makefile.cps12
include Makefile.neogeo
SOURCES_C := $(sort $(SOURCES_C))
SOURCES_CXX := $(sort $(SOURCES_CXX))
drivers:
	perl $(FBNEO_SCRIPTS_DIR)/gamelist.pl -o $(FBNEO_GENERATED_DIR)/driverlist.h -l $(MAIN_FBNEO_DIR)/../gamelist.txt $(SOURCES_CXX)
MAKE
build() {
 make -j3 GIT_VERSION=0db1ffd GIT_DATE= platform=ios-arm64 IOSSDK="$path" CC="clang -target $target -isysroot $path" CXX="clang++ -target $target -isysroot $path" SUBSET=nuke STATIC_LINKING=1 TARGET="$root/$sdk.a" EXTERNAL_ZLIB=1 INCLUDE_CHD_SUPPORT=1 INCLUDE_7Z_SUPPORT=0 "$@"
}
sed -n "213,235p" Makefile.common | sed "s/^[[:space:]]*//" >> Makefile.nuke
build drivers
build all
