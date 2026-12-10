#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Checks a running davidium container end to end, through its own MCP server:
# Tor routing, the bundled extensions, HTTPS-Only mode, the settings controls, the
# browser sandbox and the private DevTools pipe, and that the browser itself makes
# no direct connections.
#
# Usage: docker/runtime/smoke-test.sh [--direct] [container-name]   (default: davidium-browser-1,
# the name docker compose gives the browser service of the project davidium)
#
# --direct checks the explicit, opt-in direct (no-Tor) mode instead. Start the
# container with DAVIDIUM_TOR=0 first. The script refuses to run if the
# container's mode does not match the one asked for, so a Tor container is never
# reported as a direct one or the other way round. Without --direct the container
# must be in the default Tor mode.
#
# Needs docker, curl and python3 on the host. Starts nothing and changes nothing
# permanent, except that the Tor exit mode is set back to "random" (the default) at the end.

set -u
MODE=tor
if [ "${1:-}" = --direct ]; then MODE=direct; shift; fi
C=${1:-davidium-browser-1}
PORT=${DAVIDIUM_MCP_PORT:-9251}
fail=0
ok() { printf 'PASS  %s\n' "$1"; }
bad() { printf 'FAIL  %s\n' "$1"; fail=1; }

TOKEN=$(docker exec "$C" cat /data/profile/davidium/mcp/token 2>/dev/null) || { echo "no MCP token: is the container running?"; exit 2; }
# DAVIDIUM_TOR=0 is the one value that means direct mode; anything else is Tor.
if [ "$(docker exec "$C" printenv DAVIDIUM_TOR 2>/dev/null)" = 0 ]; then actual=direct; else actual=tor; fi
[ "$actual" = "$MODE" ] || { echo "container is in $actual mode but the test was asked to check $MODE mode"; exit 2; }
echo "checking $MODE mode"
n=0
call() { # name json-arguments -> text of the first content item
  n=$((n+1))
  curl -s -m 150 -X POST "http://127.0.0.1:$PORT/mcp" -H "Authorization: Bearer $TOKEN" \
    -H 'Content-Type: application/json' \
    -d "{\"jsonrpc\":\"2.0\",\"id\":$n,\"method\":\"tools/call\",\"params\":{\"name\":\"$1\",\"arguments\":$2}}" |
    python3 -c "import sys,json;r=json.load(sys.stdin)['result'];print(('ERROR: ' if r.get('isError') else '')+r['content'][0].get('text','<image>'))"
}
call_js() { # tab-id javascript-expression -> browser_evaluate result (JSON-encoded properly)
  call browser_evaluate "$(python3 -c 'import json,sys;print(json.dumps({"tab_id":sys.argv[1],"expression":sys.argv[2]}))' "$1" "$2")"
}
chrome_args() { docker exec "$C" sh -c 'tr "\0" "\n" < /proc/$(pgrep -xo chrome)/cmdline'; }
# The browser's command line as the browser sees it, one argument per line. Unlike
# /proc/<pid>/cmdline (chrome_args), it has the switches davidium adds itself at start-up
# (ApplyEarlyStartupSwitches), such as --disable-quic. Read from chrome://version.
effective_args() {
  local t
  t=$(call browser_new_tab '{"url":"chrome://version","timeout":60}' | python3 -c "import sys,json;print(json.loads(sys.stdin.read())['tab_id'])")
  call_js "$t" "document.getElementById('command_line').innerText" |
    python3 -c "import sys,json,shlex;print('\n'.join(shlex.split(json.loads(sys.stdin.read()))))"
  call browser_close_tab "{\"tab_id\":\"$t\"}" >/dev/null
}
tor_args() { docker exec "$C" sh -c 'tr "\0" " " < /proc/$(pgrep -x tor | head -1)/cmdline'; }
wait_tor() { for _ in $(seq 1 40); do sleep 3; docker exec "$C" grep -q "Bootstrapped 100" /data/profile/davidium/tor/notice.log 2>/dev/null && return; done; }

# 1. The MCP endpoint refuses requests without the token.
code=$(curl -s -o /dev/null -w '%{http_code}' -X POST "http://127.0.0.1:$PORT/mcp" -d '{}')
[ "$code" = 401 ] && ok "MCP refuses requests without the token" || bad "MCP answered $code without a token"

# 1b. browser_new_tab applies the same scheme check as browser_navigate.
call browser_new_tab '{"url":"file:///etc/hostname"}' | grep -q '^ERROR: refusing to navigate to a file URL' \
  && ok "browser_new_tab refuses a file: URL" || bad "browser_new_tab did not refuse a file: URL"

# 1c. The mode the MCP server reports is the mode of the container.
call davidium_status '{}' | python3 -c "import sys,json;sys.exit(json.load(sys.stdin).get('network')!='$MODE')" \
  && ok "davidium_status reports network $MODE" || bad "davidium_status does not report network $MODE"

# 1d. The browser has no DevTools port: the MCP launcher owns the DevTools pipe, so no other
# process in the container (or sharing its network) can control the browser without the token.
args=$(chrome_args)
echo "$args" | grep -qx -e '--remote-debugging-pipe' && ok "browser uses --remote-debugging-pipe" || bad "browser has no --remote-debugging-pipe"
echo "$args" | grep -q -e '^--remote-debugging-port\|^--remote-debugging-address' && bad "browser has a DevTools port" || ok "browser has no DevTools port"
# The profile is the browser's own --user-data-dir (a tmpfs directory, not /data/profile).
profile_dir=$(echo "$args" | sed -n 's/^--user-data-dir=//p')
[ -n "$profile_dir" ] && docker exec "$C" test ! -e "$profile_dir/DevToolsActivePort" \
  && ok "no DevToolsActivePort file in $profile_dir" || bad "DevToolsActivePort exists, or the browser has no --user-data-dir"

# 1e. The Chromium sandbox is on, unless the container was started with an explicit
# DAVIDIUM_SANDBOX=0 (a deliberate opt-out; then this is only a note).
if echo "$args" | grep -qx -e '--no-sandbox'; then
  if [ "$(docker exec "$C" printenv DAVIDIUM_SANDBOX 2>/dev/null)" = 0 ]; then
    echo "NOTE  the browser sandbox is off: DAVIDIUM_SANDBOX=0 was set on purpose"
  else
    bad "the browser runs with --no-sandbox but DAVIDIUM_SANDBOX=0 was not set"
  fi
else
  ok "browser sandbox is on (no --no-sandbox)"
fi

# 1f. The profile is in memory (a tmpfs), and only the Tor Browser font set is visible.
if [ "$(docker exec "$C" stat -f -c %T "$profile_dir" 2>/dev/null)" = tmpfs ]; then
  ok "the profile ($profile_dir) is on a tmpfs"
else
  bad "the profile ($profile_dir) is not on a tmpfs: start the container with docker compose"
fi
docker exec "$C" sh -c 'tr "\0" "\n" < /proc/$(pgrep -xo chrome)/environ' | grep -qx 'FONTCONFIG_FILE=/etc/davidium/fonts.conf' \
  && ok "the browser uses the Tor Browser font set only (FONTCONFIG_FILE)" || bad "the browser has no FONTCONFIG_FILE for the font set"

# 1g. The bookmark files are kept on the volume, not in the profile that is deleted at exit
# (the browser makes davidium/bookmarks at start; <user data dir>/davidium is a link to /data/profile/davidium).
docker exec "$C" test -d /data/profile/davidium/bookmarks \
  && ok "the bookmarks directory is on the volume (/data/profile/davidium/bookmarks)" \
  || bad "no /data/profile/davidium/bookmarks: the bookmarks would be lost at exit"

# 2. A page loaded through the browser comes out of Tor (or, in direct mode, does
# not). A fresh Tor container needs a couple of minutes to download Tor's first
# consensus.
# The image connects by itself unless DAVIDIUM_CONNECT_AUTOMATICALLY is not 1; then Tor waits for
# Connect (like Tor Browser), so this clicks it (the MCP tool), as an agent would.
if [ "$MODE" = tor ] && [ "$(docker exec "$C" printenv DAVIDIUM_CONNECT_AUTOMATICALLY 2>/dev/null || echo 1)" != 1 ]; then
  echo "NOTE  DAVIDIUM_CONNECT_AUTOMATICALLY is not 1: Tor waits for Connect, so davidium_connect is called"
  tor_args | grep -q DisableNetwork && ok "Tor was started with its network disabled" || bad "Tor was started without DisableNetwork 1 although it should wait for Connect"
  # Tor closes its SOCKS listener while its network is disabled (tor man page, DisableNetwork) and
  # opens it again when Connect sends SETCONF DisableNetwork=0.
  socks_port=$(tor_args | sed -n 's/.*--SocksPort [^ :]*:\([0-9][0-9]*\).*/\1/p')
  socks_listening() { docker exec "$C" sh -c "netstat -tln 2>/dev/null | grep -q ':$socks_port '"; }
  if [ -n "$socks_port" ]; then
    socks_listening && bad "Tor listens on its SOCKS port $socks_port before Connect" || ok "Tor's SOCKS port $socks_port is closed before Connect"
  fi
  call davidium_connect '{}' | grep -q '^ERROR' && bad "davidium_connect failed" || ok "davidium_connect enabled Tor's network"
  if [ -n "$socks_port" ]; then
    sleep 5
    socks_listening && ok "Tor listens on its SOCKS port $socks_port after Connect" || bad "Tor does not listen on its SOCKS port $socks_port after Connect"
  fi
fi
[ "$MODE" = tor ] && wait_tor
tab=$(call browser_new_tab '{"url":"https://check.torproject.org/api/ip","timeout":120}' | python3 -c "import sys,json;print(json.loads(sys.stdin.read())['tab_id'])")
text=$(call browser_get_text "{\"tab_id\":\"$tab\"}")
if [ "$MODE" = tor ]; then
  echo "$text" | grep -q '"IsTor":true' && ok "traffic exits through Tor ($text)" || bad "not using Tor: $text"
else
  echo "$text" | grep -q '"IsTor":false' && ok "direct mode: traffic does not exit through Tor ($text)" || bad "direct mode, but the page was not loaded directly: $text"
fi

# 2b. The start-up tab is davidium's local home page, chrome://davidium-home/ (Tor Browser's
# about:tor): nothing is loaded from Google.
tabs=$(call browser_list_tabs '{}')
if echo "$tabs" | grep -qi 'google\.'; then bad "a Google tab is open at start-up: $tabs"
elif echo "$tabs" | grep -qi -E 'chrome://davidium-home|chrome://newtab|"title": "New Tab"'; then ok "the start-up tab is the local home page"
else bad "no home page at start-up: $tabs"; fi

# 3. HTTPS-Only mode upgrades plain http.
call browser_navigate "{\"tab_id\":\"$tab\",\"url\":\"http://example.com/\",\"timeout\":90}" | grep -q 'https://example.com' \
  && ok "HTTPS-Only mode upgrades http:// to https://" || bad "http:// was not upgraded"

# 4. Both bundled extensions are installed and uBlock Origin Lite defaults to complete filtering.
# Through the MCP tools only: the browser's DevTools pipe is private to the MCP launcher.
ext_tab=$(call browser_new_tab '{"url":"chrome://extensions","timeout":60}' | python3 -c "import sys,json;print(json.loads(sys.stdin.read())['tab_id'])")
sleep 3
exts=$(call_js "$ext_tab" 'chrome.developerPrivate.getExtensionsInfo().then(l => l.map(e => ({id: e.id, name: e.name, state: e.state})))')
ubol_id=$(echo "$exts" | python3 -c "import sys,json;print(next((e['id'] for e in json.load(sys.stdin) if e['name']=='uBlock Origin Lite' and e['state']=='ENABLED'), ''))" 2>/dev/null)
noscript_id=$(echo "$exts" | python3 -c "import sys,json;print(next((e['id'] for e in json.load(sys.stdin) if e['name']=='NoScript' and e['state']=='ENABLED'), ''))" 2>/dev/null)
if [ -n "$ubol_id" ] && [ -n "$noscript_id" ]; then ok "NoScript and uBlock Origin Lite are installed and enabled"; else bad "bundled extensions missing or disabled: $exts"; fi
mode=
if [ -n "$ubol_id" ]; then
  # Opens uBlock Origin Lite's options page (its dashboard) as a tab, then asks it for its default mode.
  call_js "$ext_tab" "chrome.developerPrivate.showOptions('$ubol_id')" >/dev/null
  sleep 4
  dash=$(call browser_list_tabs '{}' | python3 -c "import sys,json;print(next((t['tab_id'] for t in json.loads(sys.stdin.read()) if t['url'].startswith('chrome-extension://$ubol_id/')), ''))")
  if [ -n "$dash" ]; then
    mode=$(call_js "$dash" "chrome.runtime.sendMessage({what:'getDefaultFilteringMode'})")
    call browser_close_tab "{\"tab_id\":\"$dash\"}" >/dev/null
  fi
fi
call browser_close_tab "{\"tab_id\":\"$ext_tab\"}" >/dev/null
[ "$mode" = 3 ] && ok "uBOL default filtering mode is complete" || bad "uBOL default mode is '${mode:-unknown}'"

if [ "$MODE" = tor ]; then
  # 6. Settings controls: new circuits go to the running Tor as NEWNYM over its control
  # socket (TorService::NewCircuits restarts Tor only when the socket cannot be used),
  # so Tor keeps its process; the exit country follows the setting.
  before=$(docker exec "$C" pgrep -x tor | head -1)
  reply=$(call davidium_new_identity '{}'); sleep 3; wait_tor
  after=$(docker exec "$C" pgrep -x tor | head -1)
  case "$reply" in
    *NEWNYM*) [ -n "$after" ] && [ "$before" = "$after" ] \
                && ok "new circuits: NEWNYM sent, Tor kept running (pid $after)" \
                || bad "new circuits: Tor's process changed or stopped (pid '$before' -> '$after')" ;;
    *) bad "davidium_new_identity failed: $reply" ;;
  esac
  # The SocksPort has Tor Browser's flags, ExtendedErrors included (onion service errors), and the
  # pluggable transports of the Tor Browser tor expert bundle sit next to tor (bridges need them).
  tor_args | grep -q 'ExtendedErrors IPv6Traffic PreferIPv6 KeepAliveIsolateSOCKSAuth' \
    && ok "Tor's SocksPort has Tor Browser's flags (ExtendedErrors)" || bad "Tor's SocksPort lacks ExtendedErrors"
  docker exec "$C" sh -c 'test -x /opt/davidium/tor/pluggable_transports/lyrebird && test -x /opt/davidium/tor/pluggable_transports/conjure-client && test -f /opt/davidium/tor/pluggable_transports/pt_config.json' \
    && ok "the pluggable transports are next to tor" || bad "the pluggable transports are missing from tor/pluggable_transports"
  call davidium_set_exit_country '{"mode":"random"}' >/dev/null; sleep 12; wait_tor
  tor_args | grep -q ExitNodes && bad "random exit still has an ExitNodes constraint" || ok "exit country 'random' removes the constraint"
  call davidium_set_exit_country '{"mode":"zz"}' >/dev/null; sleep 12; wait_tor
  tor_args | grep -q ExitNodes && bad "a country with no exit relays was passed to Tor" || ok "a country with no exit relays falls back to a random exit"
  call davidium_set_exit_country '{"mode":"random"}' >/dev/null; sleep 12; wait_tor

  # 7. The browser makes no direct connections: every established connection from this
  # container goes to Tor's SOCKS port, to a Tor relay or to the loopback.
  docker exec "$C" sh -c "netstat -tn 2>/dev/null | awk '\$6==\"ESTABLISHED\"{print \$5}'" | grep -v '^127\.' | sed 's/:[0-9]*$//' | sort -u > /tmp/davidium-smoke-remote.txt
  direct=$(docker exec "$C" sh -c "netstat -tnp 2>/dev/null | awk '\$6==\"ESTABLISHED\" && \$7 ~ /chrome|python3/ && \$5 !~ /^127\\./ {print \$5\" \"\$7}'")
  [ -z "$direct" ] && ok "no direct connections from the browser or MCP server" || bad "direct connections: $direct"
else
  # 6d. Direct mode: Tor is not running and was not told to start, the browser has
  # no proxy, QUIC is still off, and the only host-resolver rule is the optional
  # DAVIDIUM_ALLOW_HOSTS allowlist (never Tor's rule). The Tor tools give a clean error.
  docker exec "$C" pgrep -x tor >/dev/null && bad "direct mode, but a tor process is running" || ok "no tor process in direct mode"
  args=$(effective_args)
  echo "$args" | grep -qx -e '--no-proxy-server' && ok "browser has --no-proxy-server" || bad "browser lacks --no-proxy-server"
  echo "$args" | grep -q -e '^--proxy-server=' && bad "browser still has a --proxy-server" || ok "browser has no --proxy-server"
  rules=$(echo "$args" | sed -n 's/^--host-resolver-rules=//p')
  if [ -n "$(docker exec "$C" printenv DAVIDIUM_ALLOW_HOSTS 2>/dev/null | tr -d ' ,')" ]; then
    case "$rules" in
      'MAP * ~NOTFOUND'*) ok "the host-resolver rule is the DAVIDIUM_ALLOW_HOSTS allowlist ($rules)" ;;
      *) bad "DAVIDIUM_ALLOW_HOSTS is set but the host-resolver rule is '$rules'" ;;
    esac
  else
    [ -z "$rules" ] && ok "browser has no host-resolver rule" || bad "browser still has a host-resolver rule: $rules"
  fi
  echo "$args" | grep -qx -e '--disable-quic' && ok "QUIC is still disabled" || bad "QUIC is not disabled"
  log=$(docker logs "$C" 2>&1)
  [ "$(echo "$log" | grep -c 'DIRECT MODE')" -ge 1 ] && ok "start-up log says direct mode" || bad "no direct mode line in the start-up log"
  call davidium_new_identity '{}' | grep -q '^ERROR: Tor is not running' && ok "davidium_new_identity gives a clean error" || bad "davidium_new_identity did not fail cleanly"
  call davidium_set_exit_country '{"mode":"us"}' | grep -q '^ERROR: Tor is not running' && ok "davidium_set_exit_country gives a clean error" || bad "davidium_set_exit_country did not fail cleanly"
fi

[ "$fail" = 0 ] && echo "ALL CHECKS PASSED" || echo "SOME CHECKS FAILED"
exit "$fail"
