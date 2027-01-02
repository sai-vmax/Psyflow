#!/bin/bash
# Builds Psyflow with SwiftPM and assembles build/Psyflow.app around the binary.
#
#   scripts/build_app.sh [release|debug]
#
# Env:
#   APP_OUT        bundle path to write instead of build/Psyflow.app
#   SIGN_IDENTITY  codesign identity (default "psyFlow Dev" when present); "-" forces ad hoc
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"

CONFIG="${1:-release}"
APP="${APP_OUT:-$ROOT/build/Psyflow.app}"
BIN_DIR="$APP/Contents/MacOS"
RES_DIR="$APP/Contents/Resources"

echo "› swift build ($CONFIG)"
swift build -c "$CONFIG"
BUILD_DIR="$(swift build -c "$CONFIG" --show-bin-path)"

echo "› assembling bundle"
rm -rf "$APP"
mkdir -p "$BIN_DIR" "$RES_DIR/modes"
cp "$BUILD_DIR/psyFlow" "$BIN_DIR/psyFlow"

# Sparkle. SwiftPM copies the framework next to the binary and links it via @rpath, but the bare
# binary only has @loader_path; inside the bundle it lives in Contents/Frameworks.
SPARKLE="$BUILD_DIR/Sparkle.framework"
if [ ! -d "$SPARKLE" ]; then
  SPARKLE="$(find "$ROOT/.build/artifacts" -path '*macos*/Sparkle.framework' -type d -prune 2>/dev/null | head -1)"
fi
if [ -z "$SPARKLE" ] || [ ! -d "$SPARKLE" ]; then
  echo "error: Sparkle.framework not found in $BUILD_DIR or .build/artifacts" >&2
  exit 1
fi
mkdir -p "$APP/Contents/Frameworks"
ditto "$SPARKLE" "$APP/Contents/Frameworks/Sparkle.framework"   # ditto keeps the Versions symlinks
echo "    + Sparkle.framework"
if ! otool -l "$BIN_DIR/psyFlow" | grep -q "path @executable_path/../Frameworks "; then
  install_name_tool -add_rpath "@executable_path/../Frameworks" "$BIN_DIR/psyFlow" 2>/dev/null  # re-signed below
fi

# Dependency resource bundles (FluidAudio etc.) go in Resources.
for b in "$BUILD_DIR"/*.bundle; do
  [ -e "$b" ] && cp -R "$b" "$RES_DIR/" && echo "    + $(basename "$b")"
done

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
# Debug builds are for local use: leave out the update key so they never offer to replace themselves
# with an official release. Release builds keep it.
if [ "$CONFIG" = "debug" ]; then
  /usr/libexec/PlistBuddy -c "Delete :SUPublicEDKey" "$APP/Contents/Info.plist" 2>/dev/null || true
fi
cp "$ROOT/modes/"*.json "$RES_DIR/modes/" 2>/dev/null || true
cp "$ROOT/Resources/AppIcon.icns" "$RES_DIR/" 2>/dev/null || true
# License texts of the open-source code compiled into the app (MIT and Apache-2.0 require them).
{
  echo "Psyflow includes the following open-source software."
  for f in "$ROOT/.build/checkouts/Sparkle/LICENSE" \
           "$ROOT/.build/checkouts/FluidAudio/LICENSE" \
           $(find "$ROOT/.build/checkouts/FluidAudio/ThirdPartyLicenses" -type f | sort); do
    [ -f "$f" ] || { echo "error: missing license file $f" >&2; exit 1; }
    printf '\n\n==== %s ====\n\n' "${f#$ROOT/.build/checkouts/}"
    cat "$f"
  done
} > "$RES_DIR/THIRD-PARTY-NOTICES.txt"
# Record start/stop cues: Resources/cues ships (made by scripts/make_cues.py). Resources/sounds is
# an optional local override that's never committed.
if [ -d "$ROOT/Resources/cues" ]; then cp -R "$ROOT/Resources/cues" "$RES_DIR/cues"; fi
if [ -d "$ROOT/Resources/sounds" ]; then cp -R "$ROOT/Resources/sounds" "$RES_DIR/sounds"; fi

echo "› codesign"
# Prefer a stable self-signed "psyFlow Dev" identity so Accessibility and Microphone grants
# survive rebuilds; fall back to ad-hoc if signing with it fails. No hardened runtime.
# The first use of the key shows a keychain prompt; choose "Always Allow".
# Trust codesign's exit code rather than `codesign -dvv`: securityd can briefly report stale
# signing info right after a re-sign.
#
# Signed inside-out instead of with --deep: Sparkle's XPC services and helper apps each need
# their own signature, and the framework is sealed only after them.
sign_bundle() {
  local id="$1" fw="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
  codesign --force -s "$id" "$fw/XPCServices/Installer.xpc" &&
  codesign --force -s "$id" --preserve-metadata=entitlements "$fw/XPCServices/Downloader.xpc" &&
  codesign --force -s "$id" "$fw/Autoupdate" &&
  codesign --force -s "$id" "$fw/Updater.app" &&
  codesign --force -s "$id" "$APP/Contents/Frameworks/Sparkle.framework" &&
  codesign --force -s "$id" "$APP"
}

IDENTITY="${SIGN_IDENTITY:-psyFlow Dev}"
SIGNED_WITH_CERT=0
if [ "$IDENTITY" != "-" ] && security find-identity -p codesigning 2>/dev/null | grep -q "$IDENTITY"; then
  if sign_bundle "$IDENTITY" 2>/dev/null; then SIGNED_WITH_CERT=1; fi
fi

if [ "$SIGNED_WITH_CERT" = 1 ]; then
  echo "  signed: $IDENTITY (stable — Accessibility grant persists across rebuilds)"
elif [ "$IDENTITY" = "-" ]; then
  sign_bundle - || { echo "error: ad-hoc signing failed" >&2; exit 1; }
  echo "  signed: ad hoc"
else
  sign_bundle - >/dev/null 2>&1 || echo "  ⚠️  ad-hoc signing failed" >&2
  echo "  ⚠️  AD-HOC signature — macOS will treat this as a new app and may drop the Accessibility grant."
  echo "      Fix once: create the 'psyFlow Dev' identity and rebuild (then click 'Always Allow')."
fi

echo "✓ built: $APP"
