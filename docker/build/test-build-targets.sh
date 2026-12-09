#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Checks the TARGET_CPU handling of build.sh without building anything: the plan
# (steps, stamps, directories) for each target, the refusal of an unknown target,
# the per-target stamps being redone by DAVIDIUM_REBUILD, and BUILD-INFO.json.
#
# Usage: docker/build/test-build-targets.sh   (needs bash and python3)

set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
BUILD=$HERE/build.sh
fail=0
ok() { printf 'PASS  %s\n' "$1"; }
bad() { printf 'FAIL  %s\n' "$1"; fail=1; }
check() { # description command...
  local what=$1
  shift
  if "$@"; then ok "$what"; else bad "$what"; fi
}

plan() { TARGET_CPU=$1 DAVIDIUM_PLAN=1 WORK=/nonexistent/work bash "$BUILD"; }

x64=$(plan x64)
arm=$(plan arm64)
default=$(DAVIDIUM_PLAN=1 WORK=/nonexistent/work bash "$BUILD")

check "default target is x64 and unchanged" test "$default" = "$x64"
check "x64 output is out/Default and dist/davidium" bash -c "grep -qx 'out_dir=out/Default' <<<\"\$1\" && grep -qx 'dist=/nonexistent/work/dist/davidium' <<<\"\$1\"" _ "$x64"
check "x64 stamps keep their old names" bash -c "grep -qx 'step=gn stamp=/nonexistent/work/stamps/gn' <<<\"\$1\"" _ "$x64"
check "x64 downloads only the amd64 sysroot" bash -c "grep -qx 'sysroots=amd64' <<<\"\$1\"" _ "$x64"
check "arm64 has its own output directory" bash -c "grep -qx 'out_dir=out/arm64' <<<\"\$1\"" _ "$arm"
check "arm64 package goes to dist/davidium-linux-arm64" bash -c "grep -qx 'dist=/nonexistent/work/dist/davidium-linux-arm64' <<<\"\$1\"" _ "$arm"
check "arm64 downloads the target and the host sysroot" bash -c "grep -qx 'sysroots=amd64 arm64' <<<\"\$1\"" _ "$arm"
for step in gn compile package; do
  check "arm64 $step has its own stamp" bash -c "grep -qx \"step=$step stamp=/nonexistent/work/stamps/$step.arm64\" <<<\"\$1\"" _ "$arm"
done
for step in download prune patch toolchain prebuilts domsub; do
  check "$step is shared by both targets" bash -c "grep -qx \"step=$step stamp=/nonexistent/work/stamps/$step\" <<<\"\$1\"" _ "$arm"
done
check "an unknown target is refused" bash -c '! TARGET_CPU=riscv64 DAVIDIUM_PLAN=1 bash "$1" >/dev/null 2>&1' _ "$BUILD"

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# DAVIDIUM_REBUILD=gn on arm64 removes the arm64 stamps from gn on, and leaves the x64 ones.
mkdir -p "$tmp/work/stamps"
for s in download gn compile package gn.arm64 compile.arm64 package.arm64; do touch "$tmp/work/stamps/$s"; done
DAVIDIUM_SOURCE_ONLY=0 TARGET_CPU=arm64 WORK="$tmp/work" REPO="$HERE/../.." DAVIDIUM_REBUILD=nonesuch \
  bash "$BUILD" >/dev/null 2>&1
check "an unknown rebuild step is refused" test $? -ne 0
(
  # Source the functions only; the rebuild loop of build.sh runs while sourcing.
  export DAVIDIUM_SOURCE_ONLY=1 TARGET_CPU=arm64 WORK="$tmp/work" REPO="$HERE/../.." DAVIDIUM_REBUILD=gn
  # shellcheck disable=SC1090
  source "$BUILD"
)
remaining=$(cd "$tmp/work/stamps" && ls | tr '\n' ' ')
check "rebuild from gn on arm64 redoes only the arm64 stamps" test "$remaining" = "compile download gn package "

# BUILD-INFO.json records the commit, target and Chromium version.
mkdir -p "$tmp/dist"
(
  export DAVIDIUM_SOURCE_ONLY=1 TARGET_CPU=arm64 WORK="$tmp/work" REPO="$HERE/../.." DAVIDIUM_SOURCE_COMMIT=0123456789abcdef0123456789abcdef01234567
  # shellcheck disable=SC1090
  source "$BUILD"
  # write_build_info (from the sourced build script) reads DIST.
  # shellcheck disable=SC2034
  DIST="$tmp/dist"
  write_build_info
)
info=$(python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["target_cpu"], d["source_commit"], d["chromium_version"], d["stand_in"])' "$tmp/dist/BUILD-INFO.json")
expected="arm64 0123456789abcdef0123456789abcdef01234567 $(cat "$HERE/../../chromium_version.txt") False"
check "BUILD-INFO.json has cpu, commit, Chromium version" test "$info" = "$expected"

exit "$fail"
