#!/bin/bash
# Assemble a dist from the reference tree's out/Default the way build.sh step_package does,
# plus tor/ from the tor-build stage (as the runtime image and Flatpak add it).
set -euo pipefail
S=${DAVIDIUM_CHECK_WORK:?set DAVIDIUM_CHECK_WORK to the work folder}
REPO=/home/user/davidium
OUT=$S/r159/src/out/Default
DIST=${1:-$S/dist/davidium}
rm -rf "$DIST"; mkdir -p "$DIST/locales"
cd "$OUT"
for file in chrome chrome_sandbox chrome_crashpad_handler icudtl.dat v8_context_snapshot.bin \
    resources.pak chrome_100_percent.pak chrome_200_percent.pak \
    libEGL.so libGLESv2.so libvk_swiftshader.so libvulkan.so.1 vk_swiftshader_icd.json; do
  [ -e "$file" ] && install -m "$([ -x "$file" ] && echo 0755 || echo 0644)" "$file" "$DIST/"
done
cp locales/*.pak "$DIST/locales/"
mkdir -p "$DIST/mcp"
install -m 0644 "$REPO/docker/mcp/davidium_mcp.py" "$DIST/mcp/"
cp -R "$S/dist_work/ext_test" "$DIST/davidium-extensions"
cp "$REPO/LICENSE" "$REPO/NOTICE" "$DIST/"
cp -R "$REPO/LICENSES" "$DIST/"
mkdir -p "$DIST/share/icons"
cp -R "$REPO/resources/branding/linux/hicolor" "$DIST/share/icons/"
python3 - "$DIST/BUILD-INFO.json" "$REPO" <<'PY'
import json, os, subprocess, sys
out, repo = sys.argv[1:3]
read = lambda n: open(os.path.join(repo, n), encoding='utf-8').read().strip()
info = {'name': 'davidium', 'source_url': 'https://github.com/tuxpepe1893/davidium',
        'source_commit': subprocess.check_output(['git', '-C', repo, 'rev-parse', 'HEAD'], text=True).strip(),
        'target_os': 'linux', 'target_cpu': 'x64', 'chromium_version': read('chromium_version.txt'),
        'ungoogled_revision': read('revision.txt'), 'stand_in': False}
json.dump(info, open(out, 'w', encoding='utf-8'), indent=2, sort_keys=True)
open(out, 'a').write('\n')
PY
du -sh "$DIST"
