#!/bin/sh
# ==============================================================================
#  install-relay.sh - pasang relay stratum sebagai service systemd
#    sh install-relay.sh 8443          # satu port
#    sh install-relay.sh 8443,443      # banyak port
#    sh install-relay.sh 8443 8444     # port relay + port status
#    sh install-relay.sh remove
# ==============================================================================
set -u
PORTS="${1:-8443}"
STATUS="${2:-}"
MODE="${1:-install}"
say() { echo "[relay] $*"; }

DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
SRC="$DIR/relay.py"
[ -f "$SRC" ] || { say "ERROR: relay.py tidak ada di $DIR"; exit 1; }

if [ "$MODE" = "remove" ]; then
  systemctl disable --now bnt-relay 2>/dev/null || true
  rm -f /etc/systemd/system/bnt-relay.service
  systemctl daemon-reload 2>/dev/null || true
  say "relay dicabut"
  exit 0
fi

command -v python3 >/dev/null 2>&1 || { say "ERROR: python3 tidak ada"; exit 1; }
install -d -m 755 /opt/bnt-relay
install -m 644 "$SRC" /opt/bnt-relay/relay.py

ENVLINE="Environment=RELAY_PORTS=$PORTS"
[ -n "$STATUS" ] && ENVLINE="$ENVLINE
Environment=RELAY_STATUS_PORT=$STATUS"

cat > /etc/systemd/system/bnt-relay.service <<EOF
[Unit]
Description=BNT stratum TCP relay
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=/opt/bnt-relay
$ENVLINE
ExecStart=/usr/bin/python3 /opt/bnt-relay/relay.py
Restart=always
RestartSec=3
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF

systemctl daemon-reload
systemctl enable --now bnt-relay >/dev/null 2>&1
sleep 1
systemctl is-active bnt-relay
say "relay jalan di port: $PORTS"
[ -n "$STATUS" ] && say "status: curl -s http://127.0.0.1:$STATUS/"
FIRST=$(echo "$PORTS" | cut -d, -f1)
say "pakai di miner: --pool-url stratum+tcp://IP-BOX-INI:$FIRST"