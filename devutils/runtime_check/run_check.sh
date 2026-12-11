#!/bin/bash
# Runs the built browser in a network namespace that has only loopback, as the
# unprivileged user dav, under Xvfb, and drives it over its DevTools port (loopback).
# Nothing can leave the machine: the namespace has no route out.
# Usage (root): run_check.sh <tor|direct> [extra browser args...]
set -uo pipefail
MODE=$1; shift
V=$(dirname "$(readlink -f "$0")")
DIST=/home/dav/dist/davidium
W=/home/dav/run-$MODE
rm -rf "$W"; install -d -o dav -g dav "$W" "$W/udd"
ENVS=(HOME=/home/dav DISPLAY=:99 LANG=C.UTF-8 TZ=Asia/Tokyo)
ARGS=(--user-data-dir="$W/udd" --no-first-run --no-default-browser-check
      --remote-debugging-port=9333 --disable-blink-features=AutomationControlled
      --log-net-log="$W/netlog.json" --net-log-capture-mode=Everything)
[ "$MODE" = direct ] && ENVS+=(DAVIDIUM_TOR=0 DAVIDIUM_ALLOW_HOSTS=127.0.0.1)
[ "$MODE" = directopen ] && ENVS+=(DAVIDIUM_TOR=0)
IDLE=${IDLE:-8} unshare -n bash -s -- "$MODE" "$W" "$DIST" "$V" "${ENVS[*]}" "${ARGS[*]} $*" <<'INNER'
set -uo pipefail
MODE=$1 W=$2 DIST=$3 V=$4 ENVS=$5 ARGS=$6
ip link set lo up
Xvfb :99 -screen 0 1920x1080x24 -nolisten tcp >"$W/xvfb.log" 2>&1 & XV=$!
python3 -I "$V/server.py" 8000 "$W/requests.log" & SRV=$!
sleep 1
chown dav:dav "$W/requests.log" 2>/dev/null || true
su dav -s /bin/bash -c "cd $W && env $ENVS strace -f -qq -tt -e trace=connect,sendto,sendmsg,sendmmsg -o $W/strace.txt $DIST/chrome $ARGS >$W/chrome.log 2>&1" & BR=$!
for i in $(seq 1 90); do curl -s http://127.0.0.1:9333/json/version >"$W/version.json" 2>/dev/null && break; sleep 1; done
cat "$W/version.json"; echo
sleep ${IDLE:-8}
ss -tanpu >"$W/sockets-before.txt" 2>&1
ps -eo pid,user,args --forest >"$W/ps.txt"
node "$V/parity.js" http://127.0.0.1:9333 http://127.0.0.1:8000/page "$W/result.json"
echo "parity rc=$?"
ss -tanpu >"$W/sockets-after.txt" 2>&1
# Quit the browser the way a user closing it would (Browser.close runs the normal shutdown).
node "$V/quit.js" http://127.0.0.1:9333 && echo quit-sent
for i in $(seq 1 60); do kill -0 $BR 2>/dev/null || break; sleep 1; done
kill -0 $BR 2>/dev/null && { echo "browser still running, killing"; pkill -u dav -f "$DIST/chrome"; }
find "$W/udd" -maxdepth 3 | sort >"$W/udd-after-exit.txt"
kill $SRV $XV 2>/dev/null
INNER
