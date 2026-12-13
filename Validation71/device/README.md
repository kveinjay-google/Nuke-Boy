# Device-only codec check

Use an isolated development ID in a disposable checkout. Never archive this test entry point for distribution. Generate tone.wma as in [RELINK](../../RELINK.md). For this device test run `zig cc -target x86-linux-gnu.2.19 Validation71/device/guest.c -ldl -o avtest`. It additionally loads seven X11 libraries and checks one symbol in each.

1. Run `python3 Validation71/device/inject.py NukeBoyRelease/FJTX4Launcher/App.swift` once before the [QA build](../README.md). This replaces the root view with a silent WKWebView.
2. Make separate copies of the resulting development app. Keep the first unchanged and replace the WMA pair and Wine root in the second per the QA instructions.
3. For each copy run `python3 Validation71/device/makeprobe.py "$COPY" avtest tone.wma` before signing. This extracts the test dependencies from that copy's Wine root and supplies the test executable. Sign and install with the QA recipe.
4. Launch with --quiet-test, allow 12 seconds, terminate that test process and copy Documents/probe.txt from its app data container to a separate local log for each run. Logs append. Keep only the latest run for each comparison.
5. Run `python3 Validation71/device/verify.py baseline.txt modified.txt`. Restore the ordinary QA installation from a clean checkout without any probe files.

[Observed results](results.json) on iPad Air M4. The i386 probe invokes avutil_version and avutil_configuration through dlopen in Boxedwine. The separate WMA module decodes synthetic audio and returns a changed error message for invalid input. Neither test runs a game or exercises the full Wine multimedia pipeline.

## December 13 repeat on the public v59 guest

The two calls passed again with v59 on a physical iPad Air M4. The checker also rejected a negative case in which the guest library changed but the original WMA module remained. The final test included both changes. After stopping the test process the ordinary signed validation app was installed again. The [package audit](package-audit.json) covers the clean build without the test entry point. No gameplay compatibility is implied.

The guest now loads seven rebuilt X11 libraries before invoking FFmpeg. The check resolves one exported function per library and requires an explicit success marker. It does not test graphics rendering. The test bundle uses the same guest resources as the QA build apart from the explicit FFmpeg replacements. Do not publish a test bundle.

The final device package excludes both legacy ZIPs and 23 unused system maintenance entries. It loads the verified Web v59 guest with rebuilt X11 libraries. Verify the two runs with verify.py after copying fresh device logs. The launcher test only checks process lifetime. The guest tests use a minimal file system and synthetic audio, not games or BIOS files.
