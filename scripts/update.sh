#!/bin/sh
# ==============================================================================
#  update.sh - upgrade seine yang SUDAH jalan ke rilis terbaru + auto-update
#  Tidak install ulang, tidak hapus config, tidak ganti worker/threads/args.
#  Cara pakai:
#     sh update.sh              # cek + upgrade ke rilis resmi terbaru + auto-update ON
#     sh update.sh update-now   # dipakai timer (tanpa pasang timer, tanpa output plan)
#     sh update.sh status       # versi terpasang + unit + timer
#  Verifikasi: sha256 file == SHA256SUMS.txt rilis resmi GitHub. Gagal = rollback.
# ==============================================================================
set -u
GH_REPO="zpalmtree/seine"
UA="seine-up/1.0"
MODE="${1:-upgrade}"
say() { echo "[up] $*"; }

dl() {
  if command -v curl >/dev/null 2>&1; then curl -fsSL -m 900 --retry 3 --retry-delay 2 --retry-all-errors -A "$UA" -o "$2" "$1" 2>/dev/null
  elif command -v wget >/dev/null 2>&1; then wget -q -T 300 -U "$UA" -O "$2" "$1" 2>/dev/null
  else return 1; fi
}
sha_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | awk '{print $1}'; fi
}
ver_of() { [ -x "$1" ] || return 1; "$1" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1; }

ARCH=$(uname -m)
case "$ARCH" in
  x86_64|amd64) ASSET='seine-linux-x86_64.tar.gz' ;;
  aarch64|arm64) ASSET='seine-linux-aarch64.tar.gz' ;;
  *) echo "[up] ERROR: arsitektur $ARCH tidak didukung"; exit 1 ;;
esac

# ---- temukan binary seine yang sedang dipakai --------------------------------
BIN=""
for c in /opt/seine/seine /root/seine/seine /root/seine /usr/local/bin/seine; do
  [ -x "$c" ] && [ ! -d "$c" ] && { BIN="$c"; break; }
done
if [ -z "$BIN" ]; then
  P=$(pgrep -x seine 2>/dev/null | head -1)
  [ -n "${P:-}" ] && BIN=$(readlink -f "/proc/$P/exe" 2>/dev/null)
fi
if [ -z "$BIN" ]; then
  BIN=$(command -v seine 2>/dev/null)
fi
[ -n "${BIN:-}" ] && [ -x "$BIN" ] || { echo "[up] ERROR: binary seine tidak ditemukan. Box ini belum pernah pasang miner."; exit 1; }
DIR=$(dirname "$BIN")

# ---- temukan unit systemd yang menjalankan seine -----------------------------
HAS_SD=0
UNIT=""; UNIT_PATH=""
if [ "$(id -u 2>/dev/null || echo 1)" = 0 ] && command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
  HAS_SD=1
  for f in /etc/systemd/system/*.service; do
    [ -f "$f" ] || continue
    grep -q "seine" "$f" 2>/dev/null || continue
    case "$(basename "$f")" in seine-autoupdate.service) continue ;; esac
    UNIT=$(basename "$f"); UNIT_PATH="$f"; break
  done
fi

STAMP_DIR="$DIR"
AU_UNIT="seine-autoupdate.service"
AU_TIMER="seine-autoupdate.timer"
SELF=$(readlink -f "$0" 2>/dev/null || echo "$0")

if [ "$MODE" = "status" ]; then
  say "binary   : $BIN ($(ver_of "$BIN" 2>/dev/null || echo '?'))"
  say "unit     : ${UNIT:-'(tanpa systemd)'} -> $( [ -n "$UNIT" ] && systemctl is-active "$UNIT" 2>/dev/null || echo '-')"
  say "timer    : $( [ "$HAS_SD" = 1 ] && (systemctl is-enabled "$AU_TIMER" 2>/dev/null || echo tidak-terpasang) || echo 'n/a')"
  [ "$HAS_SD" = 1 ] && systemctl list-timers "$AU_TIMER" --no-pager 2>/dev/null | sed -n 2p
  pgrep -ax seine 2>/dev/null | head -3
  exit 0
fi

CUR=$(ver_of "$BIN")
TMP=$(mktemp -d)
LAT=$(curl -fsSL -m 60 -A "$UA" "https://api.github.com/repos/$GH_REPO/releases/latest" 2>/dev/null | grep -m1 '"tag_name"' | sed 's/.*"tag_name": *"//;s/".*//')
if [ -z "${LAT:-}" ]; then
  LAT=$(dl "https://api.github.com/repos/$GH_REPO/releases/latest" "$TMP/api" && grep -m1 '"tag_name"' "$TMP/api" | sed 's/.*"tag_name": *"//;s/".*//')
fi
[ -n "${LAT:-}" ] || { echo "[up] ERROR: tidak bisa baca rilis GitHub (jaringan?)"; rm -rf "$TMP"; exit 1; }
date -u +%s > "$STAMP_DIR/.last_update_check" 2>/dev/null

if [ "$MODE" = "upgrade" ]; then
  say "binary   : $BIN"
  say "terpasang: $CUR"
  say "terbaru  : $LAT   (github.com/$GH_REPO)"
fi

if [ "${CUR#v}" = "${LAT#v}" ]; then
  [ "$MODE" = "upgrade" ] && say "sudah versi terbaru, tidak ada yang diubah"
else
  URLBASE="https://github.com/$GH_REPO/releases/download/$LAT"
  [ "$MODE" = "upgrade" ] && say "download $ASSET rilis $LAT"
  dl "$URLBASE/SHA256SUMS.txt" "$TMP/sums" || { echo "[up] ERROR: SHA256SUMS.txt tidak terbaca"; rm -rf "$TMP"; exit 1; }
  OFF=$(awk -v a="$ASSET" '$2==a || $2=="*"a {print $1}' "$TMP/sums" | head -1)
  [ -n "${OFF:-}" ] || { echo "[up] ERROR: $ASSET tidak ada di SHA256SUMS.txt rilis $LAT"; rm -rf "$TMP"; exit 1; }
  dl "$URLBASE/$ASSET" "$TMP/$ASSET" || { echo "[up] ERROR: download gagal"; rm -rf "$TMP"; exit 1; }
  GOT=$(sha_of "$TMP/$ASSET")
  [ "$GOT" = "$OFF" ] || { echo "[up] ERROR: sha256 beda (dapat $GOT resmi $OFF) - file ditolak"; rm -rf "$TMP"; exit 1; }
  say "sha256 OK: $GOT"
  tar xzf "$TMP/$ASSET" -C "$TMP" || { echo "[up] ERROR: extract gagal"; rm -rf "$TMP"; exit 1; }
  NEW=$(find "$TMP" -type f -name seine | head -1)
  [ -n "${NEW:-}" ] || { echo "[up] ERROR: binary tidak ada di arsip"; rm -rf "$TMP"; exit 1; }
  chmod +x "$NEW"; NEWV=$(ver_of "$NEW")
  [ -n "${NEWV:-}" ] || { echo "[up] ERROR: binary baru tidak bisa jalan"; rm -rf "$TMP"; exit 1; }

  # simpan command line lama supaya restart identik (worker/threads/pool/address)
  OLDARGS=""
  P=$(pgrep -x seine 2>/dev/null | head -1)
  if [ -n "${P:-}" ] && [ -r "/proc/$P/cmdline" ]; then
    OLDARGS=$(tr '\0' ' ' < "/proc/$P/cmdline" 2>/dev/null | sed "s#^[^ ]*##")
  fi

  BAK="$BIN.bak-$(date +%Y%m%d%H%M%S)"
  cp -a "$BIN" "$BAK" 2>/dev/null || { echo "[up] ERROR: tidak bisa backup $BIN"; rm -rf "$TMP"; exit 1; }
  if [ -n "$UNIT" ]; then systemctl stop "$UNIT" >/dev/null 2>&1; fi
  pkill -x seine 2>/dev/null; sleep 3
  if ! install -m 755 "$NEW" "$BIN" 2>/dev/null; then
    echo "[up] ERROR: tidak bisa menulis $BIN (bukan root?)"; rm -rf "$TMP"; exit 1
  fi
  say "biner diganti: $CUR -> $NEWV   (backup: $BAK)"

  if [ -n "$UNIT" ]; then
    systemctl start "$UNIT" >/dev/null 2>&1; sleep 8
    ST=$(systemctl is-active "$UNIT" 2>/dev/null)
    say "$UNIT -> $ST"
    if [ "$ST" != "active" ]; then
      say "ROLLBACK: service tidak aktif, balikin biner lama"
      install -m 755 "$BAK" "$BIN" 2>/dev/null
      systemctl start "$UNIT" >/dev/null 2>&1; sleep 5
      say "$UNIT -> $(systemctl is-active "$UNIT" 2>/dev/null)"
      rm -rf "$TMP"; exit 1
    fi
  else
    # container tanpa systemd: hidupkan lagi pakai sup.sh / mine.sh yang sudah ada
    if [ -x "$DIR/sup.sh" ]; then
      [ -f "$DIR/sup.pid" ] && kill "$(cat "$DIR/sup.pid")" 2>/dev/null
      nohup "$DIR/sup.sh" >/dev/null 2>&1 & echo $! > "$DIR/sup.pid"
    elif [ -n "${OLDARGS:-}" ]; then
      ( cd "$DIR" && nohup "$BIN" $OLDARGS >> "$DIR/mine.log" 2>&1 & )
    fi
    sleep 10
    if pgrep -x seine >/dev/null 2>&1; then
      say "seine jalan lagi (pid $(pgrep -x seine | head -1), versi $(ver_of "$BIN" 2>/dev/null))"
    else
      say "ROLLBACK: seine tidak hidup, balikin biner lama"
      install -m 755 "$BAK" "$BIN" 2>/dev/null
      if [ -x "$DIR/sup.sh" ]; then nohup "$DIR/sup.sh" >/dev/null 2>&1 & echo $! > "$DIR/sup.pid"
      elif [ -n "${OLDARGS:-}" ]; then ( cd "$DIR" && nohup "$BIN" $OLDARGS >> "$DIR/mine.log" 2>&1 & ); fi
      rm -rf "$TMP"; exit 1
    fi
  fi
  rm -rf "$TMP"
fi

# ---- auto-update: systemd timer, atau loop latar untuk container -------------
[ "$MODE" = "update-now" ] && exit 0
if [ "$HAS_SD" = 1 ]; then
  install -m 755 "$SELF" "$DIR/update.sh" 2>/dev/null || cp "$SELF" "$DIR/update.sh"
  cat > "/etc/systemd/system/$AU_UNIT" <<EOF
[Unit]
Description=Seine auto-update (rilis resmi GitHub, sha256 verified)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/bin/sh $DIR/update.sh update-now
Nice=10
TimeoutStartSec=900
EOF
  cat > "/etc/systemd/system/$AU_TIMER" <<EOF
[Unit]
Description=Seine auto-update harian

[Timer]
OnBootSec=20min
OnUnitActiveSec=24h
RandomizedDelaySec=30min
Persistent=true

[Install]
WantedBy=timers.target
EOF
  systemctl daemon-reload
  systemctl enable --now "$AU_TIMER" >/dev/null 2>&1
  say "auto-update: $AU_TIMER -> $(systemctl is-enabled "$AU_TIMER" 2>/dev/null) / $(systemctl is-active "$AU_TIMER" 2>/dev/null)"
else
  # container: loop latar cek tiap 6 jam (log: $DIR/autoupdate.log)
  pkill -f "update.sh watchdog" 2>/dev/null
  nohup sh -c "while true; do sleep 21600; /bin/sh $SELF update-now >> $DIR/autoupdate.log 2>&1; done" >/dev/null 2>&1 &
  say "auto-update: loop latar tiap 6 jam -> $DIR/autoupdate.log"
fi
say "versi sekarang: $(ver_of "$BIN" 2>/dev/null || echo '?')"
exit 0