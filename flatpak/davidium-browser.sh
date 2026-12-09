#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Starts the browser inside the Flatpak sandbox, through zypak. Installed as
# /app/bin/davidium-browser. People run `davidium` (davidium.sh), which calls
# this; the MCP server (`davidium --mcp`) also starts the browser through it,
# as its --browser executable.
#
# Zypak makes Chromium's own sandbox work in a Flatpak: the renderers, the zygote
# and the utility processes that Chromium wants to sandbox are started with
# `flatpak-spawn --sandbox` (the org.freedesktop.portal.Flatpak portal). There is
# no --no-sandbox here, and the sandbox switches below are refused. If zypak cannot
# start a sandbox (Flatpak older than 1.8.2, or the host forbids user namespaces),
# the browser exits with Chromium's own error instead of running unsandboxed.
#
# The profile is $XDG_DATA_HOME/profile (~/.var/app/<app id>/data/profile on the
# host). The browser keeps Tor's data directory, the copied extensions and its
# security level there, in <profile>/davidium/. Nothing else is written outside
# the sandbox's own directories: the app has no --filesystem permission.
#
# Every argument is passed on to the browser, after the ones this script sets.

set -euo pipefail

app=/app/davidium
app_id=io.github.tuxpepe1893.Davidium

if [ ! -f /.flatpak-info ]; then
  echo "davidium-browser: this script runs inside the $app_id Flatpak only" >&2
  exit 1
fi

# These would turn Chromium's sandbox off. Nothing in this Flatpak needs them, and a
# sealed browser should not start without its sandbox because of a stray argument.
for argument in "$@"; do
  case "$argument" in
    --)
      break
      ;;
    --no-sandbox | --disable-setuid-sandbox | --disable-namespace-sandbox | \
      --disable-seccomp-filter-sandbox | --disable-gpu-sandbox | --no-zygote | \
      --single-process)
      echo "davidium-browser: $argument is not allowed in the Flatpak" >&2
      exit 2
      ;;
  esac
done

profile=${XDG_DATA_HOME:?XDG_DATA_HOME is not set}/profile
mkdir -p "$profile"

machine=$(uname -m)

# Environment that the Chromium Flatpaks set through Cobalt
# (https://github.com/refi64/cobalt, src/cobalt-launcher.c), minus what is not needed here.
# /tmp is a private tmpfs, and the nested sandboxes zypak starts get their own; /var/tmp is
# shared between them.
export TMPDIR=/var/tmp
# Mesa and Vulkan drivers from the org.freedesktop.Platform.GL extension.
export LIBGL_DRIVERS_PATH=/usr/lib/$machine-linux-gnu/GL/lib/dri
export VK_DRIVER_FILES=/usr/lib/$machine-linux-gnu/GL/vulkan/icd.d
export XCURSOR_PATH=/app/share/icons:/usr/share/icons:/usr/share/pixmaps:/usr/share/runtime/share/icons:/run/host/share/icons
# Chromium names its window (Wayland app id, X11 class) after this, and restarts
# itself (chrome://restart) through this script.
export CHROME_DESKTOP=$app_id.desktop
export CHROME_WRAPPER=/app/bin/davidium-browser
export ZYPAK_SPAWN_LATEST_ON_REEXEC=1

# --class: the X11 window class, so that the desktop file's StartupWMClass matches.
# The two features are what the Chromium Flatpaks disable (Cobalt's defaults):
# WebAssemblyTrapHandler misbehaves in the nested sandboxes, and a Flatpak cannot
# write the autostart entries that DesktopPWAsRunOnOsLogin would create.
exec zypak-wrapper.sh "$app/chrome" \
  --user-data-dir="$profile" \
  --no-first-run \
  --no-default-browser-check \
  --class="$app_id" \
  --disable-features=WebAssemblyTrapHandler,DesktopPWAsRunOnOsLogin \
  "$@"
