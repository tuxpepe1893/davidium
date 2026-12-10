#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# The command of the io.github.tuxpepe1893.Davidium Flatpak (/app/bin/davidium).
#
#   flatpak run io.github.tuxpepe1893.Davidium [browser arguments] [URL...]
#       Starts the browser (through davidium-browser, which starts it through zypak).
#
#   flatpak run io.github.tuxpepe1893.Davidium --mcp [server options] [-- browser arguments]
#       Starts the browser under the MCP server (docker/mcp/davidium_mcp.py), which owns the
#       browser's DevTools pipe and serves MCP on stdio or on loopback HTTP. The server
#       options are the ones of davidium_mcp.py (--transport, --host, --port, --token-file,
#       --read-only, ...; try `--mcp --help`). Defaults added here when you give none:
#       --user-data-dir (the browser's profile) and, for the HTTP transport,
#       --token-file $XDG_DATA_HOME/mcp/token.
#       With the stdio transport an agent starts it as
#           flatpak run io.github.tuxpepe1893.Davidium --mcp --transport stdio
#
# Like Tor Browser, the browser starts Tor with its network disabled and waits for a click on
# "Connect" on its home page (or "Always connect automatically" being on). Nothing here changes
# that: this script passes no --davidium-connect-automatically, unlike the Docker image, which
# is driven remotely. Under --mcp, the MCP tool davidium_connect is the click.
#
# Tor is always used. The browser's explicit direct mode (--davidium-no-tor, or
# DAVIDIUM_TOR=0 in the environment, e.g. flatpak run --env=DAVIDIUM_TOR=0 ...) is
# the browser's own opt-in; this script never turns it on.

set -euo pipefail

app=/app/davidium
data=${XDG_DATA_HOME:?XDG_DATA_HOME is not set}

if [ "${1:-}" != --mcp ]; then
  exec /app/bin/davidium-browser "$@"
fi
shift

# Server options come first, browser arguments after the first "--".
server=()
browser=()
while [ $# -gt 0 ]; do
  if [ "$1" = -- ]; then
    shift
    browser=("$@")
    break
  fi
  server+=("$1")
  shift
done

transport=http
have_token=0
have_profile=0
index=0
while [ $index -lt ${#server[@]} ]; do
  case "${server[$index]}" in
    --transport) transport=${server[$((index + 1))]:-} ;;
    --transport=*) transport=${server[$index]#*=} ;;
    --token-file | --token-file=*) have_token=1 ;;
    --user-data-dir | --user-data-dir=*) have_profile=1 ;;
  esac
  index=$((index + 1))
done

if [ $have_profile = 0 ]; then
  server+=(--user-data-dir "$data/profile")
fi
if [ "$transport" = http ] && [ $have_token = 0 ]; then
  mkdir -p "$data/mcp"
  chmod 700 "$data/mcp"
  server+=(--token-file "$data/mcp/token")
fi

# python3 is part of the Freedesktop runtime. The script uses only its standard library.
exec python3 -I "$app/mcp/davidium_mcp.py" \
  --browser /app/bin/davidium-browser \
  "${server[@]}" \
  -- "${browser[@]}"
