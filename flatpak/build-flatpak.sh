#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Builds the davidium Flatpak inside Docker. flatpak-builder runs in a container;
# the host only stages files (bash, coreutils, python3) and runs docker.
# See --help.

set -euo pipefail

APP_ID=io.github.tuxpepe1893.Davidium
BRANCH=stable
FLATHUB_REPO=https://dl.flathub.org/repo/flathub.flatpakrepo
DEFAULT_IMAGE=ghcr.io/flathub-infra/flatpak-github-actions:freedesktop-26.08
# Docker volume for the container's Flatpak installation (runtimes, base app).
VOLUME=${DAVIDIUM_FLATPAK_VOLUME:-davidium-flatpak-system}

usage() {
  cat <<'EOF'
Usage: flatpak/build-flatpak.sh [options]

Builds io.github.tuxpepe1893.Davidium as a Flatpak bundle, in Docker.

The browser is not compiled here. It is the output of the browser build
(docker compose --profile build run --rm build  ->  build/work/dist/davidium). This
script puts that directory, the manifest and the launchers in a staging directory,
and flatpak-builder builds Tor (from source), libevent, zypak and the font package
around it and writes the bundle.

Options:
  --dist DIR      The browser build output. Default: build/work/dist/davidium for
                  x86_64, build/work/dist/davidium-linux-arm64 for aarch64.
  --stand-in      Build with a stand-in browser instead: a directory with the right
                  files and a `chrome` that only prints a message. It checks that
                  Tor, libevent, zypak, the fonts and the metadata build, without a
                  Chromium build. The bundle it makes is NOT a browser; it is named
                  davidium-STANDIN-...flatpak and BUILD-INFO.json says stand_in true.
  --arch ARCH     x86_64 (default) or aarch64. A foreign architecture needs qemu
                  binfmt on the Docker host (flatpak-builder runs the build under
                  emulation), and an arm64 dist. Only x86_64 has been tried.
  --out DIR       Output directory. Default: build/flatpak (ignored by git). It gets
                  the bundle (davidium-<chromium version>-<arch>.flatpak), its
                  .sha256, the OSTree repo (repo/) and flatpak-builder's cache
                  (state/, which makes the next build much faster).
  --image IMAGE   Build image. Default: ghcr.io/flathub-infra/flatpak-github-actions:freedesktop-26.08
                  (flatpak-builder, Flatpak, the 26.08 runtime and SDK; it is the
                  image Flathub's GitHub Action uses). Env: DAVIDIUM_FLATPAK_IMAGE.
  --narrow        Run the container with SYS_ADMIN and unconfined seccomp/AppArmor
                  instead of --privileged. Less access, but not every host allows it.
  -h, --help      This text.

Environment:
  DAVIDIUM_FLATPAK_IMAGE        Same as --image.
  DAVIDIUM_FLATPAK_VOLUME       Name of the Docker volume that holds the container's Flatpak
                                installation (default davidium-flatpak-system). It starts as
                                a copy of the image's runtime and SDK and keeps what
                                flatpak-builder installs (the base app), so later builds
                                download nothing. `docker volume rm` it to start over.
  DAVIDIUM_FLATPAK_DOCKER_ARGS  Extra arguments for `docker run`, split at spaces. For a
                                network that needs a proxy or its own CA certificate, for
                                example: "--network host -e HTTPS_PROXY=http://127.0.0.1:3128
                                -v /etc/ssl/my-ca.pem:/ca.pem:ro -e SSL_CERT_FILE=/ca.pem".

Publish a release (the maintainer; no GitHub runner can build the browser):

  Pushing a tag such as 159.0.8154.58-1 makes .github/workflows/release-on-tag.yml open a
  DRAFT release (nothing is public). Build the browser and this bundle (no --stand-in),
  then, in build/flatpak:

    sha256sum -c davidium-[0-9]*-x86_64.flatpak.sha256
    gh release upload <tag> davidium-[0-9]*-x86_64.flatpak davidium-[0-9]*-x86_64.flatpak.sha256
    gh release edit <tag> --draft=false

  Never upload a davidium-STANDIN-* bundle: it is a test bundle, not a browser.
  docs/building.md, "Publish the Flatpak", has the details.

Install and run the result:

  flatpak install --user build/flatpak/davidium-<version>-x86_64.flatpak
  flatpak run io.github.tuxpepe1893.Davidium
  flatpak run io.github.tuxpepe1893.Davidium --mcp --transport stdio    # MCP server

The bundle names the Flathub runtime repository, so the runtime and
org.chromium.Chromium.BaseApp 26.08 are installed from Flathub at that point.

`flatpak update` updates only that runtime and base app. The bundle has no repository
for davidium itself (this script passes --runtime-repo to flatpak build-bundle, and no
--repo-url), and the browser has no update check by design. A new davidium version is
installed by hand: uninstall the old one (flatpak uninstall --user
io.github.tuxpepe1893.Davidium; bookmarks and settings stay) and install the new bundle.

Why the container needs extra privileges
  flatpak-builder builds every module inside bubblewrap (bwrap), which creates
  user, mount and PID namespaces and mounts /proc. Docker's default seccomp profile
  and AppArmor profile forbid that, so the container is started with --privileged
  (what Flathub's own CI does), or with --narrow. flatpak-builder is also run with
  --disable-rofiles-fuse: its default is to use a FUSE file system (rofiles-fuse)
  to make cache checkouts cheap, which needs /dev/fuse and mounting inside the
  container; without it flatpak-builder copies files instead, which works anywhere.
  /var/lib/flatpak is a volume, not the image's own layers: updating a runtime that is
  in the image's overlay file system fails with "Invalid cross-device link".

Permissions (finish-args in the manifest), and why each one is there
  --require-version=1.8.2   zypak needs the Flatpak portal's expose-pids sub-sandbox.
  --share=network           Tor connects out; Chromium talks to Tor on 127.0.0.1. Flatpak
                            has no narrower network permission. Because it shares the
                            host's network namespace, Tor's SOCKS port (127.0.0.1:9250)
                            is a loopback port of the host as well, like with a native
                            install, and so is the MCP port 9251 with --mcp (HTTP
                            transport; --transport stdio opens no port). The SOCKS port
                            has no access control (no SocksPolicy, and SOCKS is
                            unauthenticated): while the browser runs, any local process
                            of any user can use the browser's Tor as a proxy, on circuits
                            of its own (Tor keeps streams with other SOCKS credentials
                            apart). Tor Browser's default is the same (TCP, 127.0.0.1:9150).
                            Tor's control port is not reachable that way: it is a Unix
                            socket in the private Tor data directory, with cookie
                            authentication. The MCP port needs a bearer token. Hardening:
                            https://github.com/tuxpepe1893/davidium/issues/49
  --socket=wayland, --socket=fallback-x11
                            Display. X11 only when there is no Wayland. No --share=ipc:
                            Chromium then does not use X11 shared memory (it honours
                            QT_X11_NO_MITSHM, which Flatpak sets).
  --socket=pulseaudio       Sound output. The socket also allows capture (a microphone),
                            but web pages have no capture API in davidium
                            (navigator.mediaDevices and getUserMedia are hidden, see
                            docs/design.md).
  --device=dri              GPU (WebGL, compositing, video decoding).
  --env=FONTCONFIG_FILE=/app/etc/davidium/fonts.conf
                            Only the bundled Tor Browser fonts are visible.
  Not granted, and what happens instead:
  --filesystem (any)        Downloads: the browser asks where to save every file and
                            Chromium's file chooser is the xdg-desktop-portal FileChooser
                            (ui/shell_dialogs/select_file_dialog_linux_portal.cc; it is
                            used whenever D-Bus support is built in). The browser must
                            therefore ask where to save each download (Tor Browser does
                            the same: browser.download.useDownloadDir=false). Uploads
                            also go through the portal.
  --talk-name=...           None. Chromium reaches these without any: the file chooser,
                            print, settings, network monitor, proxy, location and secret
                            portals (org.freedesktop.portal.* is always allowed) and the
                            accessibility bus. Left out on purpose:
                            org.freedesktop.Notifications (Chromium has no notification
                            portal; desktop notifications are not available),
                            org.freedesktop.secrets and KWallet (the Secret portal is
                            used for the cookie key), org.freedesktop.ScreenSaver and
                            org.gnome.SessionManager (a playing video does not keep the
                            screen awake), org.freedesktop.FileManager1 (no "show in
                            folder"), com.canonical.AppMenu.Registrar, org.mpris.*
                            (no media keys or cover art for the desktop to see), the dconf
                            and KDE proxy settings.
  --system-talk-name=...    None (UPower, Avahi, BlueZ are not used by a Tor browser).
  --device=all              No camera or USB. FIDO, Bluetooth and smart cards (pcsc) are
                            off too.
  --socket=cups             No physical printing; "Save as PDF" works. To allow it:
                            flatpak override --user --socket=cups io.github.tuxpepe1893.Davidium
  --persist                 None: what is kept (Tor's data, the bookmarks in
                            profile/davidium/bookmarks, Local State with your settings)
                            is in the app's own data directory, which Flatpak keeps
                            anyway; the rest of the profile is in memory and is deleted
                            at exit.
  Compared with the two Chromium Flatpaks on Flathub (their manifests, read on 2026-12-10;
  org.chromium.Chromium is on runtime 25.08, ungoogled-chromium on 26.08 like davidium):
  org.chromium.Chromium (finish-args) grants --filesystem=home,
  --filesystem=/run/.heim_org.h5l.kcm-socket, --device=all, --share=ipc, --socket=cups,
  --socket=x11, --system-talk-name for org.bluez, org.freedesktop.Avahi and
  org.freedesktop.UPower, 8 --talk-name entries (AppMenu.Registrar, FileManager1,
  Notifications, ScreenSaver, secrets, kwalletd5, kwalletd6, SessionManager),
  --own-name=org.mpris.MediaPlayer2.chromium.*, and --env=LD_LIBRARY_PATH for its codecs
  extension. It does not grant pcsc, bluetooth, xdg-download, xdg-desktop, /tmp or
  --persist.
  io.github.ungoogled_software.ungoogled_chromium (finish-args) has no --filesystem=home.
  It grants --device=all, --share=ipc, --socket=cups, --socket=pcsc, --allow=bluetooth,
  --socket=x11, the same three --system-talk-name entries, 14 --talk-name entries (the 8
  above, org.gnome.ScreenSaver, org.gnome.Mutter.IdleMonitor.*, org.cinnamon.ScreenSaver,
  org.mate.ScreenSaver, org.xfce.ScreenSaver and ca.desrt.dconf), the same --own-name, the
  filesystems xdg-download, xdg-desktop, /tmp, xdg-run/pipewire-0, xdg-run/dconf,
  ~/.config/dconf (read-only), ~/.config/kioslaverc, /run/.heim_org.h5l.kcm-socket and
  home/.local/share/applications and icons (create, for PWAs), --persist=.pki, and the
  environment variables DCONF_USER_CONFIG_DIR, GIO_EXTRA_MODULES and GSETTINGS_BACKEND.
  davidium grants none of those, uses --socket=fallback-x11 where both have --socket=x11,
  and adds --env=FONTCONFIG_FILE and two shader-cache variables, which neither has. Both
  are built from source with Flathub's "flatpak: Add initial sandbox support" patch for
  Chromium; davidium is built by docker/build/build.sh, so it uses zypak (as the Brave
  and Google Chrome Flatpaks do) instead of that patch.
EOF
}

die() {
  echo "build-flatpak.sh: $*" >&2
  exit 2
}

# ---------------------------------------------------------------------------------------
# Inside the container. Called by the host part below, never directly.
# ---------------------------------------------------------------------------------------
if [ "${1:-}" = --in-container ]; then
  shift
  arch=$1
  bundle=$2
  cd /out/stage
  # The state directory belongs to the host user (see the chown below), and this
  # runs as root, so git would refuse the git mirrors in it as "dubious ownership"
  # on the next run. The container is thrown away afterwards.
  git config --global --add safe.directory '*'
  # --disable-rofiles-fuse: see "Why the container needs extra privileges" in --help.
  # --install-deps-from=flathub: org.chromium.Chromium.BaseApp is not in the image.
  # --default-branch: the manifest's "branch" key is the same; the option is explicit.
  flatpak-builder \
    --arch="$arch" \
    --force-clean \
    --disable-rofiles-fuse \
    --install-deps-from=flathub \
    --state-dir=/out/state \
    --repo=/out/repo \
    --default-branch=$BRANCH \
    /out/build "$APP_ID.yml"
  flatpak build-bundle \
    --arch="$arch" \
    --runtime-repo=$FLATHUB_REPO \
    /out/repo "/out/$bundle" "$APP_ID" $BRANCH
  (cd /out && sha256sum "$bundle" >"$bundle.sha256")
  # The host user owns the results, not root.
  chown -R "${HOST_UID:-0}:${HOST_GID:-0}" /out
  exit 0
fi

# ---------------------------------------------------------------------------------------
# On the host.
# ---------------------------------------------------------------------------------------
repo=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
dist=
out=$repo/build/flatpak
arch=x86_64
stand_in=0
image=${DAVIDIUM_FLATPAK_IMAGE:-$DEFAULT_IMAGE}
privileges=(--privileged)

while [ $# -gt 0 ]; do
  case "$1" in
    --dist) dist=${2:?--dist needs a directory}; shift 2 ;;
    --stand-in) stand_in=1; shift ;;
    --arch) arch=${2:?--arch needs x86_64 or aarch64}; shift 2 ;;
    --out) out=${2:?--out needs a directory}; shift 2 ;;
    --image) image=${2:?--image needs an image name}; shift 2 ;;
    --narrow) privileges=(--cap-add SYS_ADMIN --security-opt seccomp=unconfined --security-opt apparmor=unconfined); shift ;;
    -h | --help) usage; exit 0 ;;
    *) die "unknown option: $1 (see --help)" ;;
  esac
done

case "$arch" in
  x86_64) cpu=x64; default_dist=davidium ;;
  aarch64) cpu=arm64; default_dist=davidium-linux-arm64 ;;
  *) die "--arch must be x86_64 or aarch64, not $arch" ;;
esac
command -v docker >/dev/null || die "docker is required (everything in this project runs in Docker)"

mkdir -p "$out"
out=$(cd "$out" && pwd)
stage=$out/stage
rm -rf "$stage"
mkdir -p "$stage"

# The Flatpak sources: the manifest and everything it refers to.
cp -a "$repo/flatpak/." "$stage/"
rm -rf "$stage/tools"

if [ "$stand_in" = 1 ]; then
  # A tree with the files the manifest installs, and a chrome that is not a browser.
  d=$stage/dist
  mkdir -p "$d/locales" "$d/mcp" "$d/share/icons" \
    "$d/davidium-extensions/noscript" "$d/davidium-extensions/ubol"
  printf '#!/bin/sh\necho "This is the stand-in of the davidium Flatpak build check. It is not a browser." >&2\nexit 1\n' >"$d/chrome"
  printf '#!/bin/sh\nexit 1\n' >"$d/chrome_sandbox"
  printf '#!/bin/sh\nexit 1\n' >"$d/chrome_crashpad_handler"
  chmod 755 "$d/chrome" "$d/chrome_sandbox" "$d/chrome_crashpad_handler"
  : >"$d/icudtl.dat"
  : >"$d/resources.pak"
  : >"$d/locales/en-US.pak"
  cp "$repo/docker/mcp/davidium_mcp.py" "$d/mcp/"
  for extension in noscript ubol; do
    echo stand-in >"$d/davidium-extensions/$extension/.davidium-bundle-id"
    echo '{}' >"$d/davidium-extensions/$extension/manifest.json"
  done
  cp "$repo/LICENSE" "$repo/NOTICE" "$d/"
  cp -r "$repo/LICENSES" "$d/"
  cp -r "$repo/resources/branding/linux/hicolor" "$d/share/icons/"
  version=$(tr -d '[:space:]' <"$repo/chromium_version.txt")
  printf '{\n  "name": "davidium",\n  "stand_in": true,\n  "target_os": "linux",\n  "target_cpu": "%s",\n  "chromium_version": "%s"\n}\n' \
    "$cpu" "$version" >"$d/BUILD-INFO.json"
  bundle=davidium-STANDIN-$version-$arch.flatpak
else
  [ -n "$dist" ] || dist=$repo/build/work/dist/$default_dist
  [ -d "$dist" ] || die "$dist does not exist. Build the browser first (docker compose --profile build run --rm build), or give --dist DIR, or use --stand-in to check the packaging only."
  dist=$(cd "$dist" && pwd)
  for required in chrome chrome_sandbox chrome_crashpad_handler icudtl.dat resources.pak mcp/davidium_mcp.py \
      davidium-extensions/noscript/.davidium-bundle-id davidium-extensions/ubol/.davidium-bundle-id \
      share/icons/hicolor/scalable/apps/davidium.svg LICENSE NOTICE LICENSES/GPL-3.0.txt; do
    [ -e "$dist/$required" ] || die "$dist has no $required: it is not the output of docker/build/build.sh"
  done
  [ -x "$dist/chrome" ] || die "$dist/chrome is not executable"
  version=$(tr -d '[:space:]' <"$repo/chromium_version.txt")
  if [ -f "$dist/BUILD-INFO.json" ]; then
    # One python3 run reads all three fields; -I keeps the current directory out of its path.
    info=$(python3 -I -c 'import json, sys; d = json.load(open(sys.argv[1])); print(d.get("stand_in", False), d.get("target_cpu", ""), d.get("chromium_version", ""))' "$dist/BUILD-INFO.json")
    read -r is_stand_in info_cpu info_version <<<"$info"
    [ "$is_stand_in" = False ] || die "$dist is a stand-in build, not a browser"
    [ -z "$info_cpu" ] || [ "$info_cpu" = "$cpu" ] || die "$dist was built for $info_cpu, but --arch $arch needs $cpu"
    [ -z "$info_version" ] || version=$info_version
  else
    echo "warning: $dist has no BUILD-INFO.json; assuming chromium_version.txt and $cpu" >&2
  fi
  # A hard link copy when possible (the dist is hundreds of MB).
  cp -al "$dist" "$stage/dist" 2>/dev/null || cp -a "$dist" "$stage/dist"
  bundle=davidium-$version-$arch.flatpak
fi

extra_args=()
if [ -n "${DAVIDIUM_FLATPAK_DOCKER_ARGS:-}" ]; then
  read -r -a extra_args <<<"$DAVIDIUM_FLATPAK_DOCKER_ARGS"
fi

rm -rf "$out/build"
echo "==> building $bundle with $image"
docker run --rm "${privileges[@]}" "${extra_args[@]}" \
  -e HOST_UID="$(id -u)" -e HOST_GID="$(id -g)" \
  -v "$out:/out" \
  -v "$VOLUME:/var/lib/flatpak" \
  "$image" \
  bash /out/stage/build-flatpak.sh --in-container "$arch" "$bundle"

rm -rf "$stage" "$out/build"
echo "==> $out/$bundle"
echo "    install: flatpak install --user $out/$bundle"
