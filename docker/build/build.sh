#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Builds davidium. Runs inside the "build-env" container (docker compose run
# build). Each step leaves a stamp in $WORK/stamps, so a stopped build (for
# example a preempted spot VM) continues where it stopped. Delete a stamp, or
# set DAVIDIUM_REBUILD=<step>, to redo that step and every step after it.
#
# Environment:
#   WORK            Working directory with source and output (default /work).
#   NINJA_JOBS      Parallel jobs (default: number of CPUs).
#   DAVIDIUM_STEP   Stop after this step (see STEPS below).
#
# Output: $WORK/dist/davidium/, ready for the "runtime" Docker target.

set -euo pipefail

REPO=${REPO:-/davidium}
WORK=${WORK:-/work}
SRC=$WORK/src
OUT_DIR=out/Default
DIST=$WORK/dist/davidium
STAMPS=$WORK/stamps
STEPS=(download prune patch toolchain prebuilts domsub gn compile package)

mkdir -p "$WORK/cache" "$STAMPS" "$WORK/dist"
export PATH=/opt/node/bin:/opt/go/bin:$PATH
cd "$REPO"

if [ -n "${DAVIDIUM_REBUILD:-}" ]; then
  redo=0
  for step in "${STEPS[@]}"; do
    [ "$step" = "$DAVIDIUM_REBUILD" ] && redo=1
    [ "$redo" = 1 ] && rm -f "$STAMPS/$step"
  done
  [ "$redo" = 1 ] || { echo "unknown step $DAVIDIUM_REBUILD" >&2; exit 2; }
fi

log() { printf '\n==> %s (%s)\n' "$1" "$(date -u +%H:%M:%S)"; }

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

step_download() {
  python3 utils/downloads.py retrieve -i downloads.ini -c "$WORK/cache"
  rm -rf "$SRC" "$WORK/domsubcache.tar.gz"
  python3 utils/downloads.py unpack -i downloads.ini -c "$WORK/cache" "$SRC"
}

step_prune() {
  python3 utils/prune_binaries.py "$SRC" pruning.list
}

step_patch() {
  python3 utils/patches.py apply "$SRC" patches
  # App icons are binary files, so they are copied rather than patched in.
  python3 docker/build/apply_branding.py "$SRC" resources/branding
}

# The toolchain scripts download from commondatastorage.googleapis.com, a
# domain that domain substitution rewrites, so this has to run before it.
step_toolchain() {
  cd "$SRC"
  python3 tools/clang/scripts/update.py
  python3 tools/rust/update_rust.py

  # Node.js: the version the build expects, taken from the container.
  local node_dir=third_party/node/linux/node-linux-x64/bin
  mkdir -p "$node_dir"
  ln -sf "$(command -v node)" "$node_dir/node"

  # Chromium's own host Python is pruned from the tarball. Use this container's.
  mkdir -p third_party/cpython3/host/bin
  ln -sf "$(command -v python3)" third_party/cpython3/host/bin/python3

  # esbuild for the DevTools front end, from the npm package at the pinned
  # version. npm checks the download against the registry's integrity hash.
  local esbuild_version
  esbuild_version=$(python3 -c "import json;print(json.load(open('third_party/devtools-frontend/src/package.json'))['devDependencies']['esbuild'])" 2>/dev/null || echo 0.28.2)
  local tmp
  tmp=$(mktemp -d)
  (cd "$tmp" && npm pack "@esbuild/linux-x64@${esbuild_version}" --silent && tar -xzf ./*.tgz)
  install -m 0755 "$tmp/package/bin/esbuild" third_party/devtools-frontend/src/third_party/esbuild/esbuild
  rm -rf "$tmp"

  # Debian sysroot, so the result does not depend on this container's libraries.
  python3 build/linux/sysroot_scripts/install-sysroot.py --arch=amd64
}

# Prebuilt host tools that Chromium normally gets from CIPD. They are content
# addressed, so the pinned SHA-256 is the hash of the zip itself. When the
# Chromium version changes, take the new version from DEPS and the new hash from
# https://chrome-infra-packages.appspot.com (ResolveVersion).
TSC_VERSION='2@7.0.2'  # third_party/typescript/linux-amd64/src in DEPS
TSC_SHA256=848c8198d586273d0cd6f21c66d52510c27bdecd03954d9acc5a0c95894a0a71

# libclang with Python bindings, used by V8's code generators
# (third_party/llvm-libclang in DEPS).
LIBCLANG_OBJECT='Linux_x64/rust-libclang-1edd55dcfcd573872c727fa3e086369a71661ee0-1125-llvmorg-24-init-7747-g62397f8b.tar.xz'
LIBCLANG_SHA256=1472e8a5cfc4959f94ff18aa5ec864b07991d877995a563eeb4176e344a7fa59

step_prebuilts() {
  cd "$SRC"
  local zip=$WORK/cache/typescript-linux-amd64-$TSC_VERSION.zip
  if ! echo "$TSC_SHA256  $zip" | sha256sum -c - >/dev/null 2>&1; then
    curl -fsSL -o "$zip" \
      "https://chrome-infra-packages.appspot.com/dl/chromium/third_party/typescript/linux-amd64/+/version:$TSC_VERSION"
    echo "$TSC_SHA256  $zip" | sha256sum -c -
  fi
  rm -rf third_party/typescript/linux-amd64/src
  mkdir -p third_party/typescript/linux-amd64/src
  python3 -c "import sys,zipfile;zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])" \
    "$zip" third_party/typescript/linux-amd64/src
  chmod +x third_party/typescript/linux-amd64/src/lib/tsc

  local libclang=$WORK/cache/$(basename "$LIBCLANG_OBJECT")
  if ! echo "$LIBCLANG_SHA256  $libclang" | sha256sum -c - >/dev/null 2>&1; then
    curl -fsSL -o "$libclang" \
      "https://storage.googleapis.com/chromium-browser-clang/$LIBCLANG_OBJECT"
    echo "$LIBCLANG_SHA256  $libclang" | sha256sum -c -
  fi
  rm -rf third_party/llvm-libclang
  mkdir -p third_party/llvm-libclang
  tar -xJf "$libclang" -C third_party/llvm-libclang

  # Go for Dawn's generators; clang-format and gperf also come from the container.
  mkdir -p third_party/dawn/tools/golang/linux-amd64
  ln -sfn /opt/go/bin third_party/dawn/tools/golang/linux-amd64/bin
  mkdir -p buildtools/linux64-format
  ln -sf "$(command -v clang-format)" buildtools/linux64-format/clang-format
  mkdir -p third_party/gperf/cipd/bin
  ln -sf "$(command -v gperf)" third_party/gperf/cipd/bin/gperf
}

step_domsub() {
  cd "$REPO"
  # The cache file exists once substitution has been applied to this source
  # tree. Applying it twice would corrupt the tree, so the tool refuses to.
  if [ -f "$WORK/domsubcache.tar.gz" ]; then
    echo "domain substitution already applied to this source tree"
    return 0
  fi
  python3 utils/domain_substitution.py apply -r domain_regex.list \
    -f domain_substitution.list -c "$WORK/domsubcache.tar.gz" "$SRC"
}

step_gn() {
  cd "$SRC"
  mkdir -p "$OUT_DIR"
  # GN is built from the source tree with the toolchain downloaded above.
  local llvm=$SRC/third_party/llvm-build/Release+Asserts/bin
  CC=$llvm/clang CXX=$llvm/clang++ AR=$llvm/llvm-ar \
    python3 tools/gn/bootstrap/bootstrap.py --skip-generate-buildfiles -o "$OUT_DIR/"
  # Some generators (V8's metagen) look for gn under buildtools/.
  mkdir -p buildtools/linux64
  ln -sf "$SRC/$OUT_DIR/gn" buildtools/linux64/gn
  cp "$REPO/flags.gn" "$OUT_DIR/args.gn"
  cat >>"$OUT_DIR/args.gn" <<'EOF'
is_debug=false
is_component_build=false
symbol_level=0
blink_symbol_level=0
use_sysroot=true
target_cpu="x64"
proprietary_codecs=false
use_vaapi=false
use_mold=false
# Non-official builds enable DCHECKs by default, which crash on conditions a
# release browser should survive and slow it down.
dcheck_always_on=false
rtc_include_tests=false
EOF
  "$OUT_DIR/gn" gen "$OUT_DIR" --fail-on-unused-args
}

step_compile() {
  cd "$SRC"
  ninja -C "$OUT_DIR" -j "${NINJA_JOBS:-$(nproc)}" chrome chrome_sandbox chrome_crashpad_handler
}

step_package() {
  rm -rf "$DIST"
  mkdir -p "$DIST/locales"
  cd "$SRC/$OUT_DIR"
  for file in chrome chrome_sandbox chrome_crashpad_handler icudtl.dat v8_context_snapshot.bin \
      resources.pak chrome_100_percent.pak chrome_200_percent.pak \
      libEGL.so libGLESv2.so libvk_swiftshader.so libvulkan.so.1 \
      vk_swiftshader_icd.json; do
    [ -e "$file" ] && install -m "$([ -x "$file" ] && echo 0755 || echo 0644)" "$file" "$DIST/"
  done
  cp locales/*.pak "$DIST/locales/"

  # Bundled pieces the browser expects next to its binary.
  mkdir -p "$DIST/mcp"
  install -m 0644 "$REPO/docker/mcp/davidium_mcp.py" "$DIST/mcp/"
  python3 -I "$REPO/docker/components/build_components.py" \
    --out "$DIST/davidium-extensions" --cache "$WORK/cache"
  cp "$REPO/LICENSE" "$REPO/NOTICE" "$DIST/"
  echo "packaged $(du -sh "$DIST" | cut -f1) in $DIST"
}

for step in "${STEPS[@]}"; do
  run_step "$step"
done
echo "==> done"
