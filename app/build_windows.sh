#!/usr/bin/env bash
# Build the Windows release AND stage the runnable bundle.
#
# WHY THIS SCRIPT: `flutter build windows` writes the real Dart code to
#   build/windows/x64/plugin_install/data/app.so
# (the plugin_install redirect works around whisper_ggml_plus install()ing to
# Program Files). You MUST copy the WHOLE bundle — including the data/ folder —
# over runner/Release/, or the app runs STALE Dart code (runner/Release/data/
# app.so never updates) and none of your changes take effect. A plain
# `cp plugin_install/*` (no -r) silently skips data/ and burns you. Use this.
#
# The staging step is now VERIFIED, not merely printed. It used to echo two `ls`
# lines for a human to eyeball and exit 0 regardless — so a copy that failed
# halfway (e.g. a running translation_app.exe holds a lock on data/app.so) left a
# MIXED bundle: fresh native DLLs, stale Dart. That's exactly the ghost-debugging
# this script exists to prevent, so it now fails loudly instead.
set -euo pipefail
cd "$(dirname "$0")"

# `flutter build windows` needs nuget.exe on PATH (see CLAUDE.md).
if ! command -v nuget >/dev/null 2>&1 && ! command -v nuget.exe >/dev/null 2>&1; then
  echo "WARNING: nuget.exe not found on PATH — the build may fail." >&2
fi

# A running instance locks data/app.so, so the copy dies AFTER overwriting DLLs.
if command -v tasklist >/dev/null 2>&1 &&
   tasklist //FI "IMAGENAME eq translation_app.exe" 2>/dev/null |
     grep -qi translation_app.exe; then
  echo "ERROR: translation_app.exe is running. Close it first — otherwise the" >&2
  echo "       staging copy fails partway and leaves new DLLs with old Dart." >&2
  exit 1
fi

echo "==> flutter build windows --release"
flutter build windows --release

REL=build/windows/x64
SRC="$REL/plugin_install/data/app.so"
DST="$REL/runner/Release/data/app.so"

if [[ ! -f "$SRC" ]]; then
  echo "ERROR: $SRC missing — the build produced no Dart output." >&2
  exit 1
fi

echo "==> staging full bundle (incl. data/app.so) into runner/Release"
cp -rf "$REL"/plugin_install/* "$REL"/runner/Release/

# VERIFY what the header promises: the staged Dart must be byte-identical to what
# we just built. Anything else is a stale/mixed bundle.
if [[ ! -f "$DST" ]]; then
  echo "ERROR: $DST missing after the copy — data/ was NOT staged." >&2
  exit 1
fi
if ! cmp -s "$SRC" "$DST"; then
  echo "ERROR: staged app.so differs from the one just built — the app would" >&2
  echo "       run STALE Dart. Close the app and re-run this script." >&2
  ls -la "$SRC" "$DST" >&2
  exit 1
fi

echo "==> verified: staged Dart is byte-identical to the build"
ls -la "$SRC" "$DST"
echo "==> done: $REL/runner/Release/translation_app.exe"
