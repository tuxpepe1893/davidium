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
#   DAVIDIUM_HOST_COUNTRY   Two-letter country of this machine, for the default
#                           Tor exit. Nothing looks it up: if you do not set it,
#                           Tor chooses the exit country.
#   DAVIDIUM_TOR=0          EXPLICIT direct mode: no Tor, no proxy, traffic leaves
#                           this machine straight to the sites. Off by default;
#                           only exactly "0" turns it on, anything else (or
#                           nothing) keeps Tor. Meant for automation against
#                           sites that block Tor exits.
#   DAVIDIUM_RESOLUTION     Display size, default 1920x1080.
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

DATA=/data
PROFILE=$DATA/profile
export HOME=$DATA/home
mkdir -p "$PROFILE" "$HOME" "$DATA/run"
# A hard stop leaves these behind.
rm -f "$PROFILE"/Singleton*

# Direct mode is on only for the exact value 0, the same rule the browser uses.
direct=0
[ "${DAVIDIUM_TOR:-1}" = 0 ] && direct=1

if [ "$direct" = 1 ]; then
  echo "davidium: DIRECT MODE (DAVIDIUM_TOR=0): Tor is NOT started and traffic does NOT go through Tor"
else
  # Optional, set by the user. Nothing here makes a connection to find it out.
  country=${DAVIDIUM_HOST_COUNTRY:-}
  if [ -n "$country" ] && ! [[ $country =~ ^[A-Za-z]{2}$ ]]; then
    echo "davidium: DAVIDIUM_HOST_COUNTRY must be a two-letter country code, ignoring '$country'" >&2
    country=
  fi
  if [ -n "$country" ]; then
    export DAVIDIUM_HOST_COUNTRY=$country
    echo "davidium: host country $country (default Tor exit)"
  else
    unset DAVIDIUM_HOST_COUNTRY
    echo "davidium: host country not set, Tor will choose the exit"
  fi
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
  --user-data-dir="$PROFILE"
  --no-first-run --no-default-browser-check
  --ozone-platform=x11
  --disable-dev-shm-usage
  --start-maximized
)

if [ "${DAVIDIUM_MCP:-1}" = 0 ]; then
  exec /opt/davidium/chrome "${browser_args[@]}" ${DAVIDIUM_URL:+"$DAVIDIUM_URL"}
fi

# The launcher starts the browser (it keeps the DevTools pipe to itself), serves MCP, and
# exits when the browser exits. It listens on all container interfaces so the published port
# works. It still needs the bearer token, and compose only publishes it on 127.0.0.1 of the
# host.
exec python3 /opt/davidium/mcp/davidium_mcp.py \
  --browser /opt/davidium/chrome \
  --host 0.0.0.0 --port 9251 --allow-host davidium \
  --token-file "$PROFILE/davidium/mcp/token" \
  -- "${browser_args[@]}" ${DAVIDIUM_URL:+"$DAVIDIUM_URL"}
