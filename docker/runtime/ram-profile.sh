#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Sourced by docker/runtime/entrypoint.sh (installed as
# /usr/local/lib/davidium/ram-profile.sh). Keeps the browser's profile in memory,
# the way Tor Browser keeps its profile in memory (browser.privatebrowsing.autostart,
# browser.cache.disk.enable=false, permissions.memory_only, sessionstore.privacy_level=2
# in browser/app/profile/001-base-profile.js): History, Cookies, IndexedDB, Local
# Storage, Cache Storage, Sessions, Code Cache and the rest of the profile are written
# to a tmpfs, so nothing about browsing is on a disk, also after a crash or a hard stop.
#
# The browser's user data directory (--user-data-dir) is a directory on that tmpfs.
# Only what must survive a restart is kept on the persistent volume, in the
# "persistent directory":
#   davidium/     Tor's data directory (the consensus cache), the copied bundled
#                 extensions, the security level, the MCP token and the bookmarks
#                 (davidium/bookmarks, which the browser writes there directly). The
#                 user data directory has a symbolic link to it, so the browser finds
#                 it at <user data dir>/davidium as always.
#   Local State   Chromium's browser-wide settings (security level, Tor exit setting,
#   First Run     profile list, and the copy of the user's allowlisted chrome://settings
#                 choices). Copied to the tmpfs at start, copied back every 2
#                 seconds when they changed, and when the browser has exited.
# The profile itself (Default/) is never copied back: the browser deletes it when it
# exits (patches/davidium/session-reset.patch), and the tmpfs is removed afterwards.
# A browser restart (chrome://restart) starts a new process with the same command line
# and lets the old one exit (upgrade_util::RelaunchChromeBrowser), so the tmpfs is
# removed only when no browser process uses the profile directory any more.
# The persistent directory must be empty or a davidium one (see ram_profile_init).
#
# The caller must have set -euo pipefail. Functions:
#   ram_profile_base                    print a usable tmpfs directory, or fail
#   ram_profile_init PERSIST RAM_BASE   prepare RAM_BASE/profile and RAM_BASE/home
#   ram_profile_run COMMAND...          run COMMAND, keep the copies current, clean up

# Files in the persistent directory that are copied to the tmpfs and back.
RAM_PROFILE_FILES=("Local State" "First Run")
RAM_PROFILE_DIR=
RAM_PROFILE_HOME=
RAM_PROFILE_PERSIST=
RAM_PROFILE_CHILD=
RAM_PROFILE_MARKER=.davidium-profile
RAM_PROFILE_SYNC_INTERVAL=2

# A directory on a RAM-backed file system that is large enough: /ram (a tmpfs mount of
# docker-compose.yml), else /dev/shm if it was given at least 1 GiB (Docker's default
# is 64 MiB). Nothing is chosen when neither fits, and the caller keeps the profile on
# the volume, as before.
ram_profile_base() {
  local candidate fs size_kb
  for candidate in /ram /dev/shm; do
    if [ ! -d "$candidate" ] || [ ! -w "$candidate" ]; then
      continue
    fi
    fs=$(stat -f -c %T "$candidate" 2>/dev/null || true)
    case $fs in
      tmpfs | ramfs) ;;
      *) continue ;;
    esac
    if [ "$candidate" = /dev/shm ]; then
      size_kb=$(df -Pk "$candidate" | awk 'NR == 2 { print $2 }')
      if [ "${size_kb:-0}" -lt 1048576 ]; then
        continue
      fi
    fi
    printf '%s\n' "$candidate"
    return 0
  done
  return 1
}

# True when the directory is empty or already a davidium persistent directory: it has the
# marker file, or a davidium/ directory and a Local State file (what an older version
# wrote). Anything else in it would be deleted by ram_profile_init.
ram_profile_persist_ok() {
  local dir=$1
  if [ -f "$dir/$RAM_PROFILE_MARKER" ]; then
    return 0
  fi
  if [ -d "$dir/davidium" ] && [ -f "$dir/Local State" ]; then
    return 0
  fi
  [ -z "$(find "$dir" -mindepth 1 -maxdepth 1 -print -quit)" ]
}

ram_profile_init() {
  local persist=$1 base=$2 name
  if ! ram_profile_persist_ok "$persist"; then
    echo "davidium: $persist is not empty and is not a davidium profile directory: not touching it" >&2
    return 1
  fi
  RAM_PROFILE_PERSIST=$persist
  RAM_PROFILE_DIR=$base/profile
  RAM_PROFILE_HOME=$base/home
  # Leftovers of an earlier run of the same container.
  rm -rf -- "$RAM_PROFILE_DIR" "$RAM_PROFILE_HOME"
  mkdir -p "$RAM_PROFILE_DIR" "$RAM_PROFILE_HOME" "$persist/davidium"
  chmod 700 "$RAM_PROFILE_DIR" "$RAM_PROFILE_HOME" "$persist/davidium"
  : >"$persist/$RAM_PROFILE_MARKER"
  ln -s "$persist/davidium" "$RAM_PROFILE_DIR/davidium"
  # The persistent directory holds only davidium/ and the two files below. Anything else
  # in it is a profile that an older start, or a start without a tmpfs, wrote to the
  # volume: delete it.
  find "$persist" -mindepth 1 -maxdepth 1 ! -name davidium ! -name 'Local State' \
    ! -name 'First Run' ! -name "$RAM_PROFILE_MARKER" -exec rm -rf -- {} +
  for name in "${RAM_PROFILE_FILES[@]}"; do
    if [ -f "$persist/$name" ]; then
      cp -p -- "$persist/$name" "$RAM_PROFILE_DIR/$name"
    fi
  done
}

# Copies a file back to the persistent directory when it changed. The copy is written
# next to the target and renamed, so a stop in the middle leaves the old file.
ram_profile_sync() {
  local name
  for name in "${RAM_PROFILE_FILES[@]}"; do
    if [ -f "$RAM_PROFILE_DIR/$name" ] &&
      ! cmp -s -- "$RAM_PROFILE_DIR/$name" "$RAM_PROFILE_PERSIST/$name"; then
      cp -p -- "$RAM_PROFILE_DIR/$name" "$RAM_PROFILE_PERSIST/$name.tmp" &&
        mv -f -- "$RAM_PROFILE_PERSIST/$name.tmp" "$RAM_PROFILE_PERSIST/$name" || true
    fi
  done
}

# Prints the process id of every browser process (no --type= argument) that has the
# profile directory as its --user-data-dir, one per line, not counting this shell. The
# launcher that the MCP mode runs is counted too: it has the browser's arguments.
ram_profile_pids() {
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
        "--user-data-dir=$RAM_PROFILE_DIR") uses_profile=1 ;;
        --type=*) is_child=1 ;;
      esac
    done 2>/dev/null <"$cmdline" || true
    if [ "$uses_profile" = 1 ] && [ "$is_child" = 0 ]; then
      printf '%s\n' "$pid"
    fi
  done
}

ram_profile_forward() {
  local pid
  if [ -n "$RAM_PROFILE_CHILD" ]; then
    kill -s "$1" "$RAM_PROFILE_CHILD" 2>/dev/null || true
  else
    # The command has exited; a browser that it restarted is running.
    for pid in $(ram_profile_pids); do
      kill -s "$1" "$pid" 2>/dev/null || true
    done
  fi
}

# Runs the command as a child and returns its exit status. A stop signal sent to this
# shell goes on to the child, and the shell waits for it. While it runs, the syncer
# copies Local State and First Run back; when it has ended, they are copied a last time
# and the tmpfs directories are removed.
ram_profile_run() {
  local rc=0 syncer quiet=0
  (
    while sleep "$RAM_PROFILE_SYNC_INTERVAL" && kill -0 "$$" 2>/dev/null; do
      ram_profile_sync
    done
  ) &
  syncer=$!
  trap 'ram_profile_forward TERM' TERM
  trap 'ram_profile_forward INT' INT
  trap 'ram_profile_forward HUP' HUP
  "$@" <&0 &
  RAM_PROFILE_CHILD=$!
  while :; do
    wait "$RAM_PROFILE_CHILD" && rc=0 || rc=$?
    if ! kill -0 "$RAM_PROFILE_CHILD" 2>/dev/null; then
      break
    fi
  done
  RAM_PROFILE_CHILD=
  # A restarted browser is not a child of this shell: keep the directories while one
  # uses them (two empty checks in a row, half a second apart).
  while [ "$quiet" -lt 2 ]; do
    if [ -n "$(ram_profile_pids)" ]; then
      quiet=0
    else
      quiet=$((quiet + 1))
    fi
    sleep 0.5
  done
  kill "$syncer" 2>/dev/null || true
  ram_profile_sync
  rm -rf -- "$RAM_PROFILE_DIR" "$RAM_PROFILE_HOME"
  return "$rc"
}
