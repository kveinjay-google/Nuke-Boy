# Device-only codec check

Use an isolated development ID in a disposable checkout. Never archive this test entry point for distribution. Build avtest and generate tone.wma as in [RELINK](../../RELINK.md).

1. Run `python3 Validation71/device/inject.py NukeBoyRelease/FJTX4Launcher/App.swift` once before the [QA build](../README.md). This replaces the root view with a silent WKWebView.
2. Make separate copies of the resulting development app. Keep the first unchanged and replace the WMA pair and Wine root in the second per the QA instructions.
3. For each copy run `python3 Validation71/device/makeprobe.py "$COPY" avtest tone.wma` before signing. This extracts six members from that copy's Wine root and supplies the test executable. Sign and install with the QA recipe.
4. Launch with --quiet-test, allow 12 seconds, terminate that test process and copy Documents/probe.txt from its app data container to a separate local log for each run. Logs append. Keep only the latest run for each comparison.
5. Run `python3 Validation71/device/verify.py baseline.txt modified.txt`. Restore the ordinary QA installation from a clean checkout without any probe files.

[Observed results](results.json) on iPad Air M4. The i386 probe invokes avutil_version and avutil_configuration through dlopen in Boxedwine. The separate WMA module decodes synthetic audio and returns a changed error message for invalid input. Neither test runs a game or exercises the full Wine multimedia pipeline.

## December 13 repeat on the public v59 guest

The two calls passed again with v59 on a physical iPad Air M4. The checker also rejected a negative case in which the guest library changed but the original WMA module remained. The final test included both changes. After stopping the test process the ordinary signed validation app was installed again. The [package audit](package-audit.json) covers the clean build without the test entry point. No gameplay compatibility is implied.
