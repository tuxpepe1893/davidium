#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Starts davidium in a container: a virtual display, a VNC/noVNC view of it,
# and the browser. The browser starts Tor and the MCP server by itself.
#
# Environment (all optional):
#   DAVIDIUM_HOST_COUNTRY   Two-letter country of this machine, for the default
#                           Tor exit. Skips the lookup below.
#   DAVIDIUM_GEOLOOKUP=0    Do not look the country up. The exit is then random.
#   DAVIDIUM_TOR=0          EXPLICIT direct mode: no Tor, no proxy, traffic leaves
#                           this machine straight to the sites. Off by default;
#                           only exactly "0" turns it on, anything else (or
#                           nothing) keeps Tor. Skips the country lookup. Meant
#                           for automation against sites that block Tor exits.
#   DAVIDIUM_RESOLUTION     Display size, default 1920x1080.
#   DAVIDIUM_VNC_PASSWORD   Password for the noVNC view (default: none; the
#                           compose file only publishes it on 127.0.0.1).
#   DAVIDIUM_SANDBOX=1      Use Chromium's sandbox. Needs a container that allows
#                           it (user namespaces); otherwise the browser exits.
#   DAVIDIUM_MCP=0          Turn the MCP server off.
#   DAVIDIUM_URL            Page to open instead of the home page.
#
# The country lookup is the ONE connection made outside Tor: a single HTTPS
# request to Cloudflare's trace endpoint, answered with this machine's public IP
# and country. It is cached for a day in /data. Set DAVIDIUM_HOST_COUNTRY or
# DAVIDIUM_GEOLOOKUP=0 to avoid it. In direct mode (DAVIDIUM_TOR=0) the whole
# browser connects directly, and this lookup is not made at all.

set -euo pipefail

DATA=/data
PROFILE=$DATA/profile
export HOME=$DATA/home
mkdir -p "$PROFILE" "$HOME" "$DATA/run"
# A hard stop leaves these behind, and the MCP server must not read stale ones.
rm -f "$PROFILE/DevToolsActivePort" "$PROFILE"/Singleton*

country_cache=$DATA/host-country
lookup_country() {
  if [ -n "${DAVIDIUM_HOST_COUNTRY:-}" ]; then
    echo "$DAVIDIUM_HOST_COUNTRY"
    return
  fi
  [ "${DAVIDIUM_GEOLOOKUP:-1}" = 0 ] && return
  if [ -f "$country_cache" ] && [ -n "$(find "$country_cache" -mmin -1440 2>/dev/null)" ]; then
    cat "$country_cache"
    return
  fi
  local code
  code=$(curl -fsS --max-time 8 https://1.1.1.1/cdn-cgi/trace 2>/dev/null |
         sed -n 's/^loc=\([A-Za-z][A-Za-z]\)$/\1/p' | head -n1 || true)
  if [ -n "$code" ]; then
    echo "$code" | tee "$country_cache"
  fi
}

# Direct mode is on only for the exact value 0, the same rule the browser uses.
direct=0
[ "${DAVIDIUM_TOR:-1}" = 0 ] && direct=1

if [ "$direct" = 1 ]; then
  echo "davidium: DIRECT MODE (DAVIDIUM_TOR=0): Tor is NOT started and traffic does NOT go through Tor; no country lookup"
else
  country=$(lookup_country || true)
  if [ -n "$country" ]; then
    export DAVIDIUM_HOST_COUNTRY=$country
    echo "davidium: host country $country (default Tor exit)"
  else
    echo "davidium: host country unknown, Tor will choose the exit"
  fi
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

sandbox=(--no-sandbox)
[ "${DAVIDIUM_SANDBOX:-0}" = 1 ] && sandbox=()

args=(
  --user-data-dir="$PROFILE"
  --no-first-run --no-default-browser-check
  --ozone-platform=x11
  --disable-dev-shm-usage
  --start-maximized
  # The MCP server listens on all container interfaces so the published port
  # works. It still needs the bearer token, and compose only publishes it on
  # 127.0.0.1 of the host.
  --davidium-mcp-host=0.0.0.0
  --davidium-mcp-allow-host=davidium
)
[ "${DAVIDIUM_MCP:-1}" = 0 ] && args+=(--davidium-no-mcp)

exec /opt/davidium/chrome "${sandbox[@]}" "${args[@]}" ${DAVIDIUM_URL:+"$DAVIDIUM_URL"}
