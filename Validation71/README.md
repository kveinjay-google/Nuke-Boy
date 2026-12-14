> Historical device test for build 71. For the current checkout follow [the installation guide](../INSTALL.zh-CN.md) or [DEVICE.md](../DEVICE.md).

# Device validation · build 71

Tested from a clean clone at 571878fecac945ab003eacfaa46551909f64b50a with additional local inputs. Distribution remains on hold. The manifest identifies 67 extra files including artwork, fonts, audio, runtime archives and engine templates. A checksum cannot supply the file or establish permission to distribute it.

For historical comparison only. Use a disposable checkout. Follow [the core recipe](../BUILD.md) first. The regenerated FBNeo Makefile.nuke, driverlist.h and gamelist.txt matched the references byte for byte. The static archive digest differed from the historical one. For Godot the recorded starting point is 4.7.2 stable ed1daf0bf. The [patch](../GodotNative/godot-4.7.2-nukeboy.patch) reverse-checks against the local modified tree. See [license](../NukeBoyRelease/FJTX4Launcher/Web/legal/Godot-LICENSE.txt). The historical recipe removes the app entry point from the official iOS archive, replaces changed SCons objects built for the matching target with disable_path_overrides=no and repacks with xcrun libtool -static. This test used the existing templates.

Set MIRROR to a directory matching the manifest layout, TEAM to your own development team and QA_ID to an unused bundle identifier. Use an empty DERIVED path outside the checkout.

    set -eu
    python3 Validation71/stage.py "$MIRROR"
    xcodebuild -project NukeBoyRelease/FJTX4Launcher.xcodeproj -scheme FJTX4Launcher \
      -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$DERIVED" \
      -xcconfig Arcade/Private.xcconfig -jobs 3 DEVELOPMENT_TEAM="$TEAM" \
      PRODUCT_BUNDLE_IDENTIFIER="$QA_ID" -allowProvisioningUpdates build
    app="$DERIVED/Build/Products/Release-iphoneos/FJTX4Launcher.app"
    codesign --verify --deep --strict "$app"
    xcrun devicectl device install app --device "$DEVICE" "$app"

After [rebuilding the modified components](../RELINK.md), use a fresh destination and the same Apple Development identity and profile. These changes replace resources only. Review contents before installing.

    test ! -e "$COPY"
    ditto "$app" "$COPY"
    cp "$WMA_DIST/nuke-wma.js" "$WMA_DIST/nuke-wma.wasm" "$COPY/Web/compat/san9/decoder/"
    cp "$RELINKED_ROOT" "$COPY/Web/runtime/wine-root.zip"
    codesign --force --sign "$IDENTITY" --preserve-metadata=identifier,entitlements,flags,requirements --timestamp=none "$COPY"
    codesign --verify --deep --strict "$COPY"
    xcrun devicectl device install app --device "$DEVICE" "$COPY"

Both installations passed a silent 12-second process lifetime check on iPad Air M4. Stop the test app and reinstall the unmodified QA build. This covers signing and startup only. No games or BIOS were supplied. Activation of modified codecs on device remains unverified.

## Tiny Core evidence

The 11.x through 15.x x86 gst-libav.tcz files share SHA256 fc0f3f60f95245ada5eb6a9e6d7ec036255bb451c9e467d48baf7d082e41c09f. The installed ELF plugin descriptor in .data.rel.ro identifies libav, version 1.16.2, LGPL. The extension description lists 1.14.4. Use the 11.x recipe as a lead pending build verification.

[SquashFS candidate](https://github.com/plougher/squashfs-tools/commit/6113361316d5ce5bfdc118d188e5617a1fcd747c) matches the dated version strings and zstd support. The codeload archive SHA256 was 57c1accbfb3717c2ca249ee24fec39ac9cf4e2129faaa7f75c9624c431a3ee9c. Verify its Git archive ID. Apply both 8.x patches from [inputs](../Wine/inputs.json) inside squashfs-tools with patch -p2 -F0. Patched archive and patched Git checkout matched. The original build revision remains unconfirmed.

The [sudo 1.7.8p1 archive](https://www.sudo.ws/dist/OLD/sudo-1.7.8p1.tar.gz) reports the same version in configure as usr/bin/sudo. Tiny Core packaging flags and downstream changes remain unverified. Both historical archives are pinned in Wine/inputs.json. All 108 cached inputs passed size and SHA256 verification.
