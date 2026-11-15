#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Builds Tor for macOS (arm64) from source, with libevent and OpenSSL linked in,
# so the browser can ship one self-contained binary that runs on macOS 13 and
# later. Homebrew's Tor would only run on the macOS version it was built on and
# needs Homebrew's libraries.
#
#   WORK   Working directory (default: ./build/work-mac)
#
# Output: $WORK/tor-out/{tor,geoip,geoip6,LICENSE}

set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=${WORK:-$REPO/build/work-mac}
OUT=$WORK/tor-out
PREFIX=$WORK/tor-prefix
BUILD=$WORK/tor-build
MIN_MACOS=13.0

# Pinned sources. Tor's and OpenSSL's hashes are the ones the projects publish
# next to their tarballs. libevent publishes only a GPG signature, so its hash
# was recorded from the official release asset.
TOR_VERSION=0.4.9.17
TOR_SHA256=ff372c41ee7013557fe5b7acd96c909950b27a7959c59fcb87c02591682fabe2
OPENSSL_VERSION=3.5.9
OPENSSL_SHA256=603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a
LIBEVENT_VERSION=2.1.13-stable
LIBEVENT_SHA256=f7e9383b8c0baa81b687e5b5eecc01beefaf1b19b64151d95ed61647fe7a315c

[ "$(uname -s)-$(uname -m)" = Darwin-arm64 ] || { echo "Run this on an Apple Silicon Mac." >&2; exit 1; }
mkdir -p "$WORK/cache" "$BUILD" "$PREFIX" "$OUT"
JOBS=${JOBS:-$(( $(sysctl -n hw.ncpu) - 1 ))}

fetch() { # url sha256 file
  if ! echo "$2  $3" | shasum -a 256 -c - >/dev/null 2>&1; then
    curl -fsSL -o "$3" "$1"
    echo "$2  $3" | shasum -a 256 -c -
  fi
}

export MACOSX_DEPLOYMENT_TARGET=$MIN_MACOS
export CFLAGS="-O2 -mmacosx-version-min=$MIN_MACOS"
export LDFLAGS="-mmacosx-version-min=$MIN_MACOS"
# Keep Homebrew's libraries (built for a newer macOS) out of the build.
unset CPATH LIBRARY_PATH PKG_CONFIG_PATH
export PKG_CONFIG_LIBDIR=/nonexistent

fetch "https://github.com/openssl/openssl/releases/download/openssl-$OPENSSL_VERSION/openssl-$OPENSSL_VERSION.tar.gz" "$OPENSSL_SHA256" "$WORK/cache/openssl.tar.gz"
fetch "https://github.com/libevent/libevent/releases/download/release-$LIBEVENT_VERSION/libevent-$LIBEVENT_VERSION.tar.gz" "$LIBEVENT_SHA256" "$WORK/cache/libevent.tar.gz"
fetch "https://dist.torproject.org/tor-$TOR_VERSION.tar.gz" "$TOR_SHA256" "$WORK/cache/tor.tar.gz"

rm -rf "$BUILD" && mkdir -p "$BUILD"
for name in openssl libevent tor; do
  mkdir "$BUILD/$name" && tar -xzf "$WORK/cache/$name.tar.gz" -C "$BUILD/$name" --strip-components=1
done

echo "==> OpenSSL $OPENSSL_VERSION"
(cd "$BUILD/openssl" && ./Configure darwin64-arm64-cc no-shared no-tests no-docs no-apps \
   --prefix="$PREFIX" --openssldir="$PREFIX/ssl" "-mmacosx-version-min=$MIN_MACOS" >/dev/null &&
 make -j"$JOBS" >/dev/null && make install_sw >/dev/null)

echo "==> libevent $LIBEVENT_VERSION"
(cd "$BUILD/libevent" && ./configure --prefix="$PREFIX" --disable-shared --enable-static \
   --disable-openssl --disable-samples --disable-libevent-regress >/dev/null &&
 make -j"$JOBS" >/dev/null && make install >/dev/null)

echo "==> Tor $TOR_VERSION"
(cd "$BUILD/tor" && ./configure --prefix="$PREFIX" \
   --with-libevent-dir="$PREFIX" --with-openssl-dir="$PREFIX" \
   --disable-asciidoc --disable-manpage --disable-html-manual --disable-unittests \
   --disable-lzma --disable-zstd --disable-libscrypt --disable-module-dirauth >/dev/null &&
 make -j"$JOBS" >/dev/null)

install -m 0755 "$BUILD/tor/src/app/tor" "$OUT/tor"
install -m 0644 "$BUILD/tor/src/config/geoip" "$OUT/geoip"
install -m 0644 "$BUILD/tor/src/config/geoip6" "$OUT/geoip6"
install -m 0644 "$BUILD/tor/LICENSE" "$OUT/LICENSE"

echo "==> checks"
echo "libraries:"; otool -L "$OUT/tor" | tail -n +2 | awk '{print "  "$1}'
if otool -L "$OUT/tor" | tail -n +2 | awk '{print $1}' | grep -v -E '^/usr/lib/|^/System/' | grep -q .; then
  echo "Tor depends on libraries outside the system." >&2; exit 1
fi
echo -n "minimum macOS: "; otool -l "$OUT/tor" | awk '/LC_BUILD_VERSION/{f=1} f&&/minos/{print $2; exit}'
"$OUT/tor" --version | head -1
