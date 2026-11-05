#!/bin/sh
# ==============================================================================
#  autoupdate.sh - pasang timer harian yang menjalankan update.sh update-now
#  Mandiri: tidak butuh server mirror, semua dari rilis resmi GitHub.
#
#  Pakai:
#    sh autoupdate.sh            # pasang timer (systemd) atau cron (tanpa systemd)
#    sh autoupdate.sh status     # lihat jadwal + log terakhir
#    sh autoupdate.sh remove     # cabut timer/cron
# ==============================================================================
set -u
MODE="${1:-install}"
UPDATE_SH="${UPDATE_SH:-$(cd "$(dirname "$0")" 2>/dev/null && pwd)/update.sh}"
LOG="/var/log/seine-autoupdate.log"
say() { echo "[au] $*"; }

if [ ! -f "$UPDATE_SH" ]; then
  say "ERROR: update.sh tidak ditemukan di $UPDATE_SH"
  say "Jalankan autoupdate.sh dari dalam folder scripts/ repo ini."
  exit 1
fi
chmod +x "$UPDATE_SH" 2>/dev/null || true

HAS_SYSTEMD=0
[ -d /run/systemd/system ] && command -v systemctl >/dev/null 2>&1 && HAS_SYSTEMD=1

case "$MODE" in
  status)
    if [ "$HAS_SYSTEMD" = 1 ]; then
      systemctl list-timers --all 2>/dev/null | grep -i seine || say "timer tidak terpasang"
      systemctl is-enabled seine-autoupdate.timer 2>/dev/null
    else
      crontab -l 2>/dev/null | grep -i seine || say "cron tidak terpasang"
    fi
    say "log terakhir ($LOG):"
    tail -12 "$LOG" 2>/dev/null || say "(belum ada log)"
    exit 0
    ;;
  remove)
    if [ "$HAS_SYSTEMD" = 1 ]; then
      systemctl disable --now seine-autoupdate.timer 2>/dev/null || true
      rm -f /etc/systemd/system/seine-autoupdate.timer /etc/systemd/system/seine-autoupdate.service
      systemctl daemon-reload 2>/dev/null || true
    else
      crontab -l 2>/dev/null | grep -v 'seine-autoupdate' | crontab - 2>/dev/null || true
    fi
    say "auto-update dicabut. Miner tetap jalan seperti biasa."
    exit 0
    ;;
esac

if [ "$HAS_SYSTEMD" = 1 ]; then
  cat > /etc/systemd/system/seine-autoupdate.service <<EOF
[Unit]
Description=Seine miner auto-update (rilis resmi GitHub)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/bin/sh $UPDATE_SH update-now
StandardOutput=append:$LOG
StandardError=append:$LOG
EOF

  cat > /etc/systemd/system/seine-autoupdate.timer <<EOF
[Unit]
Description=Jadwal harian auto-update seine

[Timer]
OnCalendar=*-*-* 04:17:00
RandomizedDelaySec=1800
Persistent=true

[Install]
WantedBy=timers.target
EOF

  systemctl daemon-reload
  systemctl enable --now seine-autoupdate.timer >/dev/null 2>&1
  say "timer terpasang: seine-autoupdate.timer"
  say "jadwal: tiap hari 04:17 (random +-30 menit, catch-up kalau box mati)"
  say "cek:   sh autoupdate.sh status"
else
  CUR=$(crontab -l 2>/dev/null | grep -v 'seine-autoupdate')
  printf '%s\n17 4 * * * /bin/sh %s update-now >> %s 2>&1 # seine-autoupdate\n' "$CUR" "$UPDATE_SH" "$LOG" | crontab -
  say "systemd tidak ada, pakai cron: tiap hari 04:17"
  say "cek: sh autoupdate.sh status"
fi