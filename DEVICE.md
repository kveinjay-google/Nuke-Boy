# Physical iOS reconstruction · build 71

This development path uses the public repository, third-party downloads and your own Apple development signing identity. It does not need a donor app, games, BIOS files or the historical 67-file mirror. It targets physical arm64 devices. Distribution remains on hold.

## Tools

Use an empty checkout, Apple Silicon, Xcode with iOS 27.2 SDK, Python 3.13, SCons 4.11.1, PySquashfsImage 0.9.0, pyelftools 0.33, git, curl, GNU make, Perl, Node and Emscripten 5.0.7 installed in emsdk/ and activated in this shell. Keep source and build paths free of spaces. The official Godot export template path may contain spaces. Use an isolated Debian or Ubuntu Linux build environment with i686 cross tools for DirectSound. The device test used Debian 12 arm64 and the LLVM 14 toolchain. Review compile.sh before running it as it installs packages.

## Prerequisites from the checkout root

1. Download the pinned FBNeo source and verify the archive ID in [BUILD.md](BUILD.md). Leave Arcade/fb.tgz in place. The device script runs build-core.sh.
2. Clone the Boxedwine repository per BUILD.md. Export GENERIC and SAN11 as absolute paths to two new build directories outside the checkout. Run both Boxedwine/build.sh commands with those directories. The device script consumes the resulting JS and WASM. Check the hashes in Boxedwine/sha256.json.
3. Follow [RELINK.md](RELINK.md) through the initial WMA adapter build. Leave San9WmaDecoder/dist at baseline. Run the replacement test in a separate checkout.
4. Obtain [Wine source](https://codeload.github.com/wine-mirror/wine/tar.gz/db11d0fe6a169c457e23d007e20404643d067aa8) as Loading59/LinuxBuild/wine.tar.gz. Verify SHA256 18aaee150ad540885b9706ae73ccf6febca904049de2792199a9dc18a2772e6a. In the Linux environment run bash Loading59/LinuxBuild/compile.sh with this directory mounted writable. The output dsound.dll.so must remain alongside compile.sh. On an already provisioned host the apt and cloud-init lines may be omitted.
5. Run `python3 Wine/x11/fetch.py`. In the Debian 12 arm64 cross-build environment run `bash Wine/x11/build.sh` with the fetched directories present and return Wine/x11/built to the checkout. The compiler is i686-linux-gnu-gcc 12.2.0. The script verifies the X11 development header packages.
6. Download the [Godot source archive](https://codeload.github.com/godotengine/godot/tar.gz/ed1daf0bf001b61586d9930840f2f1394092c079) and install the official [4.7.2 stable export templates](https://github.com/godotengine/godot-builds/releases/tag/4.7.2-stable). Export GODOT_TAR pointing to the downloaded archive and IOS_ZIP pointing to the ios.zip inside those templates. GodotNative/device.py checks both archives, applies the seven-file patch, builds the affected objects and repacks a device-only library with deterministic archive metadata. MoltenVK comes from the same verified template.
7. Export TEAM, QA_ID and DERIVED using your own Apple development team, an unused bundle ID and a fresh absolute output directory outside the checkout. Run the following from the repository root.

    bash Validation71/device-build.sh

The script checks 60 device inputs, builds Release, verifies the signature and scans the app including nested ZIPs. A successful scan does not prove the absence of all hidden content. Use [install instructions](Validation71/README.md) and [device checks](Validation71/device/README.md) only on a dedicated development installation.

## Provenance and limits

The original v48 URL returned HTTP 404. The public build now pins [v59](Wine/public-base.json) to the [upstream release manifest](https://github.com/danoon2/Boxedwine/blob/332eed878d5ade72751b5e114b0ef33697e68183/tools/buildWine/webgl_filesystems.json). This changes nine Wine and WebGL binaries plus two metadata files. The guest FFmpeg library is unchanged. The media builder strips debug paths and checks the resulting plugin hashes. Use Wine/assemble.py as in the device script. MPEG1Fix/package-runtime.py and Wine/media.json describe historical inputs. Do not mix the old v48 root with this build.

The physical device validation used a fresh GitHub checkout, individually executed stages and verified build caches for the two Boxedwine profiles and WMA. The combined wrapper passed with cached public prerequisites before the final X11 and utility packaging update. A full empty-cache run remains unverified. The official template, Tiny Core runtime and several SDK packages are third-party build inputs. Reproducing an app with these files does not establish full source provenance or permission to redistribute all binaries.

## Source delivery status

The [116-entry input ledger](Wine/inputs.json) includes the glibc 2.19 Debian source descriptor, upstream archive and packaging patch for the archived zh_TW locale (excluded from the device build). Both source archive hashes were checked against the descriptor. The ledger also pins [Tiny Core misc utilities](https://github.com/tinycorelinux/tc-misc/tree/d3bacaeba97660b792602463de0cadc59f2ec7da), zsync 0.6.2 and a bcrypt 1.1 candidate. These are source leads. Exact downstream builds are unconfirmed. The Tiny Core misc tree labels loadcpufreq GPLv3. Its autoscan-devices and rotdash files lack explicit grants in that snapshot. Do not infer a shared license for them. The device build uses the traditional font overlay directly. It excludes the unused Wine 1.7.55 overlay and the duplicate Chinese locale archive. It also excludes the ambiguous utilities listed in [the guest manifest](Wine/public-base.json). The seven X11 bridges are now compiled from the pinned historical sources. Their 222 dynamic exports and SONAMEs were checked against the v59 libraries. libX11 reproduced byte for byte. The other six builds use GCC 12 instead of GCC 10. The other files in the Tiny Core base retain their separate upstream terms. See [the original component inventory](Wine/tinycore.json).

## Offline notices and package verification

Run `python3 Wine/notices.py inputs /tmp/nuke-runtime-notices.txt` on macOS after fetching and verifying the ledger, then compare with `NukeBoyRelease/FJTX4Launcher/Web/legal/Runtime-Licenses.txt`. The index reproduces 59 distinct notices and license texts from 54 source archives. Several upstream archives contain multiple licenses. This index is not a determination of which terms apply to every linked module.

The X11 source commits, per-file SHA256 and build script are under Wine/x11. For the device guest, use the project build script in that directory. The fetched upstream build.sh files are historical references. Debian header downloads are verified before unpacking. The application audit checks the hash of each rebuilt library, the full root digest, the absence of removed utilities and the two allowed top-level ZIPs. The old supplemental mirror is for historical comparison only. Always use a clean checkout.
