#!/bin/bash
# Copyright (c) 2026 The davidium Authors. All rights reserved.
# Use of this source code is governed by a BSD-style license that can be
# found in the LICENSE file.
#
# Startup script for the davidium build VM (Ubuntu 24.04).
#
# Installs Docker and the tools the build needs, and powers the VM off after it
# has been idle for IDLE_MINUTES, so a forgotten VM does not keep costing money.
# Idle means: no SSH session, no running container and no build process.

set -eu

IDLE_MINUTES=45
MARKER=/var/lib/davidium-build-vm-ready

if [ ! -f "$MARKER" ]; then
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq
  apt-get install -y -qq --no-install-recommends \
    ca-certificates curl git patch xz-utils python3 python3-pip docker.io \
    docker-compose-v2 docker-buildx
  systemctl enable --now docker
  touch "$MARKER"
fi

cat >/usr/local/bin/davidium-idle-check <<'EOF'
#!/bin/bash
# Powers off after the VM has been idle for several checks in a row.
STATE=/run/davidium-idle-count
NEEDED=__NEEDED__
busy=0
[ -n "$(ss -Htn state established '( sport = :22 )' 2>/dev/null)" ] && busy=1
[ -n "$(docker ps -q 2>/dev/null)" ] && busy=1
pgrep -x ninja >/dev/null 2>&1 && busy=1
pgrep -f 'utils/(downloads|patches|prune_binaries|domain_substitution)\.py' >/dev/null 2>&1 && busy=1
if [ "$busy" = 1 ]; then
  echo 0 >"$STATE"
  exit 0
fi
count=$(( $(cat "$STATE" 2>/dev/null || echo 0) + 1 ))
echo "$count" >"$STATE"
if [ "$count" -ge "$NEEDED" ]; then
  logger "davidium-idle-check: idle for ${count} checks, powering off"
  systemctl poweroff
fi
EOF
sed -i "s/__NEEDED__/$((IDLE_MINUTES / 5))/" /usr/local/bin/davidium-idle-check
chmod +x /usr/local/bin/davidium-idle-check

cat >/etc/systemd/system/davidium-idle-check.service <<'EOF'
[Unit]
Description=Power off the davidium build VM when idle

[Service]
Type=oneshot
ExecStart=/usr/local/bin/davidium-idle-check
EOF
cat >/etc/systemd/system/davidium-idle-check.timer <<'EOF'
[Unit]
Description=Check whether the davidium build VM is idle

[Timer]
OnBootSec=10min
OnUnitActiveSec=5min

[Install]
WantedBy=timers.target
EOF
systemctl daemon-reload
systemctl enable --now davidium-idle-check.timer
