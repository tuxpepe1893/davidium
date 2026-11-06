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
#   TARGET_CPU      x64 (default) or arm64. arm64 cross-compiles for Linux
#                   aarch64 on an x86_64 host in this same container: the arm64
#                   Debian sysroot is the target, the host tools stay x64.
#   DAVIDIUM_SYSROOTS  Debian sysroots to download in the toolchain step, space
#                   separated. Default: amd64 for x64, "amd64 arm64" for arm64.
#                   The download has to happen before domain substitution (which
#                   rewrites the download host), so a work directory that is meant
#                   for both targets needs "amd64 arm64" from its first build on.
#   DAVIDIUM_SOURCE_COMMIT  The commit of this repository, recorded in
#                   BUILD-INFO.json. Default: git HEAD of /davidium, if it has .git.
#   DAVIDIUM_PLAN=1 Print the steps, stamps and directories for TARGET_CPU and
#                   exit without touching anything.
#
# The source steps (download .. domsub) are shared by both targets. gn, compile
# and package have their own stamps and output directory per target, so an x64 and
# an arm64 build can live in one work directory without redoing each other.
#
# Output: $WORK/dist/davidium/ for x64, ready for the "runtime" Docker target, or
# $WORK/dist/davidium-linux-arm64/ for arm64 (same layout; Tor is not part of it).
# Both hold BUILD-INFO.json (source commit, target cpu, Chromium version).

set -euo pipefail

REPO=${REPO:-/davidium}
WORK=${WORK:-/work}
SRC=$WORK/src
STAMPS=$WORK/stamps
STEPS=(download prune patch toolchain prebuilts domsub gn compile package)
# Steps whose result depends on the target CPU get a per-target stamp.
CPU_STEPS=" gn compile package "

TARGET_CPU=${TARGET_CPU:-x64}
case "$TARGET_CPU" in
  x64)
    OUT_DIR=out/Default
    DIST_NAME=davidium
    STAMP_SUFFIX=
    SYSROOTS=${DAVIDIUM_SYSROOTS:-amd64}
    ;;
  arm64)
    OUT_DIR=out/arm64
    DIST_NAME=davidium-linux-arm64
    STAMP_SUFFIX=.arm64
    SYSROOTS=${DAVIDIUM_SYSROOTS:-amd64 arm64}
    ;;
  *)
    echo "TARGET_CPU must be x64 or arm64, not '$TARGET_CPU'" >&2
    exit 2
    ;;
esac
DIST=$WORK/dist/$DIST_NAME

stamp_for() {
  case "$CPU_STEPS" in
    *" $1 "*) echo "$STAMPS/$1$STAMP_SUFFIX" ;;
    *) echo "$STAMPS/$1" ;;
  esac
}

if [ "${DAVIDIUM_PLAN:-0}" = 1 ]; then
  echo "target_cpu=$TARGET_CPU"
  echo "out_dir=$OUT_DIR"
  echo "dist=$DIST"
  echo "sysroots=$SYSROOTS"
  for step in "${STEPS[@]}"; do echo "step=$step stamp=$(stamp_for "$step")"; done
  exit 0
fi

mkdir -p "$WORK/cache" "$STAMPS" "$WORK/dist"
export PATH=/opt/node/bin:/opt/go/bin:$PATH
cd "$REPO"

if [ -n "${DAVIDIUM_REBUILD:-}" ]; then
  redo=0
  for step in "${STEPS[@]}"; do
    [ "$step" = "$DAVIDIUM_REBUILD" ] && redo=1
    [ "$redo" = 1 ] && rm -f "$(stamp_for "$step")"
  done
  [ "$redo" = 1 ] || { echo "unknown step $DAVIDIUM_REBUILD" >&2; exit 2; }
fi

log() { printf '\n==> %s (%s)\n' "$1" "$(date -u +%H:%M:%S)"; }

run_step() {
  local name=$1
  local stamp
  stamp=$(stamp_for "$name")
  if [ -f "$stamp" ]; then
    echo "==> $name: already done"
  else
    log "$name"
    "step_$name"
    date -u +%FT%TZ >"$stamp"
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

  # Debian sysroots, so the result does not depend on this container's libraries.
  # amd64 is always needed: the host tools of a cross build are x64 and use it. The
  # arm64 one is the target of TARGET_CPU=arm64. Both are fetched here, before domain
  # substitution rewrites the download host.
  local arch
  for arch in $SYSROOTS; do
    python3 build/linux/sysroot_scripts/install-sysroot.py --arch="$arch"
  done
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
  if [ "$TARGET_CPU" = arm64 ] && [ ! -d build/linux/debian_bullseye_arm64-sysroot ]; then
    echo "The arm64 sysroot is missing from the source tree. It has to be downloaded in the" >&2
    echo "toolchain step, before domain substitution. Use a fresh WORK for the arm64 build," >&2
    echo "or set DAVIDIUM_SYSROOTS='amd64 arm64' for the first build in this WORK." >&2
    exit 1
  fi
  mkdir -p "$OUT_DIR"
  # GN is built from the source tree with the toolchain downloaded above.
  local llvm=$SRC/third_party/llvm-build/Release+Asserts/bin
  CC=$llvm/clang CXX=$llvm/clang++ AR=$llvm/llvm-ar \
    python3 tools/gn/bootstrap/bootstrap.py --skip-generate-buildfiles -o "$OUT_DIR/"
  # Some generators (V8's metagen) look for gn under buildtools/.
  mkdir -p buildtools/linux64
  ln -sf "$SRC/$OUT_DIR/gn" buildtools/linux64/gn
  cp "$REPO/flags.gn" "$OUT_DIR/args.gn"
  cat >>"$OUT_DIR/args.gn" <<EOF
is_debug=false
is_component_build=false
symbol_level=0
blink_symbol_level=0
use_sysroot=true
target_cpu="$TARGET_CPU"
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
  # The application icons, for packagers that install the browser as a desktop app.
  mkdir -p "$DIST/share/icons"
  cp -r "$REPO/resources/branding/linux/hicolor" "$DIST/share/icons/"
  write_build_info
  echo "packaged $(du -sh "$DIST" | cut -f1) in $DIST"
}

# BUILD-INFO.json: what this directory was built from, for whoever packages it.
write_build_info() {
  local commit=${DAVIDIUM_SOURCE_COMMIT:-}
  if [ -z "$commit" ]; then
    commit=$(git -c safe.directory='*' -C "$REPO" rev-parse HEAD 2>/dev/null || true)
  fi
  SOURCE_COMMIT=$commit python3 - "$DIST/BUILD-INFO.json" "$REPO" "$TARGET_CPU" <<'PYEOF'
import json, os, sys
out, repo, cpu = sys.argv[1:4]
def read(name):
    with open(os.path.join(repo, name), encoding='utf-8') as handle:
        return handle.read().strip()
info = {
    'name': 'davidium',
    'source_commit': os.environ.get('SOURCE_COMMIT') or None,
    'target_os': 'linux',
    'target_cpu': cpu,
    'chromium_version': read('chromium_version.txt'),
    'ungoogled_revision': read('revision.txt'),
    'stand_in': False,
}
with open(out, 'w', encoding='utf-8') as handle:
    json.dump(info, handle, indent=2, sort_keys=True)
    handle.write('\n')
PYEOF
}

# Tests source this file to call single functions.
[ "${DAVIDIUM_SOURCE_ONLY:-0}" = 1 ] && return 0

for step in "${STEPS[@]}"; do
  run_step "$step"
done
echo "==> done"
