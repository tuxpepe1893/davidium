#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Turns the built Chromium.app into a signed Davidium.app: adds Tor, the MCP
# server and the bundled extensions, signs everything with a Developer ID
# certificate and the hardened runtime, and makes a zip.
#
#   WORK            Same working directory as build.sh and build-tor.sh
#   SIGN_IDENTITY   Required. The signing certificate, for example
#                   "Developer ID Application: Your Name (TEAMID)". There is no default.
#   NOTARY_PROFILE  A notarytool keychain profile. If set, the app is notarized and
#                   stapled. Create one with: xcrun notarytool store-credentials
#
# Output: $WORK/dist/Davidium.app and $WORK/dist/Davidium-<version>-macos-arm64.zip
#
# Without notarization the app is signed but Gatekeeper will still warn when it is
# downloaded: open it with right-click > Open the first time.

set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=${WORK:-$REPO/build/work-mac}
SRC=$WORK/src
BUILT=$SRC/out/Default/Chromium.app
DIST=$WORK/dist
APP=$DIST/Davidium.app
IDENTITY=${SIGN_IDENTITY:?set SIGN_IDENTITY to your Developer ID Application certificate}
VERSION=$(cat "$REPO/chromium_version.txt")
RES=$APP/Contents/Resources/davidium
PYTHON=${PYTHON:-$(command -v python3.13 || command -v python3)}

[ -d "$BUILT" ] || { echo "Build first: $BUILT is missing." >&2; exit 1; }
[ -x "$WORK/tor-out/tor" ] || { echo "Build Tor first: macos/build-tor.sh" >&2; exit 1; }
security find-identity -v -p codesigning | grep -qF "$IDENTITY" || { echo "No signing identity '$IDENTITY' in the keychain." >&2; exit 1; }

echo "==> assembling $APP"
rm -rf "$APP" && mkdir -p "$DIST"
ditto "$BUILT" "$APP"
mkdir -p "$RES/tor" "$RES/mcp"
install -m 0755 "$WORK/tor-out/tor" "$RES/tor/tor"
install -m 0644 "$WORK/tor-out/geoip" "$WORK/tor-out/geoip6" "$RES/tor/"
install -m 0644 "$WORK/tor-out/LICENSE" "$RES/tor/LICENSE.tor"
install -m 0644 "$REPO/docker/mcp/davidium_mcp.py" "$RES/mcp/"
"$PYTHON" "$REPO/docker/components/build_components.py" --out "$RES/davidium-extensions" --cache "$WORK/cache"
install -m 0644 "$REPO/LICENSE" "$REPO/NOTICE" "$RES/"
rm -rf "$RES/LICENSES"
cp -R "$REPO/LICENSES" "$RES/"

SIGN=(codesign --force --timestamp --options runtime --sign "$IDENTITY")
ENT=$SRC/chrome/app

sign_file() { echo "  sign ${1#"$APP/"}"; "${SIGN[@]}" "${@:2}" "$1"; }

echo "==> signing (inside out)"
# 1. Loose Mach-O code: dylibs and helper executables, deepest first.
while IFS= read -r f; do
  if file -b "$f" | grep -q 'Mach-O'; then sign_file "$f"; fi
done < <(find "$APP/Contents/Frameworks" "$RES" -type f \( -name '*.dylib' -o -perm -u+x \) ! -path '*.app/*' | awk '{print length, $0}' | sort -rn | cut -d' ' -f2-)

# 2. Helper apps, with the entitlements Chromium gives them.
find "$APP/Contents/Frameworks" -name '*.app' -type d | awk '{print length, $0}' | sort -rn | cut -d' ' -f2- | while IFS= read -r helper; do
  case "$helper" in
    *"(GPU)"*) sign_file "$helper" --entitlements "$ENT/helper-gpu-entitlements.plist" ;;
    *"(Renderer)"*) sign_file "$helper" --entitlements "$ENT/helper-renderer-entitlements.plist" ;;
    *) sign_file "$helper" ;;
  esac
done

# 3. The framework, then the app.
find "$APP/Contents/Frameworks" -name '*.framework' -maxdepth 1 -type d | while IFS= read -r fw; do sign_file "$fw"; done
sign_file "$APP" --entitlements "$ENT/app-entitlements.plist"

echo "==> verifying"
codesign --verify --deep --strict --verbose=2 "$APP"
codesign -dv --verbose=2 "$APP" 2>&1 | grep -E 'Identifier|Authority|TeamIdentifier|flags|Timestamp' | head -6
"$RES/tor/tor" --version | head -1

ZIP=$DIST/Davidium-$VERSION-macos-arm64.zip
if [ -n "${NOTARY_PROFILE:-}" ]; then
  echo "==> notarizing"
  ditto -c -k --keepParent "$APP" "$DIST/notarize.zip"
  xcrun notarytool submit "$DIST/notarize.zip" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$APP"
  rm -f "$DIST/notarize.zip"
else
  echo "==> not notarized (set NOTARY_PROFILE to notarize)"
fi
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
shasum -a 256 "$ZIP"
spctl --assess --type execute --verbose=2 "$APP" 2>&1 | head -3 || true
