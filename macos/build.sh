#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Builds davidium for macOS on Apple Silicon (arm64). Run it on a Mac:
# macOS binaries cannot be built in Docker or on a Linux machine, so this is the
# one build that does not run in a container. It needs Xcode (full app, not just
# the command line tools), Homebrew's ninja, node, gperf and clang-format, and
# about 70 GB of free disk. A full build takes several hours.
#
# Each step leaves a stamp in $WORK/stamps so a stopped build continues where it
# stopped. DAVIDIUM_REBUILD=<step> redoes that step and every one after it.
#
#   WORK             Working directory (default: ./build/work-mac)
#   NINJA_JOBS       Parallel jobs (default: CPUs - 1)
#   DAVIDIUM_STEP    Stop after this step
#
# Steps: download prune patch toolchain prebuilts domsub gn compile
# The result is $WORK/src/out/Default/Chromium.app. macos/package.sh bundles Tor
# and the MCP server into it and signs it.

set -euo pipefail

REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
WORK=${WORK:-$REPO/build/work-mac}
SRC=$WORK/src
OUT_DIR=out/Default
STAMPS=$WORK/stamps
STEPS=(download prune patch toolchain prebuilts domsub gn compile)

[ "$(uname -s)-$(uname -m)" = Darwin-arm64 ] || { echo "This builds for Apple Silicon and must run on one." >&2; exit 1; }
xcodebuild -version >/dev/null 2>&1 || { echo "Full Xcode is required (xcode-select -p must point into Xcode.app)." >&2; exit 1; }
for tool in ninja node gperf clang-format; do
  command -v "$tool" >/dev/null || { echo "Missing $tool (brew install $tool)." >&2; exit 1; }
done
# Recent Xcode versions download the Metal shader compiler on demand; ANGLE needs it.
xcrun metal --version >/dev/null 2>&1 || { echo "Missing Metal toolchain: run xcodebuild -downloadComponent MetalToolchain" >&2; exit 1; }
PYTHON=${PYTHON:-$(command -v python3.13 || command -v python3)}

mkdir -p "$WORK/cache" "$STAMPS"
cd "$REPO"

if [ -n "${DAVIDIUM_REBUILD:-}" ]; then
  redo=0
  for step in "${STEPS[@]}"; do
    [ "$step" = "$DAVIDIUM_REBUILD" ] && redo=1
    [ "$redo" = 1 ] && rm -f "$STAMPS/$step"
  done
  [ "$redo" = 1 ] || { echo "unknown step $DAVIDIUM_REBUILD" >&2; exit 2; }
fi

log() { printf '\n==> %s (%s)\n' "$1" "$(date +%H:%M:%S)"; }
run_step() {
  local name=$1
  if [ -f "$STAMPS/$name" ]; then
    echo "==> $name: already done"
  else
    log "$name"
    "step_$name"
    date -u +%FT%TZ >"$STAMPS/$name"
  fi
  [ "${DAVIDIUM_STEP:-}" = "$name" ] && { echo "stopping after $name"; exit 0; }
  return 0
}

# Downloads a file and checks its SHA-256. Usage: fetch URL SHA256 DEST
fetch() {
  local url=$1 sha=$2 dest=$3
  if ! echo "$sha  $dest" | shasum -a 256 -c - >/dev/null 2>&1; then
    curl -fsSL -o "$dest" "$url"
    echo "$sha  $dest" | shasum -a 256 -c -
  fi
}

# ---- Pinned prebuilts for macOS arm64. Chromium's tarball lacks them. Each pin is
# what Chromium 157.0.8103.38's DEPS asks for; update them with the version.
NODE_VERSION=v24.12.0
NODE_SHA256=4db2a7842267d4d99e35284289b241c43465b08a28ece4fcb6a9460ce7e4c68c   # node-$NODE_VERSION-darwin-arm64.tar.xz
GO_VERSION=go1.26.10
GO_SHA256=0b5183492292ada170f9b561a834863808dd02edba599e4ad0e89899330020b3   # $GO_VERSION.darwin-arm64.tar.gz
TSC_VERSION='2@7.0.2'
TSC_SHA256=eb7b046a37c1ebf3085343de86cb4aa292b5fcfff27d49b6d7ea3ecde764af3d   # CIPD chromium/third_party/typescript/mac-arm64
LIBCLANG_OBJECT='Mac_arm64/rust-libclang-1edd55dcfcd573872c727fa3e086369a71661ee0-1125-llvmorg-24-init-7747-g62397f8b.tar.xz'
LIBCLANG_SHA256=4b82de2a286aeb02fa0ed99cf75a7b3f3c8dd408abd176a4e5c5fc5e7217754d

step_download() {
  "$PYTHON" utils/downloads.py retrieve -i downloads.ini -c "$WORK/cache"
  rm -rf "$SRC" "$WORK/domsubcache.tar.gz"
  "$PYTHON" utils/downloads.py unpack -i downloads.ini -c "$WORK/cache" "$SRC"
}

step_prune() {
  "$PYTHON" utils/prune_binaries.py "$SRC" pruning.list
}

step_patch() {
  "$PYTHON" utils/patches.py apply "$SRC" patches
  "$PYTHON" docker/build/apply_branding.py "$SRC" resources/branding
}

# These scripts download from commondatastorage.googleapis.com, which domain
# substitution rewrites, so they run before it.
step_toolchain() {
  cd "$SRC"
  "$PYTHON" tools/clang/scripts/update.py
  # llvm-otool and llvm-nm, which the macOS linker driver uses to write .TOC files.
  "$PYTHON" tools/clang/scripts/update.py --package=objdump
  "$PYTHON" tools/rust/update_rust.py

  local node_dir=third_party/node/mac_arm64
  rm -rf "$node_dir" && mkdir -p "$node_dir"
  fetch "https://nodejs.org/dist/$NODE_VERSION/node-$NODE_VERSION-darwin-arm64.tar.xz" "$NODE_SHA256" "$WORK/cache/node.tar.xz"
  tar -xJf "$WORK/cache/node.tar.xz" -C "$node_dir"
  mv "$node_dir/node-$NODE_VERSION-darwin-arm64" "$node_dir/node-darwin-arm64"

  # esbuild for the DevTools front end, from the npm package at the pinned version.
  local esbuild_version tmp
  esbuild_version=$("$PYTHON" -c "import json;print(json.load(open('third_party/devtools-frontend/src/package.json'))['devDependencies']['esbuild'])")
  tmp=$(mktemp -d)
  (cd "$tmp" && npm pack "@esbuild/darwin-arm64@${esbuild_version}" --silent && tar -xzf ./*.tgz)
  install -m 0755 "$tmp/package/bin/esbuild" third_party/devtools-frontend/src/third_party/esbuild/esbuild
  rm -rf "$tmp"
}

step_prebuilts() {
  cd "$SRC"
  local zip=$WORK/cache/typescript-mac-arm64-$TSC_VERSION.zip
  fetch "https://chrome-infra-packages.appspot.com/dl/chromium/third_party/typescript/mac-arm64/+/version:$TSC_VERSION" "$TSC_SHA256" "$zip"
  rm -rf third_party/typescript/mac-arm64/src && mkdir -p third_party/typescript/mac-arm64/src
  "$PYTHON" -c "import sys,zipfile;zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" "$zip" third_party/typescript/mac-arm64/src
  chmod +x third_party/typescript/mac-arm64/src/lib/tsc

  local libclang=$WORK/cache/$(basename "$LIBCLANG_OBJECT")
  fetch "https://storage.googleapis.com/chromium-browser-clang/$LIBCLANG_OBJECT" "$LIBCLANG_SHA256" "$libclang"
  rm -rf third_party/llvm-libclang && mkdir -p third_party/llvm-libclang
  tar -xJf "$libclang" -C third_party/llvm-libclang

  # Go, for Dawn's generators (Dawn wants tools/golang/mac-arm64/bin/go).
  fetch "https://go.dev/dl/$GO_VERSION.darwin-arm64.tar.gz" "$GO_SHA256" "$WORK/cache/go.tar.gz"
  rm -rf "$WORK/go" && mkdir -p "$WORK/go"
  tar -xzf "$WORK/cache/go.tar.gz" -C "$WORK/go"
  mkdir -p third_party/dawn/tools/golang
  ln -sfn "$WORK/go/go" third_party/dawn/tools/golang/mac-arm64

  # Chromium's own host Python is pruned from the tarball.
  mkdir -p third_party/cpython3/host/bin
  ln -sf "$PYTHON" third_party/cpython3/host/bin/python3

  local dir
  for dir in mac_arm64-format mac-format; do
    mkdir -p "buildtools/$dir"
    ln -sf "$(command -v clang-format)" "buildtools/$dir/clang-format"
  done
}

step_domsub() {
  cd "$REPO"
  # The cache file exists once substitution has been applied to this tree.
  if [ -f "$WORK/domsubcache.tar.gz" ]; then
    echo "domain substitution already applied to this source tree"
    return 0
  fi
  "$PYTHON" utils/domain_substitution.py apply -r domain_regex.list \
    -f domain_substitution.list -c "$WORK/domsubcache.tar.gz" "$SRC"
}

step_gn() {
  cd "$SRC"
  mkdir -p "$OUT_DIR"
  "$PYTHON" tools/gn/bootstrap/bootstrap.py --skip-generate-buildfiles -o "$OUT_DIR/"
  mkdir -p buildtools/mac
  ln -sf "$SRC/$OUT_DIR/gn" buildtools/mac/gn
  cp "$REPO/flags.gn" "$OUT_DIR/args.gn"
  cat >>"$OUT_DIR/args.gn" <<'EOF'
target_os="mac"
target_cpu="arm64"
is_debug=false
is_component_build=false
symbol_level=0
blink_symbol_level=0
enable_dsyms=false
proprietary_codecs=false
rtc_include_tests=false
# Non-official builds enable DCHECKs by default, which crash a release browser.
dcheck_always_on=false
EOF
  "$OUT_DIR/gn" gen "$OUT_DIR" --fail-on-unused-args
}

step_compile() {
  cd "$SRC"
  ninja -C "$OUT_DIR" -j "${NINJA_JOBS:-$(( $(sysctl -n hw.ncpu) - 1 ))}" chrome
}

for step in "${STEPS[@]}"; do
  run_step "$step"
done
echo "==> done: $SRC/$OUT_DIR/Chromium.app"
