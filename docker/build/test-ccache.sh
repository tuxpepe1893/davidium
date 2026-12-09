#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Smoke test of the ccache settings that build.sh uses (ccache_env), on a tiny C project instead of
# Chromium: hits after the tree is extracted again with other timestamps, after the work directory
# moved, and misses when a header or the compiler revision changes. It uses the same function as the
# build, so it tests what the build would set. Needs ccache and a C compiler: run it in the image.
#
#   docker build --target build-env -t davidium-build-env .
#   docker run --rm -v "$PWD":/davidium:ro --entrypoint /davidium/docker/build/test-ccache.sh davidium-build-env
#
# The compiler here is gcc, Chromium's is its own clang; the settings are the compiler-independent
# ones, but the clang side is not tested.

set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
fail=0
ok() { printf 'PASS  %s\n' "$1"; }
bad() { printf 'FAIL  %s\n' "$1"; fail=1; }
check() { # description command...
  local what=$1
  shift
  if "$@"; then ok "$what"; else bad "$what"; fi
}
for tool in ccache cc; do
  command -v "$tool" >/dev/null || { echo "$tool is needed (run this in the build-env image)" >&2; exit 2; }
done
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

export DAVIDIUM_SOURCE_ONLY=1 WORK="$tmp/work" REPO="$HERE/../.." TARGET_CPU=arm64 DAVIDIUM_CCACHE=1
export CCACHE_DIR="$tmp/ccache"
# shellcheck disable=SC1091
source "$HERE/build.sh"

make_tree() { # directory: a tree like an extraction of the same tarball, with its own timestamps
  mkdir -p "$1/inc" "$1/third_party/llvm-build/Release+Asserts" "$1/out"
  printf '#include "x.h"\nint main(void){return X;}\n' >"$1/main.c"
  printf '#define X %s\n' "${X:-0}" >"$1/inc/x.h"
  echo "${REVISION:-llvmorg-1-1}" >"$1/third_party/llvm-build/Release+Asserts/cr_build_revision"
  find "$1" -exec touch -d "@$2" {} +
}
compile() { # source directory: compiles main.c the way ninja does, from the out directory, and says hit or miss
  SRC=$1
  ccache_env
  export CCACHE_LOGFILE="$tmp/ccache.log"
  : >"$CCACHE_LOGFILE"
  (cd "$SRC/out" && ccache cc -c "$SRC/main.c" -I"$SRC/inc" -o main.o) || { echo error; return 1; }
  if grep -qE 'Result: (direct|preprocessed)_cache_hit' "$CCACHE_LOGFILE"; then echo hit; else echo miss; fi
}

tree=$tmp/work/src
make_tree "$tree" 1577836800
check "the first compile is a miss" test "$(compile "$tree")" = miss
check "the second is a hit" test "$(compile "$tree")" = hit

rm -rf "$tree"
make_tree "$tree" 1700000000
check "a tree extracted again with other timestamps hits" test "$(compile "$tree")" = hit

moved=$tmp/elsewhere/work/src
make_tree "$moved" 1800000000
check "a work directory at another path hits (base_dir)" test "$(compile "$moved")" = hit

X=11 make_tree "$moved" 1800000001
check "a changed header misses" test "$(compile "$moved")" = miss
X=0 make_tree "$moved" 1800000000

REVISION=llvmorg-2-1 make_tree "$moved" 1800000000
check "another clang revision misses" test "$(compile "$moved")" = miss

SRC=$moved
ccache_env
config=$(ccache --show-config)
check "the compiler is checked by the revision string" grep -q 'compiler_check = string:clang-llvmorg-2-1' <<<"$config"
check "base_dir is the source tree" grep -q "base_dir = $moved" <<<"$config"
check "the cache is compressed and limited to 50 GB" bash -c "grep -q 'compression = true' <<<\"\$1\" && grep -q 'max_size = 50.0 GB' <<<\"\$1\"" _ "$config"
check "headers' timestamps are not hashed" grep -q 'sloppiness = .*include_file_mtime' <<<"$config"
check "the working directory is not hashed" grep -q 'hash_dir = false' <<<"$config"
check "the original source is compiled, not the preprocessed one" grep -q 'run_second_cpp = true' <<<"$config"
check "the cache directory is on the work volume by default" bash -c "unset CCACHE_DIR; source '$HERE/build.sh'; ccache_env; test \"\$CCACHE_DIR\" = \"\$WORK/ccache\""
check "the mode must be auto, 1 or 0" bash -c "! DAVIDIUM_CCACHE=maybe DAVIDIUM_SOURCE_ONLY=0 DAVIDIUM_PLAN=0 WORK='$tmp/w2' REPO='$HERE/../..' bash -c 'source \"$HERE/build.sh\"; check_ccache_mode' >/dev/null 2>&1"

exit "$fail"
