#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Checks a running davidium container end to end, through its own MCP server:
# Tor routing, the bundled extensions, HTTPS-Only mode, the settings controls and
# that the browser itself makes no direct connections.
#
# Usage: docker/runtime/smoke-test.sh [--direct] [container-name]   (default: davidium)
#
# --direct checks the explicit, opt-in direct (no-Tor) mode instead. Start the
# container with DAVIDIUM_TOR=0 first. The script refuses to run if the
# container's mode does not match the one asked for, so a Tor container is never
# reported as a direct one or the other way round. Without --direct the container
# must be in the default Tor mode.
#
# Needs docker, curl and python3 on the host. Starts nothing and changes nothing
# permanent, except that the Tor exit mode is set to "auto" again at the end.

set -u
MODE=tor
if [ "${1:-}" = --direct ]; then MODE=direct; shift; fi
C=${1:-davidium}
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
chrome_args() { docker exec "$C" sh -c 'tr "\0" "\n" < /proc/$(pgrep -xo chrome)/cmdline'; }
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

# 2. A page loaded through the browser comes out of Tor (or, in direct mode, does
# not). A fresh Tor container needs a couple of minutes to download Tor's first
# consensus.
[ "$MODE" = tor ] && wait_tor
tab=$(call browser_new_tab '{"url":"https://check.torproject.org/api/ip","timeout":120}' | python3 -c "import sys,json;print(json.loads(sys.stdin.read())['tab_id'])")
text=$(call browser_get_text "{\"tab_id\":\"$tab\"}")
if [ "$MODE" = tor ]; then
  echo "$text" | grep -q '"IsTor":true' && ok "traffic exits through Tor ($text)" || bad "not using Tor: $text"
else
  echo "$text" | grep -q '"IsTor":false' && ok "direct mode: traffic does not exit through Tor ($text)" || bad "direct mode, but the page was not loaded directly: $text"
fi

# 2b. The browser opens Google at start-up (home page and new tab page).
call browser_list_tabs '{}' | grep -qi -E 'google\.com|"title": "Google"' && ok "the start-up tab is Google" || bad "no Google tab at start-up"

# 3. HTTPS-Only mode upgrades plain http.
call browser_navigate "{\"tab_id\":\"$tab\",\"url\":\"http://example.com/\",\"timeout\":90}" | grep -q 'https://example.com' \
  && ok "HTTPS-Only mode upgrades http:// to https://" || bad "http:// was not upgraded"

# 4. The default Tor exit matches the host country (or is unconstrained if there is none).
if [ "$MODE" = tor ]; then
  country=$(docker exec "$C" cat /data/host-country 2>/dev/null || true)
  if [ -n "$country" ]; then
    tor_args | grep -qi "ExitNodes {$country}" && ok "Tor exit is {$country}, the host country" \
      || echo "NOTE  no exit constraint for host country $country (no exit relays there?)"
  fi
fi

# 5. Both bundled extensions are installed and uBlock Origin Lite defaults to complete filtering.
docker exec -i "$C" python3 - >/tmp/davidium-smoke-ext.txt 2>&1 <<'PY'
import sys, time
sys.path.insert(0, '/opt/davidium/mcp')
import davidium_mcp as m
cdp = m.Cdp(m.discover_from_file('/data/profile/DevToolsActivePort'))
tab = cdp.call('Target.createTarget', {'url': 'https://example.com/'})['targetId']
time.sleep(8)
names = {}
for t in cdp.call('Target.getTargets')['targetInfos']:
    if t['type'] == 'service_worker' and t['url'].startswith('chrome-extension://'):
        sid = cdp.call('Target.attachToTarget', {'targetId': t['targetId'], 'flatten': True})['sessionId']
        r = cdp.call('Runtime.evaluate', {'expression': 'chrome.runtime.getManifest().name', 'returnByValue': True}, session=sid)
        names[r['result']['value']] = t['url'].split('/')[2]
print('NoScript' in names and 'uBlock Origin Lite' in names)
page = cdp.call('Target.createTarget', {'url': f"chrome-extension://{names['uBlock Origin Lite']}/dashboard.html"})['targetId']
time.sleep(3)
sid = cdp.call('Target.attachToTarget', {'targetId': page, 'flatten': True})['sessionId']
r = cdp.call('Runtime.evaluate', {'expression': "chrome.runtime.sendMessage({what:'getDefaultFilteringMode'})", 'returnByValue': True, 'awaitPromise': True}, session=sid)
print(r['result']['value'])
for x in (page, tab):
    cdp.call('Target.closeTarget', {'targetId': x})
PY
if [ "$(sed -n 1p /tmp/davidium-smoke-ext.txt)" = True ]; then ok "NoScript and uBlock Origin Lite are running"; else bad "bundled extensions missing: $(cat /tmp/davidium-smoke-ext.txt)"; fi
[ "$(sed -n 2p /tmp/davidium-smoke-ext.txt)" = 3 ] && ok "uBlock Origin Lite default filtering mode is complete" || bad "uBOL default mode is $(sed -n 2p /tmp/davidium-smoke-ext.txt)"

if [ "$MODE" = tor ]; then
  # 6. Settings controls: change relays restarts Tor; the exit country follows the setting.
  before=$(docker exec "$C" pgrep -x tor | head -1)
  call davidium_new_identity '{}' >/dev/null; sleep 12; wait_tor
  after=$(docker exec "$C" pgrep -x tor | head -1)
  [ -n "$after" ] && [ "$before" != "$after" ] && ok "Change relays restarted Tor (pid $before -> $after)" || bad "Tor was not restarted"
  call davidium_set_exit_country '{"mode":"random"}' >/dev/null; sleep 12; wait_tor
  tor_args | grep -q ExitNodes && bad "random exit still has an ExitNodes constraint" || ok "exit country 'random' removes the constraint"
  call davidium_set_exit_country '{"mode":"zz"}' >/dev/null; sleep 12; wait_tor
  tor_args | grep -q ExitNodes && bad "a country with no exit relays was passed to Tor" || ok "a country with no exit relays falls back to a random exit"
  call davidium_set_exit_country '{"mode":"auto"}' >/dev/null; sleep 12; wait_tor

  # 7. The browser makes no direct connections: every established connection from this
  # container goes to Tor's SOCKS port, to a Tor relay or to the loopback.
  docker exec "$C" sh -c "netstat -tn 2>/dev/null | awk '\$6==\"ESTABLISHED\"{print \$5}'" | grep -v '^127\.' | sed 's/:[0-9]*$//' | sort -u > /tmp/davidium-smoke-remote.txt
  direct=$(docker exec "$C" sh -c "netstat -tnp 2>/dev/null | awk '\$6==\"ESTABLISHED\" && \$7 ~ /chrome|python3/ && \$5 !~ /^127\\./ {print \$5\" \"\$7}'")
  [ -z "$direct" ] && ok "no direct connections from the browser or MCP server" || bad "direct connections: $direct"
else
  # 6d. Direct mode: Tor is not running and was not told to start, the browser has
  # no proxy and no Tor host-resolver rule, QUIC is still off, and no country lookup
  # was made. The Tor tools give a clean error.
  docker exec "$C" pgrep -x tor >/dev/null && bad "direct mode, but a tor process is running" || ok "no tor process in direct mode"
  args=$(chrome_args)
  echo "$args" | grep -qx -e '--no-proxy-server' && ok "browser has --no-proxy-server" || bad "browser lacks --no-proxy-server"
  echo "$args" | grep -q -e '^--proxy-server=' && bad "browser still has a --proxy-server" || ok "browser has no --proxy-server"
  echo "$args" | grep -q -e '^--host-resolver-rules=' && bad "browser still has the host-resolver rule" || ok "browser has no host-resolver rule"
  echo "$args" | grep -qx -e '--disable-quic' && ok "QUIC is still disabled" || bad "QUIC is not disabled"
  log=$(docker logs "$C" 2>&1)
  [ "$(echo "$log" | grep -c 'DIRECT MODE')" -ge 1 ] && ok "start-up log says direct mode" || bad "no direct mode line in the start-up log"
  echo "$log" | grep -q 'davidium: host country' && bad "a country lookup ran in direct mode" || ok "no country lookup in direct mode"
  call davidium_new_identity '{}' | grep -q '^ERROR: Tor is not running' && ok "davidium_new_identity gives a clean error" || bad "davidium_new_identity did not fail cleanly"
  call davidium_set_exit_country '{"mode":"us"}' | grep -q '^ERROR: Tor is not running' && ok "davidium_set_exit_country gives a clean error" || bad "davidium_set_exit_country did not fail cleanly"
fi

[ "$fail" = 0 ] && echo "ALL CHECKS PASSED" || echo "SOME CHECKS FAILED"
exit "$fail"
