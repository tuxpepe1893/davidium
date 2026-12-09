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
# Rebuilds are incremental. The source tree and its out/ directory stay in $WORK
# between builds, and compiler results are cached by ccache in $WORK/ccache. At the
# start, plan_sources compares the inputs of this checkout with the ones the tree
# was prepared from (keys in $WORK/state/keys.json) and decides:
#   current      nothing changed: ninja continues, and only what is missing is built.
#   incremental  only davidium's patches, branding or the domain-substitution lists
#                changed: the tree is moved to the new state in place (substitution
#                undone, pristine files put back, patches applied again, substitution
#                applied again), files whose content did not change keep their
#                timestamps, and ninja rebuilds only what depends on a changed file.
#   fresh        anything else (new Chromium version, download or pruning list,
#                toolchain steps, a missing sysroot, no recorded keys, an unfinished
#                update, DAVIDIUM_FRESH=1): extract Chromium again. out/ is lost with
#                the old tree, and ccache supplies most of the objects.
# DAVIDIUM_REBUILD=<step> keeps its meaning for gn, compile and package. For an
# earlier step (download .. domsub) it ends in a fresh tree: patching and
# substitution cannot run twice on one tree.
# If an in-place update fails, the build extracts the tree again. The package step
# refuses to run unless out/ was compiled from the tree of exactly this checkout's
# inputs and gn arguments, so BUILD-INFO.json never names a commit the binary was
# not built from.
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
#   DAVIDIUM_FRESH=1  Extract Chromium again whatever the state is.
#   DAVIDIUM_CCACHE auto (default), 1 or 0. ccache compiles through cc_wrapper in the
#                   gn arguments. auto turns it on for a new out directory when ccache
#                   is installed and leaves an existing one as it is (changing it makes
#                   ninja rebuild everything); 1 fails when ccache is missing.
#   CCACHE_DIR      ccache directory (default $WORK/ccache, on the work volume).
#   CCACHE_MAXSIZE  Cache size limit (default 50G); the cache is compressed.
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
STATE=$WORK/state
HELPER=$REPO/docker/build/source_state.py
CCACHE_MODE=${DAVIDIUM_CCACHE:-auto}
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
  echo "state=$STATE"
  echo "ccache=$CCACHE_MODE dir=${CCACHE_DIR:-$WORK/ccache}"
  for step in "${STEPS[@]}"; do echo "step=$step stamp=$(stamp_for "$step")"; done
  exit 0
fi

mkdir -p "$WORK/cache" "$STAMPS" "$STATE" "$WORK/dist"
export PATH=/opt/node/bin:/opt/go/bin:$PATH
cd "$REPO"

# One build at a time per work directory: two would patch and compile the same tree.
if [ "${DAVIDIUM_SOURCE_ONLY:-0}" != 1 ]; then
  exec 9>"$WORK/.build.lock"
  flock -n 9 || { echo "another build is running in $WORK" >&2; exit 1; }
fi

if [ -n "${DAVIDIUM_REBUILD:-}" ]; then
  redo=0
  for step in "${STEPS[@]}"; do
    [ "$step" = "$DAVIDIUM_REBUILD" ] && redo=1
    [ "$redo" = 1 ] && rm -f "$(stamp_for "$step")"
  done
  [ "$redo" = 1 ] || { echo "unknown step $DAVIDIUM_REBUILD" >&2; exit 2; }
fi

log() { printf '\n==> %s (%s)\n' "$1" "$(date -u +%H:%M:%S)"; }

helper() { python3 -B -I "$HELPER" "$@"; }

# ---- ccache --------------------------------------------------------------------------------

# 1 when this build compiles through ccache, else 0.
ccache_wanted() {
  case "$CCACHE_MODE" in
    0) echo 0 ;;
    1) echo 1 ;;
    auto)
      if [ -f "$SRC/$OUT_DIR/args.gn" ]; then
        # An existing out directory keeps its setting: changing the compiler command rebuilds everything.
        if grep -qx 'cc_wrapper="ccache"' "$SRC/$OUT_DIR/args.gn"; then echo 1; else echo 0; fi
      elif command -v ccache >/dev/null; then
        echo 1
      else
        echo 0
      fi
      ;;
    *) echo 0 ;;
  esac
}

# Checked up front: ccache_wanted runs in command substitutions, where exit would not stop the build.
check_ccache_mode() {
  case "$CCACHE_MODE" in
    auto | 0) ;;
    1) command -v ccache >/dev/null || { echo "DAVIDIUM_CCACHE=1, but ccache is not installed" >&2; exit 2; } ;;
    *) echo "DAVIDIUM_CCACHE must be auto, 1 or 0, not $CCACHE_MODE" >&2; exit 2 ;;
  esac
}

# The ccache settings, following Chromium's own advice (docs/ccache_mac.md, "Faster builds" in the
# Linux build instructions) for results that survive a re-extracted tree:
#  - the compiler is checked by the revision string of the downloaded clang, not by its path and
#    mtime (which change with every toolchain download) or its 100 MB content (hashed per compile);
#  - base_dir is the source tree, so absolute paths do not enter the hashes;
#  - file mtimes/ctimes of headers and __DATE__/__TIME__ are not hashed: a re-extracted tree has
#    other timestamps, and Chromium pins the time macros;
#  - cpp2 compiles the original source, not the preprocessed one, so diagnostics and macro
#    behaviour are those of a normal clang run;
#  - the working directory is not hashed (symbol_level=0 builds carry no debug paths anyway).
ccache_env() {
  export CCACHE_DIR=${CCACHE_DIR:-$WORK/ccache}
  export CCACHE_BASEDIR=$SRC
  export CCACHE_MAXSIZE=${CCACHE_MAXSIZE:-50G}
  export CCACHE_COMPRESS=1
  export CCACHE_COMPRESSLEVEL=${CCACHE_COMPRESSLEVEL:-3}
  export CCACHE_SLOPPINESS=${CCACHE_SLOPPINESS:-include_file_mtime,include_file_ctime,time_macros}
  export CCACHE_CPP2=yes
  export CCACHE_NOHASHDIR=1
  local revision=$SRC/third_party/llvm-build/Release+Asserts/cr_build_revision
  if [ -f "$revision" ]; then
    CCACHE_COMPILERCHECK="string:clang-$(cat "$revision")"
    export CCACHE_COMPILERCHECK
  else
    export CCACHE_COMPILERCHECK=content
  fi
  mkdir -p "$CCACHE_DIR"
}

# ---- what is in the work directory -----------------------------------------------------------

# The shell code and pinned versions of the steps that fetch Chromium and its toolchain. A change
# there can change the tree, so it is part of the "upstream" key.
toolchain_digest() {
  {
    declare -f step_download step_prune step_toolchain step_prebuilts
    printf '%s\n' "$TSC_VERSION" "$TSC_SHA256" "$LIBCLANG_OBJECT" "$LIBCLANG_SHA256"
  } | sha256sum | cut -d' ' -f1
}

INPUT_ARGS=()
set_input_args() {
  INPUT_ARGS=(--repo "$REPO" --sysroots "$SYSROOTS" --toolchain-digest "$(toolchain_digest)")
}

# The gn arguments of this build, one per line.
gn_args_text() {
  cat "$REPO/flags.gn"
  cat <<EOF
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
  if [ "$(ccache_wanted)" = 1 ]; then echo 'cc_wrapper="ccache"'; fi
}

# What a finished compile must have been built from: the source tree of the inputs of this
# checkout, and these gn arguments.
expected_marker() {
  printf 'tree=%s\ngn=%s\n' "$(helper tree-key "${INPUT_ARGS[@]}")" "$(gn_args_text | sha256sum | cut -d' ' -f1)"
}

# ---- deciding what to redo ---------------------------------------------------------------------

MODE=resume
MODE_REASON=

incremental_update() {
  log "update the source tree in place"
  : >"$STATE/UPDATING" || return 1
  helper record --repo "$REPO" --src "$SRC" --state "$STATE" --domsub-cache "$WORK/domsubcache.tar.gz" || return 1
  python3 utils/domain_substitution.py revert -c "$WORK/domsubcache.tar.gz" "$SRC" || return 1
  helper restore --src "$SRC" --state "$STATE" || return 1
  rm -f "$STAMPS/patch" "$STAMPS/domsub"
  helper begin "${INPUT_ARGS[@]}" --state "$STATE" || return 1
  step_patch || return 1
  step_domsub || return 1
  helper fix-mtimes --src "$SRC" --state "$STATE" || return 1
  date -u +%FT%TZ >"$STAMPS/patch"
  date -u +%FT%TZ >"$STAMPS/domsub"
  helper complete --state "$STATE" || return 1
  # Everything built from the old tree is out of date; ninja decides what it rebuilds.
  rm -f "$STAMPS"/gn "$STAMPS"/gn.arm64 "$STAMPS"/compile "$STAMPS"/compile.arm64 "$STATE"/compiled.*
  rm -f "$STATE/UPDATING"
}

plan_sources() {
  check_ccache_mode
  set_input_args
  local flags=()
  if [ "${DAVIDIUM_FRESH:-0}" = 1 ]; then flags+=(--fresh); fi
  if [ ! -f "$WORK/domsubcache.tar.gz" ]; then flags+=(--no-domsub-cache); fi
  local answer
  answer=$(helper decide "${INPUT_ARGS[@]}" --state "$STATE" --stamps "$STAMPS" "${flags[@]}")
  MODE=${answer%% *}
  MODE_REASON=${answer#* }
  echo "==> source tree: $MODE ($MODE_REASON)"
  if [ "$MODE" = incremental ] && ! incremental_update; then
    echo "==> the in-place update failed; the tree is extracted again" >&2
    MODE=fresh
    MODE_REASON="the in-place update failed"
  fi
  case "$MODE" in
    fresh)
      rm -f "${STAMPS:?}"/*
      rm -rf "${STATE:?}"
      mkdir -p "$STATE"
      helper begin "${INPUT_ARGS[@]}" --state "$STATE"
      ;;
    resume)
      if [ ! -f "$STATE/keys.json" ]; then helper begin "${INPUT_ARGS[@]}" --state "$STATE"; fi
      ;;
  esac
  invalidate_stale_outputs
}

# Results are only kept when they were made from what is there now.
invalidate_stale_outputs() {
  # Packaging is cheap and always runs again, so BUILD-INFO.json describes this run.
  rm -f "$(stamp_for package)"
  if [ -f "$(stamp_for gn)" ]; then
    local args=$SRC/$OUT_DIR/args.gn
    if [ ! -f "$args" ] || [ "$(cat "$args")" != "$(gn_args_text)" ]; then
      echo "==> gn arguments changed: gn and compile run again"
      rm -f "$(stamp_for gn)" "$(stamp_for compile)"
    fi
  fi
  if [ -f "$(stamp_for compile)" ] && [ "$(cat "$STATE/compiled.$TARGET_CPU" 2>/dev/null)" != "$(expected_marker)" ]; then
    echo "==> the compiled tree is not recorded for these inputs: compile runs again"
    rm -f "$(stamp_for compile)"
  fi
  if [ ! -f "$(stamp_for compile)" ]; then
    echo "$MODE: $MODE_REASON" >"$STATE/plan.$TARGET_CPU"
  fi
}

run_step() {
  local name=$1
  local stamp
  stamp=$(stamp_for "$name")
  if [ -f "$stamp" ]; then
    echo "==> $name: already done"
  else
    log "$name"
    # Patching and substitution change files in place and cannot run twice. If one is
    # interrupted the marker stays, and the next run extracts the tree again.
    case "$name" in patch | domsub) : >"$STATE/UPDATING" ;; esac
    "step_$name"
    case "$name" in patch | domsub) rm -f "$STATE/UPDATING" ;; esac
    if [ "$name" = domsub ]; then helper complete --state "$STATE"; fi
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
  local started
  started=$(date +%s%N)
  # Keep the pristine version of every file the patches and the branding step write, so a later
  # change to them can be applied in place (see plan_sources).
  helper snapshot --repo "$REPO" --src "$SRC" --state "$STATE"
  python3 utils/patches.py apply "$SRC" patches
  # App icons are binary files, so they are copied rather than patched in.
  python3 docker/build/apply_branding.py "$SRC" resources/branding
  # The target list is what makes the in-place update exact, so make sure it was complete.
  helper check-touched --repo "$REPO" --src "$SRC" --since-ns "$started"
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
  esbuild_version=$(python3 -c "import json;print(json.load(open('third_party/devtools-frontend/src/package.json'))['devDependencies']['esbuild'])" 2>/dev/null || echo "$ESBUILD_VERSION_FALLBACK")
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
LIBCLANG_OBJECT='Linux_x64/rust-libclang-96a18bf5ffa2b24f9cf3d1c731a9eb121c1acad9-4-llvmorg-24-init-17044-gc3223914.tar.xz'
LIBCLANG_SHA256=a111564c0a12e67af48bfb093377671cc453a8d6a4308fc4822a37b44556c51a

# esbuild comes from the version in devtools-frontend's package.json. This is only used if
# that cannot be read, and devutils/check_build_pins.py checks it against the package.json.
ESBUILD_VERSION_FALLBACK='0.28.2'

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

  local libclang
  libclang=$WORK/cache/$(basename "$LIBCLANG_OBJECT")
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
  # GN is built from the source tree with the toolchain downloaded above. A kept out directory
  # already has it.
  if [ ! -x "$OUT_DIR/gn" ]; then
    local llvm=$SRC/third_party/llvm-build/Release+Asserts/bin
    CC=$llvm/clang CXX=$llvm/clang++ AR=$llvm/llvm-ar \
      python3 tools/gn/bootstrap/bootstrap.py --skip-generate-buildfiles -o "$OUT_DIR/"
  fi
  # Some generators (V8's metagen) look for gn under buildtools/.
  mkdir -p buildtools/linux64
  ln -sf "$SRC/$OUT_DIR/gn" buildtools/linux64/gn
  # The arguments are worked out before the file is rewritten: whether ccache is used depends on it.
  local args
  args=$(gn_args_text)
  printf '%s\n' "$args" >"$OUT_DIR/args.gn"
  "$OUT_DIR/gn" gen "$OUT_DIR" --fail-on-unused-args
}

step_compile() {
  cd "$SRC"
  local use_ccache started status=0
  use_ccache=$(ccache_wanted)
  if [ "$use_ccache" = 1 ]; then
    ccache_env
    echo "ccache: $(ccache --version | head -1), directory $CCACHE_DIR, limit $CCACHE_MAXSIZE"
    ccache --zero-stats >/dev/null
  else
    echo "ccache: not used"
  fi
  started=$(date +%s)
  ninja -C "$OUT_DIR" -j "${NINJA_JOBS:-$(nproc)}" chrome chrome_sandbox chrome_crashpad_handler || status=$?
  echo "compile: $(($(date +%s) - started)) s, ninja exit status $status"
  : >"$STATE/ccache-stats.$TARGET_CPU"
  if [ "$use_ccache" = 1 ]; then
    ccache --show-stats | tee "$STATE/ccache-stats.$TARGET_CPU"
  fi
  [ "$status" = 0 ] || exit "$status"
  echo "$(($(date +%s) - started))" >"$STATE/compile-seconds.$TARGET_CPU"
  printf 'tree=%s\ngn=%s\n' "$(helper tree-key --state "$STATE")" "$(gn_args_text | sha256sum | cut -d' ' -f1)" \
    >"$STATE/compiled.$TARGET_CPU"
}

step_package() {
  # BUILD-INFO.json says which commit the browser was built from. Only say so when out/ was compiled
  # from exactly the tree and gn arguments of this checkout's inputs.
  if [ "$(cat "$STATE/compiled.$TARGET_CPU" 2>/dev/null)" != "$(expected_marker)" ]; then
    echo "refusing to package: $OUT_DIR was not compiled from this checkout's inputs" >&2
    echo "(delete $STAMPS/compile$STAMP_SUFFIX to compile again, or DAVIDIUM_FRESH=1 to start over)" >&2
    exit 1
  fi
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
  # LICENSE, NOTICE and the license texts NOTICE refers to must ship with
  # every binary (GPL-3.0 sections 4 to 6, and the BSD notice clauses).
  cp "$REPO/LICENSE" "$REPO/NOTICE" "$DIST/"
  rm -rf "$DIST/LICENSES"
  cp -r "$REPO/LICENSES" "$DIST/"
  # The application icons, for packagers that install the browser as a desktop app.
  mkdir -p "$DIST/share/icons"
  cp -r "$REPO/resources/branding/linux/hicolor" "$DIST/share/icons/"
  write_build_info
  write_build_report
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
    'source_url': 'https://github.com/tuxpepe1893/davidium',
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

# How this dist was made, next to it rather than in it: BUILD-INFO.json is part of the dist, whose
# tree digest the payload builder pins, and a ccache hit rate must not change that digest.
write_build_report() {
  python3 -I - "$DIST.report.json" "$TARGET_CPU" "$STATE" "$(cat "$STATE/plan.$TARGET_CPU" 2>/dev/null || true)" \
    "$(ccache --version 2>/dev/null | head -1 || true)" "${DAVIDIUM_SOURCE_COMMIT:-}" <<'PYEOF'
import json, os, sys
out, cpu, state, plan, ccache_version, commit = sys.argv[1:7]
def text(name):
    try:
        with open(os.path.join(state, name), encoding='utf-8') as handle:
            return handle.read().strip()
    except OSError:
        return ''
stats = text('ccache-stats.' + cpu)
report = {
    'target_cpu': cpu,
    'source_commit_requested': commit or None,
    'how_the_tree_was_prepared': plan or None,
    'compile_seconds': int(text('compile-seconds.' + cpu) or 0) or None,
    'ccache': {'version': ccache_version or None, 'statistics': stats.splitlines()} if stats else None,
}
with open(out, 'w', encoding='utf-8') as handle:
    json.dump(report, handle, indent=2, sort_keys=True)
    handle.write('\n')
PYEOF
}

main() {
  plan_sources
  for step in "${STEPS[@]}"; do
    run_step "$step"
  done
  echo "==> done"
}

# Tests source this file to call single functions.
[ "${DAVIDIUM_SOURCE_ONLY:-0}" = 1 ] && return 0

main
