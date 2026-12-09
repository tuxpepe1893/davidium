#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Runs docker/build/build.sh end to end on a tiny fake Chromium tree, with the real patch and
# domain-substitution tools and a fake ninja (it recompiles what is older than its sources and
# headers, which is the part of ninja that matters here). It checks the decisions of plan_sources
# and, above all, that an in-place update gives the tree a fresh extraction would give, rebuilds
# only what changed, and never packages a tree it did not compile.
#
# Usage: docker/build/test-incremental.sh   (needs bash, python3, patch, flock; no Docker)

set -u
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
fail=0
ok() { printf 'PASS  %s\n' "$1"; }
bad() { printf 'FAIL  %s\n' "$1"; fail=1; }
check() { # description command...
  local what=$1
  shift
  if "$@"; then ok "$what"; else bad "$what"; fi
}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

repo=$tmp/repo
mkdir -p "$repo/docker/build" "$repo/docker/components" "$repo/docker/mcp" "$repo/patches/davidium" \
  "$repo/resources/branding/macos" "$repo/resources/branding/windows" \
  "$repo/resources/branding/linux/hicolor/16x16/apps" "$tmp/bin"
cp -r "$ROOT/utils" "$repo/utils"
cp "$HERE/build.sh" "$HERE/source_state.py" "$HERE/apply_branding.py" "$repo/docker/build/"
echo 1.2.3 >"$repo/chromium_version.txt"
echo 7 >"$repo/revision.txt"
: >"$repo/downloads.ini"
: >"$repo/pruning.list"
echo 'flags=1' >"$repo/flags.gn"
printf '%s\n' 'google\.com#qjz.local' >"$repo/domain_regex.list"
printf '%s\n' a.c c.h d.c >"$repo/domain_substitution.list"
echo licence >"$repo/LICENSE"
echo notice >"$repo/NOTICE"
mkdir -p "$repo/LICENSES" && echo gpl >"$repo/LICENSES/GPL-3.0.txt"
echo mcp >"$repo/docker/mcp/davidium_mcp.py"
echo icon >"$repo/resources/branding/linux/hicolor/icon"
echo icns >"$repo/resources/branding/macos/davidium.icns"
echo ico >"$repo/resources/branding/windows/davidium.ico"
echo png16 >"$repo/resources/branding/linux/hicolor/16x16/apps/davidium.png"
cat >"$repo/docker/components/build_components.py" <<'EOF'
import sys
from pathlib import Path
Path(sys.argv[sys.argv.index('--out') + 1]).mkdir(parents=True, exist_ok=True)
EOF

# The fake upstream tree. All files are old, like the ones of a tarball.
up=$tmp/chromium
mkdir -p "$up/chrome/app/theme/chromium/mac" "$up/chrome/app/theme/chromium/win" "$up/third_party"
printf '#include "c.h"\nint a(void){return 1; /* https://www.google.com/a */}\n' >"$up/a.c"
printf 'int b(void){return 2;}\n' >"$up/b.c"
printf '#define C 3 /* google.com */\n' >"$up/c.h"
printf 'int d(void){return 4; /* google.com */}\n' >"$up/d.c"
printf 'int e(void){return 5;}\n' >"$up/e.c"
echo orig >"$up/chrome/app/theme/chromium/mac/app.icns"
echo orig >"$up/chrome/app/theme/chromium/win/chromium.ico"
echo orig >"$up/chrome/app/theme/chromium/product_logo_16.png"
echo keep >"$up/third_party/keep.txt"
find "$up" -exec touch -h -d @1577836800 {} +

# davidium's patches. patch_e stays out of the series until a test adds it.
patch_a() { # new return value
  cat >"$repo/patches/davidium/p1.patch" <<EOF
--- a/a.c
+++ b/a.c
@@ -1,2 +1,2 @@
 #include "c.h"
-int a(void){return 1; /* https://www.google.com/a */}
+int a(void){return $1; /* https://www.google.com/a */}
EOF
}
patch_e() {
  cat >"$repo/patches/davidium/p2.patch" <<EOF
--- a/e.c
+++ b/e.c
@@ -1 +1 @@
-int e(void){return 5;}
+int e(void){return $1;}
EOF
}
patch_new() {
  cat >"$repo/patches/davidium/p3.patch" <<EOF
--- /dev/null
+++ b/new.c
@@ -0,0 +1 @@
+int n(void){return 9;}
EOF
}
patch_h() {
  cat >"$repo/patches/davidium/p4.patch" <<EOF
--- a/c.h
+++ b/c.h
@@ -1 +1 @@
-#define C 3 /* google.com */
+#define C $1 /* google.com */
EOF
}
series() { printf '%s\n' "$@" | sed 's|^|davidium/|' >"$repo/patches/series"; }
patch_a 11
patch_e 55
patch_new
series p1.patch p2.patch p3.patch

# Fake ninja: -C DIR ...; rebuilds an object when its source or an included header is newer.
cat >"$tmp/bin/ninja" <<'EOF'
#!/bin/bash
[ "$1" = -C ] || exit 2
cd "$2" || exit 2
src=$(cd ../.. && pwd)
mkdir -p obj locales
rebuilt=0
while IFS= read -r f; do
  obj=obj/$(echo "${f#"$src"/}" | tr / _).o
  dirty=0
  [ -f "$obj" ] || dirty=1
  [ "$f" -nt "$obj" ] && dirty=1
  for h in $(sed -n 's/^#include "\(.*\)"/\1/p' "$f"); do
    hp=$(find "$src" -path "$src/out" -prune -o -name "$h" -print | head -1)
    [ -n "$hp" ] && [ "$hp" -nt "$obj" ] && dirty=1
  done
  if [ $dirty = 1 ]; then
    cat "$f" >"$obj"
    echo "${f#"$src"/}" >>"$NINJA_LOG"
    rebuilt=1
  fi
done < <(find "$src" -path "$src/out" -prune -o -name '*.c' -print | sort)
if [ $rebuilt = 1 ] || [ ! -f chrome ]; then cat obj/*.o >chrome; fi
chmod +x chrome
for f in chrome_sandbox chrome_crashpad_handler; do echo x >$f; chmod +x $f; done
echo x >icudtl.dat
echo x >locales/en-US.pak
EOF
chmod +x "$tmp/bin/ninja"
export NINJA_LOG=$tmp/ninja.log
: >"$NINJA_LOG"

# One run of build.sh's main flow on WORK, with the network steps replaced by copies of the fake tree.
run_build() { # work [function to run instead of main]
  local work=$1 what=${2:-main}
  (
    export DAVIDIUM_SOURCE_ONLY=1 WORK="$work" REPO="$repo" TARGET_CPU=arm64 DAVIDIUM_CCACHE=0
    export DAVIDIUM_SOURCE_COMMIT=${COMMIT:-1111111111111111111111111111111111111111}
    export PATH="$tmp/bin:$PATH"
    # shellcheck disable=SC1091
    source "$repo/docker/build/build.sh"
    step_download() { rm -rf "$SRC" "$WORK/domsubcache.tar.gz"; cp -a "$up" "$SRC"; }
    step_prune() { :; }
    # A run killed while a source step changes the tree: part of the change is made, then it stops.
    if [ "${KILL_IN:-}" = patch ]; then
      step_patch() { echo partial >>"$SRC/a.c"; echo "killed during patch" >&2; exit 1; }
    fi
    if [ "${KILL_IN:-}" = domsub ]; then
      step_domsub() { echo partial >>"$SRC/a.c"; echo "killed during domsub" >&2; exit 1; }
    fi
    step_toolchain() {
      [ "${FAIL_TOOLCHAIN:-0}" = 1 ] && { echo "toolchain interrupted" >&2; exit 1; }
      mkdir -p "$SRC/third_party/llvm-build"
      echo clang >"$SRC/third_party/llvm-build/clang"
    }
    step_prebuilts() { :; }
    step_gn() {
      mkdir -p "$SRC/$OUT_DIR"
      local args
      args=$(gn_args_text)
      printf '%s\n' "$args" >"$SRC/$OUT_DIR/args.gn"
    }
    "$what"
  )
}
compiled() { sort "$NINJA_LOG" | tr '\n' ' ' | sed 's/ $//'; }
since() { tail -n +"$(($1 + 1))" "$NINJA_LOG" | sort | tr '\n' ' ' | sed 's/ $//'; }
lines() { wc -l <"$NINJA_LOG" | tr -d ' '; }
info() { python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); print(d["source_commit"], d["target_cpu"])' "$1/dist/davidium-linux-arm64/BUILD-INFO.json"; }
tree_digest() { (cd "$1/src" && find . -path ./out -prune -o -path ./third_party/llvm-build -prune -o -type f -print | sort | xargs sha256sum | sha256sum); }
saw() { grep -q -- "$2" "$1"; }

w=$tmp/work
log=$tmp/log1
# 1. first build
run_build "$w" >"$log" 2>&1
check "first build succeeds" test $? -eq 0
check "first build starts from nothing" saw "$log" 'source tree: resume (no source tree yet)'
check "first build compiles every file" test "$(compiled)" = "a.c b.c d.c e.c new.c"
check "patches applied (a.c, new file), domains substituted" bash -c "grep -q 'return 11' '$w/src/a.c' && grep -q 'qjz.local' '$w/src/a.c' && test -f '$w/src/new.c'"
check "BUILD-INFO.json names the requested commit and target" test "$(info "$w")" = "1111111111111111111111111111111111111111 arm64"
check "the report sits next to the dist, not in it" bash -c "test -f '$w/dist/davidium-linux-arm64.report.json' && ! test -e '$w/dist/davidium-linux-arm64/davidium-linux-arm64.report.json'"
check "the state keeps pristine copies of what the patches write" test -f "$w/state/patchbase/a.c"

# 2. nothing changed
n=$(lines)
run_build "$w" >"$log" 2>&1
check "rebuild without changes is 'current'" saw "$log" 'source tree: current'
check "rebuild without changes compiles nothing" test "$(since "$n")" = ""
check "package still runs again" saw "$log" 'packaged'

# 3. a patch changes
n=$(lines)
patch_a 12
run_build "$w" >"$log" 2>&1
check "a changed patch is applied in place" saw "$log" 'source tree: incremental (patches changed)'
check "only the file of the changed patch is recompiled" test "$(since "$n")" = "a.c"
check "the new patch content is in the tree and in the binary" bash -c "grep -q 'return 12' '$w/src/a.c' && grep -q 'return 12' '$w/src/out/arm64/chrome' && ! grep -q 'return 11' '$w/src/a.c'"
check "the other patches are still applied once" bash -c "test \"\$(grep -c 'return 55' '$w/src/e.c')\" = 1"

# 4. a header patch recompiles its includers only
n=$(lines)
patch_h 4
series p1.patch p2.patch p3.patch p4.patch
run_build "$w" >"$log" 2>&1
check "a header patch is applied in place" saw "$log" 'source tree: incremental'
check "only the includer of the header is recompiled" test "$(since "$n")" = "a.c"
check "the header has the new value and the substituted domain" bash -c "grep -q 'define C 4' '$w/src/c.h' && grep -q 'qjz.local' '$w/src/c.h'"

# 5. a patch is removed: the file returns to upstream and must be recompiled
n=$(lines)
series p1.patch p3.patch p4.patch
run_build "$w" >"$log" 2>&1
check "a removed patch is undone in place" saw "$log" 'source tree: incremental'
check "the file of the removed patch is recompiled (its old timestamp must not hide it)" test "$(since "$n")" = "e.c"
check "e.c is upstream again, in the tree and the binary" bash -c "grep -q 'return 5;' '$w/src/e.c' && ! grep -q 'return 55' '$w/src/out/arm64/chrome'"

# 6. a branding change needs no compile
n=$(lines)
echo png16-new >"$repo/resources/branding/linux/hicolor/16x16/apps/davidium.png"
run_build "$w" >"$log" 2>&1
check "a branding change is applied in place" saw "$log" 'source tree: incremental'
check "the new icon is in the tree" test "$(cat "$w/src/chrome/app/theme/chromium/product_logo_16.png")" = png16-new
check "an icon outside the compiled files recompiles nothing" test "$(since "$n")" = ""

# 7. the in-place tree is the tree a fresh extraction gives
w2=$tmp/work-fresh
run_build "$w2" >"$tmp/log2" 2>&1
check "the in-place tree equals a fresh one" test "$(tree_digest "$w")" = "$(tree_digest "$w2")"
check "and so does the binary" cmp -s "$w/src/out/arm64/chrome" "$w2/src/out/arm64/chrome"

# 8. a domain-substitution list change
n=$(lines)
printf '%s\n' a.c c.h >"$repo/domain_substitution.list"
run_build "$w" >"$log" 2>&1
check "a changed substitution list is applied in place" saw "$log" 'source tree: incremental (domsub changed)'
check "a file that is no longer substituted is recompiled" test "$(since "$n")" = "d.c"
check "d.c has its upstream domain again" grep -q 'google.com' "$w/src/d.c"

# 9. safety: nothing can be packaged that was not compiled from these inputs
patch_a 13
cp -r "$w/dist" "$tmp/dist-before"
run_build "$w" step_package >"$log" 2>&1
check "package refuses a tree that was not compiled from the current inputs" test $? -ne 0
check "and says why" saw "$log" 'refusing to package'
check "the dist was not touched" diff -r "$w/dist" "$tmp/dist-before"
COMMIT=2222222222222222222222222222222222222222 run_build "$w" >"$log" 2>&1
check "after the update the commit in BUILD-INFO.json is the new one" test "$(info "$w")" = "2222222222222222222222222222222222222222 arm64"

# 10. a tree that cannot be updated in place is extracted again
n=$(lines)
echo corrupt >>"$w/src/c.h"
patch_a 14
run_build "$w" >"$log" 2>&1
check "a failed in-place update falls back to a fresh tree" saw "$log" 'extracted again'
check "the fresh tree is right" bash -c "grep -q 'return 14' '$w/src/a.c' && ! grep -q corrupt '$w/src/c.h'"
check "and everything is compiled" test "$(since "$n")" = "a.c b.c d.c e.c new.c"

# 11. other reasons for a fresh tree
n=$(lines)
echo 1.2.4 >"$repo/chromium_version.txt"
run_build "$w" >"$log" 2>&1
check "a new Chromium version extracts again" saw "$log" 'source tree: fresh (Chromium'
check "and compiles everything again" test "$(since "$n")" = "a.c b.c d.c e.c new.c"
check "BUILD-INFO.json has the new Chromium version" bash -c "grep -q '1.2.4' '$w/dist/davidium-linux-arm64/BUILD-INFO.json'"
n=$(lines)
DAVIDIUM_FRESH=1 run_build "$w" >"$log" 2>&1
check "DAVIDIUM_FRESH=1 extracts again" saw "$log" 'source tree: fresh (DAVIDIUM_FRESH is set)'
: >"$w/state/UPDATING"
run_build "$w" >"$log" 2>&1
check "an unfinished update leaves a marker that forces a fresh tree" saw "$log" 'source tree: fresh (an earlier in-place update did not finish'
rm -rf "$w/state"
run_build "$w" >"$log" 2>&1
check "a tree without recorded inputs (older build.sh) is extracted again" saw "$log" 'source tree: fresh (the tree has no recorded inputs'

# 12. an interrupted preparation continues where it stopped, without applying the patches twice
w3=$tmp/work-resume
FAIL_TOOLCHAIN=1 run_build "$w3" >"$log" 2>&1
check "an interrupted preparation fails" saw "$log" 'toolchain interrupted'
run_build "$w3" >"$log" 2>&1
check "it resumes" saw "$log" 'source tree: resume (source preparation was interrupted between steps)'
check "and does not extract or patch again" bash -c "grep -q 'download: already done' '$log' && grep -q 'patch: already done' '$log' && test \"\$(grep -c 'return 14' '$w3/src/a.c')\" = 1"
FAIL_TOOLCHAIN=1 run_build "$w3" >"$log" 2>&1
echo 1.2.5 >"$repo/chromium_version.txt"
run_build "$w3" >"$log" 2>&1
check "an interrupted preparation of other inputs starts over" saw "$log" 'source tree: fresh'

# 13. gn arguments change: gn and compile run again, the tree stays
echo 'extra_flag=true' >>"$repo/flags.gn"
n=$(lines)
run_build "$w3" >"$log" 2>&1
check "changed gn arguments redo gn and compile" saw "$log" 'gn arguments changed'
check "and are in args.gn" grep -q 'extra_flag=true' "$w3/src/out/arm64/args.gn"

# 13b. a run killed during patch or domsub leaves a marker, and the next run extracts the tree again
# instead of patching a half-patched tree (issue 14)
for killed in patch domsub; do
  wk=$tmp/work-kill-$killed
  KILL_IN=$killed run_build "$wk" >"$log" 2>&1
  check "a run killed during $killed fails" saw "$log" "killed during $killed"
  check "and leaves the marker" test -f "$wk/state/UPDATING"
  run_build "$wk" >"$log" 2>&1
  check "the next run extracts the tree again ($killed)" saw "$log" 'source tree: fresh (an earlier in-place update did not finish'
  check "the half-patched file is gone ($killed)" bash -c "! grep -q partial '$wk/src/a.c' && test \"\$(grep -c 'return 14' '$wk/src/a.c')\" = 1"
  check "and the marker is gone ($killed)" test ! -f "$wk/state/UPDATING"
done

# 13c. DAVIDIUM_REBUILD for a source step starts from a fresh extraction (issue 15): patches and domain
# substitution cannot run twice on one tree
for step in patch domsub; do
  DAVIDIUM_REBUILD=$step run_build "$w3" >"$log" 2>&1
  check "DAVIDIUM_REBUILD=$step succeeds on a kept tree" bash -c "! grep -q 'does not apply\\|FAILED\\|Reversed' '$log'"
  check "and extracts the tree again ($step)" saw "$log" 'source tree: fresh'
  check "and the tree is patched once ($step)" test "$(grep -c 'return 14' "$w3/src/a.c")" = 1
done

# 14. two builds in one work directory are refused
(
  exec 9>"$w3/.build.lock"
  flock -n 9
  DAVIDIUM_SOURCE_ONLY=0 WORK="$w3" REPO="$repo" TARGET_CPU=arm64 bash "$repo/docker/build/build.sh" >"$log" 2>&1
)
check "a second build in the same work directory is refused" saw "$log" 'another build is running'

exit "$fail"
