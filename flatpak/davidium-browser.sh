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
# The profile is kept in memory, like Tor Browser's permanent private browsing
# (browser.privatebrowsing.autostart in browser/app/profile/001-base-profile.js):
# the browser's user data directory is $XDG_RUNTIME_DIR/app/<app id>/profile, which is
# on the host's tmpfs (/run/user/<uid>), so History, Cookies, IndexedDB, Local Storage,
# the caches and Sessions are never written to a disk, also after a crash or a hard stop.
# Only what must survive a restart is kept in the persistent directory,
# $XDG_DATA_HOME/profile (~/.var/app/<app id>/data/profile on the host):
#   davidium/     Tor's data directory (the consensus cache), the copied extensions
#                 and the security level. The user data directory has a symbolic link
#                 to it, so the browser finds it at <user data dir>/davidium as always.
#   Local State   Chromium's browser-wide settings (security level, Tor exit setting).
#   First Run     Copied to the tmpfs at start, copied back every 2 seconds when they
#                 changed, and when the browser has exited.
# The profile itself is never copied back: the browser deletes it when it exits
# (patches/davidium/session-reset.patch) and this script removes the rest of the
# tmpfs directory. If the sandbox cannot give a tmpfs, the profile is written to the
# persistent directory as before and a warning is printed. The tmpfs of /run/user is
# limited by the host (by default a share of the RAM) and uses RAM only for what is
# stored in it. Nothing else is written outside the sandbox's own directories: the app
# has no --filesystem permission.
#
# A second `flatpak run` while the browser is open starts a browser that hands its URL to
# the first one (Chromium's singleton), and does not touch the directories.
#
# A restart of the browser (chrome://restart, the Relaunch button of chrome://flags)
# does not go through this script: Chromium starts a new process with the same program
# and command line (upgrade_util::RelaunchChromeBrowser, a plain base::LaunchProcess;
# CHROME_WRAPPER is used only for desktop files) and then the old process exits. The
# new browser process is not a child of this shell, so after its child has exited the
# shell waits for as long as a browser process still has the profile directory as its
# --user-data-dir, and only then copies the files back and removes the directory.
#
# Every argument is passed on to the browser, after the ones this script sets. A
# --user-data-dir argument (the MCP server passes one) names the persistent directory.
# That directory must be empty or a davidium persistent directory (it has a davidium/
# directory and a Local State file, or the marker this script writes): anything else in
# a directory the script is given would be deleted, so the script refuses to start.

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

# The persistent directory. A --user-data-dir among the arguments (up to a "--") replaces
# the default; it is taken out of the arguments, because the browser runs on the tmpfs copy.
persist=${XDG_DATA_HOME:?XDG_DATA_HOME is not set}/profile
browser_arguments=()
parsing=1
for argument in "$@"; do
  if [ "$parsing" = 1 ]; then
    case "$argument" in
      --)
        parsing=0
        ;;
      --user-data-dir=*)
        persist=${argument#*=}
        continue
        ;;
    esac
  fi
  browser_arguments+=("$argument")
done
mkdir -p "$persist"

# Name of the marker file this script writes into a persistent directory.
marker=.davidium-profile

# True when $persist is empty or already a davidium persistent directory (see above).
persist_is_davidium() {
  if [ -f "$persist/$marker" ]; then
    return 0
  fi
  if [ -d "$persist/davidium" ] && [ -f "$persist/Local State" ]; then
    return 0
  fi
  [ -z "$(find "$persist" -mindepth 1 -maxdepth 1 -print -quit)" ]
}

# The profile directory in memory: $XDG_RUNTIME_DIR/app/<app id> is the host's tmpfs
# (Flatpak mounts it into the sandbox). Anything else is not used.
ram_parent=${XDG_RUNTIME_DIR:-}/app/$app_id
ram_profile=
if [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -d "$ram_parent" ] && [ -w "$ram_parent" ]; then
  case $(stat -f -c %T "$ram_parent" 2>/dev/null || true) in
    tmpfs | ramfs) ram_profile=$ram_parent/profile ;;
  esac
fi
if [ -z "$ram_profile" ]; then
  echo "davidium-browser: WARNING: no tmpfs under \$XDG_RUNTIME_DIR: the profile is written to $persist" >&2
fi

# Files of the persistent directory that are copied to the tmpfs and back.
ram_files=("Local State" "First Run")
sync_interval=2

# Copies a file back to the persistent directory when it changed (written next to the
# target and renamed, so a stop in the middle leaves the old file).
sync_back() {
  local name
  for name in "${ram_files[@]}"; do
    if [ -f "$ram_profile/$name" ] && ! cmp -s -- "$ram_profile/$name" "$persist/$name"; then
      cp -p -- "$ram_profile/$name" "$persist/$name.tmp" &&
        mv -f -- "$persist/$name.tmp" "$persist/$name" || true
    fi
  done
}

# Prints the process id of every browser process (not a child process: no --type=) that
# has the profile directory as its --user-data-dir, one per line. This shell is not one of
# them. It reads /proc, which has only the processes of this sandbox.
browser_pids() {
  local cmdline pid argument uses_profile is_child
  for cmdline in /proc/[0-9]*/cmdline; do
    pid=${cmdline#/proc/}
    pid=${pid%/cmdline}
    if [ "$pid" = "$$" ]; then
      continue
    fi
    uses_profile=0
    is_child=0
    while IFS= read -r -d '' argument; do
      case "$argument" in
        "--user-data-dir=$ram_profile") uses_profile=1 ;;
        --type=*) is_child=1 ;;
      esac
    done 2>/dev/null <"$cmdline" || true
    if [ "$uses_profile" = 1 ] && [ "$is_child" = 0 ]; then
      printf '%s\n' "$pid"
    fi
  done
}

browser_child=
# Called from the traps below.
# shellcheck disable=SC2329
forward_signal() {
  local pid
  if [ -n "$browser_child" ]; then
    kill -s "$1" "$browser_child" 2>/dev/null || true
  else
    # The browser started by this shell has exited; a restarted one is running.
    for pid in $(browser_pids); do
      kill -s "$1" "$pid" 2>/dev/null || true
    done
  fi
}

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
# Chromium names its window (Wayland app id, X11 class) after this, and puts
# CHROME_WRAPPER into the desktop files it writes (shell_integration_linux.cc).
export CHROME_DESKTOP=$app_id.desktop
export CHROME_WRAPPER=/app/bin/davidium-browser
export ZYPAK_SPAWN_LATEST_ON_REEXEC=1

# --class: the X11 window class, so that the desktop file's StartupWMClass matches.
# The two features are what the Chromium Flatpaks disable (Cobalt's defaults):
# WebAssemblyTrapHandler misbehaves in the nested sandboxes, and a Flatpak cannot
# write the autostart entries that DesktopPWAsRunOnOsLogin would create.
browser_command=(
  zypak-wrapper.sh "$app/chrome"
  --no-first-run
  --no-default-browser-check
  --class="$app_id"
  "--disable-features=WebAssemblyTrapHandler,DesktopPWAsRunOnOsLogin"
)

# No tmpfs: the profile is in the persistent directory, as before.
if [ -z "$ram_profile" ]; then
  exec "${browser_command[@]}" --user-data-dir="$persist" "${browser_arguments[@]}"
fi

# One start owns the directories; the lock is on a file of the tmpfs, so that it is gone
# with it. A second start is only a client of the running browser.
exec 9>"$ram_parent/profile.lock"
if ! flock -n 9; then
  exec 9>&-
  exec "${browser_command[@]}" --user-data-dir="$ram_profile" "${browser_arguments[@]}"
fi

# This start owns them. Refuse a directory that is not a davidium one, before anything is
# deleted.
if ! persist_is_davidium; then
  echo "davidium-browser: $persist is not empty and is not a davidium profile directory" \
    "(no $marker file, or no davidium/ and Local State): not touching it" >&2
  exit 2
fi
# Leftovers of an earlier run that did not end cleanly are removed.
rm -rf -- "$ram_profile"
mkdir -p "$ram_profile" "$persist/davidium"
chmod 700 "$ram_profile" "$persist/davidium"
: >"$persist/$marker"
ln -s "$persist/davidium" "$ram_profile/davidium"
# Anything else in the persistent directory is a profile that an older version wrote
# there: delete it.
find "$persist" -mindepth 1 -maxdepth 1 ! -name davidium ! -name 'Local State' \
  ! -name 'First Run' ! -name "$marker" -exec rm -rf -- {} +
for name in "${ram_files[@]}"; do
  if [ -f "$persist/$name" ]; then
    cp -p -- "$persist/$name" "$ram_profile/$name"
  fi
done

# Keeps the copies on the persistent directory current. It ends by itself when this shell
# is gone, and it does not hold the lock.
(
  while sleep "$sync_interval" && kill -0 "$$" 2>/dev/null; do
    sync_back
  done
) 9>&- &
syncer=$!

trap 'forward_signal TERM' TERM
trap 'forward_signal INT' INT
trap 'forward_signal HUP' HUP

# The browser is a child, so that the directories can be cleaned when it has exited. It
# keeps the standard input and the file descriptors the MCP launcher passes (3 and 4),
# and not the lock.
"${browser_command[@]}" --user-data-dir="$ram_profile" "${browser_arguments[@]}" <&0 9>&- &
browser_child=$!
status=0
while :; do
  wait "$browser_child" && status=0 || status=$?
  if ! kill -0 "$browser_child" 2>/dev/null; then
    break
  fi
done
browser_child=

# The browser may have started its replacement before it exited (chrome://restart, see
# the top of this file). Keep the directories while a browser process still uses them. It
# takes two empty checks in a row, half a second apart, to be sure there is none.
quiet=0
while [ "$quiet" -lt 2 ]; do
  if [ -n "$(browser_pids)" ]; then
    quiet=0
  else
    quiet=$((quiet + 1))
  fi
  sleep 0.5
done

kill "$syncer" 2>/dev/null || true
sync_back
rm -rf -- "$ram_profile"
exit "$status"
