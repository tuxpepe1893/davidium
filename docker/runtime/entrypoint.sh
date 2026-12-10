#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Starts davidium in a container: a virtual display, a VNC/noVNC view of it,
# and the browser. With MCP on (the default) the browser is started by the MCP
# launcher (/opt/davidium/mcp/davidium_mcp.py), which keeps the browser's
# DevTools pipe private to itself, so no DevTools port exists. With MCP off the
# browser is started directly. Tor is started by the browser.
#
# Environment (all optional):
#   DAVIDIUM_TOR=0          EXPLICIT direct mode: no Tor, no proxy, traffic leaves
#                           this machine straight to the sites. Off by default;
#                           only exactly "0" turns it on, anything else (or
#                           nothing) keeps Tor. Meant for automation against
#                           sites that block Tor exits.
#   DAVIDIUM_CONNECT_AUTOMATICALLY
#                           1 (the default in this image) makes Tor connect when the browser
#                           starts, by passing --davidium-connect-automatically. Tor Browser
#                           and a desktop davidium start Tor with its network disabled and
#                           wait for a click on "Connect" (about:torconnect there, the home
#                           page here), unless "Always connect automatically" is on. This
#                           image is driven remotely (noVNC, MCP), so waiting for a click
#                           would leave it unusable until someone clicks: it differs from
#                           Tor Browser here on purpose. Any value other than exactly 1 (0,
#                           say) restores Tor Browser's behaviour: Tor waits, nothing
#                           reaches the network, and page loads go to the home page until
#                           Connect is clicked (or the MCP tool davidium_connect is called).
#                           With 1, Tor also keeps trying by itself after a failed attempt:
#                           Tor Browser turns Tor's network off again then and waits for
#                           "Try Again", and nobody would click here. With any other value
#                           Tor stops after a failure like Tor Browser's, and the MCP tool
#                           davidium_connect is the "Try Again".
#                           It has no effect in direct mode (DAVIDIUM_TOR=0).
#   DAVIDIUM_RESOLUTION     Display size, default 1920x1080. The first window is not
#                           maximized: it gets Tor Browser's new-window size (content
#                           area up to 1400x900) if the display is large enough, and
#                           the largest 200x100 step that fits if it is smaller.
#   DAVIDIUM_VNC_PASSWORD   Password for the noVNC view (default: none; the
#                           compose file only publishes it on 127.0.0.1).
#   DAVIDIUM_SANDBOX=0      EXPLICIT opt-out of Chromium's sandbox (--no-sandbox).
#                           The sandbox is on by default and needs the seccomp
#                           profile below. Only exactly "0" turns it off. With the
#                           sandbox off, a renderer exploit runs with this
#                           container user's privileges and nothing contains it.
#   DAVIDIUM_MCP=0          Turn the MCP server off (the browser then starts
#                           without the launcher).
#   DAVIDIUM_URL            Page to open instead of the home page.
#
# The profile is kept in memory. docker-compose.yml mounts a tmpfs at /ram, and the
# browser's user data directory is /ram/profile on it: History, Cookies, IndexedDB,
# Local Storage, the caches and the rest of the profile never touch a disk, like Tor
# Browser's permanent private browsing. Only the Tor data directory, the copied
# extensions, the security level, the MCP token and the bookmarks
# (/data/profile/davidium, the bookmarks in davidium/bookmarks), and the two files
# Local State and First Run, are kept on the /data volume (see ram-profile.sh). Local
# State also holds the settings you chose in chrome://settings that Tor Browser keeps
# (fonts, download folder, home page and so on, see docs/design.md, "Kept across
# restarts"). New Identity keeps bookmarks and settings.
# HOME is on the tmpfs as well. Without a tmpfs at /ram (plain `docker run`), a /dev/shm
# of at least 1 GiB is used, and without that the profile stays on the volume as it was
# before, with a warning. The tmpfs uses RAM only for what is stored in it.
#
# Fonts: only the font set of Tor Browser (FONTCONFIG_FILE=/etc/davidium/fonts.conf)
# is visible to the browser, whatever the host has.
#
# The sandbox (user namespaces) needs a seccomp profile that allows
# unshare(CLONE_NEWUSER) and clone() with CLONE_NEWUSER, CLONE_NEWPID and
# CLONE_NEWNET. Docker's default profile blocks them. docker/runtime/seccomp.json
# is Docker's default profile plus exactly those. docker-compose.yml uses it. To
# run the image with plain `docker run`:
#
#   docker run --security-opt seccomp=docker/runtime/seccomp.json \
#     -p 127.0.0.1:6080:6080 -p 127.0.0.1:9251:9251 --shm-size 2g -v davidium-data:/data \
#     davidium:latest
#
# Where unprivileged user namespaces are off on the host (kernel.unprivileged_userns_clone=0,
# user.max_user_namespaces=0, or AppArmor's apparmor_restrict_unprivileged_userns=1 on
# Ubuntu 23.10 and later), the sandbox cannot start; this script then stops with a
# message instead of running the browser without one. Fix the host setting, or opt out
# with DAVIDIUM_SANDBOX=0 on purpose.

set -euo pipefail

if [ "${1:-}" = -h ] || [ "${1:-}" = --help ]; then
  sed -n '/^# Starts davidium/,/^set -euo/p' "$0" | sed '$d; s/^# \{0,1\}//'
  exit 0
fi

# Only the bundled fonts, the set of Tor Browser. Set here as well as in the image, so
# that an environment given to `docker run` cannot widen it.
export FONTCONFIG_FILE=/etc/davidium/fonts.conf

DATA=/data
# What stays on the volume (Tor data, extensions, security level, MCP token).
PERSIST=$DATA/profile
mkdir -p "$PERSIST" "$DATA/run"

# shellcheck source=docker/runtime/ram-profile.sh
. /usr/local/lib/davidium/ram-profile.sh
ram_base=$(ram_profile_base || true)
if [ -n "$ram_base" ]; then
  ram_profile_init "$PERSIST" "$ram_base"
  PROFILE=$RAM_PROFILE_DIR
  export HOME=$RAM_PROFILE_HOME
  echo "davidium: the profile is in memory ($PROFILE)"
else
  echo "davidium: WARNING: no tmpfs at /ram and no /dev/shm of 1 GiB or more: the profile is written to the volume" >&2
  echo "davidium: start the container with docker compose, or with --tmpfs /ram:uid=1000,gid=1000,mode=700,size=2g" >&2
  PROFILE=$PERSIST
  export HOME=$DATA/home
  mkdir -p "$HOME"
  # A hard stop leaves these behind.
  rm -f "$PROFILE"/Singleton*
fi

# Direct mode is on only for the exact value 0, the same rule the browser uses.
direct=0
[ "${DAVIDIUM_TOR:-1}" = 0 ] && direct=1

if [ "$direct" = 1 ]; then
  echo "davidium: DIRECT MODE (DAVIDIUM_TOR=0): Tor is NOT started and traffic does NOT go through Tor"
fi

# Connect by itself, as the image is driven remotely. Only the exact value 1 does; the browser
# ignores the switch in direct mode, which starts no Tor.
connect=()
if [ "${DAVIDIUM_CONNECT_AUTOMATICALLY:-1}" = 1 ]; then
  connect=(--davidium-connect-automatically)
elif [ "$direct" = 0 ]; then
  echo "davidium: Tor waits for Connect (DAVIDIUM_CONNECT_AUTOMATICALLY is not 1): nothing reaches the network until it is clicked" >&2
fi

# The sandbox is the default. Only the exact value 0 turns it off.
sandbox=()
if [ "${DAVIDIUM_SANDBOX:-1}" = 0 ]; then
  sandbox=(--no-sandbox)
  echo "davidium: WARNING: the browser sandbox is OFF (DAVIDIUM_SANDBOX=0). A renderer exploit is not contained." >&2
elif ! unshare --user true 2>/dev/null; then
  cat >&2 <<'EOF'
davidium: the browser sandbox cannot start: this container may not create user namespaces.
  Start the container with the seccomp profile of this repository:
    docker compose up browser      (docker-compose.yml already does)
    docker run --security-opt seccomp=docker/runtime/seccomp.json ... davidium:latest
  If the profile is in use, the host forbids unprivileged user namespaces (kernel.unprivileged_userns_clone,
  user.max_user_namespaces, or on Ubuntu 23.10 and later kernel.apparmor_restrict_unprivileged_userns).
  To run without the sandbox anyway, on purpose: DAVIDIUM_SANDBOX=0
EOF
  exit 1
fi

export DISPLAY=:99
Xvfb "$DISPLAY" -screen 0 "${DAVIDIUM_RESOLUTION:-1920x1080}x24" -nolisten tcp &
for _ in $(seq 1 50); do
  [ -S /tmp/.X11-unix/X99 ] && break
  sleep 0.1
done
openbox &

vnc_auth=(-nopw)
if [ -n "${DAVIDIUM_VNC_PASSWORD:-}" ]; then
  x11vnc -storepasswd "$DAVIDIUM_VNC_PASSWORD" "$DATA/run/vncpass" >/dev/null
  vnc_auth=(-rfbauth "$DATA/run/vncpass")
fi
x11vnc -display "$DISPLAY" -forever -shared -localhost -quiet "${vnc_auth[@]}" &
websockify --web /usr/share/novnc 6080 localhost:5900 &

browser_args=(
  "${sandbox[@]}"
  "${connect[@]}"
  --user-data-dir="$PROFILE"
  --no-first-run --no-default-browser-check
  --ozone-platform=x11
  --disable-dev-shm-usage
)
# No --start-maximized: the browser sizes its first window itself, as Tor Browser does
# (content area 1400x900 at most, in steps of 200x100, BrowserView::ApplyDavidiumInitialWindowSize);
# a maximized window skips that rule. The default 1920x1080 screen holds that window.

# In memory, the shell stays as the parent: it keeps Local State and First Run on the
# volume, and removes the tmpfs directories when the browser has exited.
run() {
  if [ -n "$ram_base" ]; then
    ram_profile_run "$@"
    exit $?
  fi
  exec "$@"
}

if [ "${DAVIDIUM_MCP:-1}" = 0 ]; then
  run /opt/davidium/chrome "${browser_args[@]}" ${DAVIDIUM_URL:+"$DAVIDIUM_URL"}
fi

# The launcher starts the browser (it keeps the DevTools pipe to itself), serves MCP, and
# exits when the browser exits. It listens on all container interfaces so the published port
# works. It still needs the bearer token, and compose only publishes it on 127.0.0.1 of the
# host.
run python3 /opt/davidium/mcp/davidium_mcp.py \
  --browser /opt/davidium/chrome \
  --host 0.0.0.0 --port 9251 --allow-host davidium \
  --token-file "$PROFILE/davidium/mcp/token" \
  -- "${browser_args[@]}" ${DAVIDIUM_URL:+"$DAVIDIUM_URL"}
