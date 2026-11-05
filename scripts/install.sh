#!/bin/sh
# ==============================================================================
#  Seine (Blocknet / BNT) miner - installer bersih, tanpa opsi
#  Public edition - tidak ada alamat wallet, tidak ada IP pribadi.
#  VERSI SCRIPT: 2 (seine v0.3.1 + auto-update harian)
# ==============================================================================
#  APA YANG DIPASANG
#    miner open-source "seine" dari github.com/zpalmtree/seine, versi TERKUNCI
#    v0.3.1. Konek LANGSUNG ke pool publik bntpool.com:3333. Tidak ada relay,
#    tidak ada mirror, tidak ada telemetri.
#
#  AUTO UPDATE (baru)
#    - box dengan systemd  : seine-autoupdate.timer, jalan tiap 24 jam
#    - box tanpa systemd   : pengecekan ikut di dalam sup.sh (tiap 6 jam)
#    Sumber update HANYA rilis resmi GitHub zpalmtree/seine.
#    sha256 selalu dicocokkan dengan SHA256SUMS.txt rilis tersebut.
#    Kalau verifikasi gagal / service mati setelah update -> biner lama
#    dikembalikan (rollback otomatis).
#
#  KENAPA AMAN DIAUDIT
#    1. URL download menunjuk TAG rilis tetap (v0.3.1), bukan "latest",
#       jadi file yang diambil tidak bisa berubah diam-diam.
#    2. sha256 ditanam di script (ad8736fd... & d601b1f2...) DAN dicocokkan
#       dengan SHA256SUMS.txt resmi rilis v0.3.1. Tidak cocok = script STOP,
#       file tidak dieksekusi.
#    3. Persistensi cuma systemd standar (Restart=always) atau, kalau di
#       container tanpa systemd, supervisor shell biasa. Log terbuka:
#       journalctl -u bnt-miner -f
#    4. Ada perintah uninstall bawaan.
#
#  CARA PAKAI (satu baris, tidak ada pertanyaan)
#    sh install.sh              # pasang + jalan + auto-update ON
#    DRYRUN=1 sh install.sh     # cuma tampilkan rencana
#    THREADS=2 sh install.sh    # paksa jumlah lane
#    AUTO_UPDATE=0 sh install.sh  # pasang tanpa auto-update
#    sh install.sh status       # cek kondisi + versi + jadwal update
#    sh install.sh check        # cek versi terbaru di GitHub (tanpa ubah)
#    sh install.sh update-now   # update sekarang (dipakai timer)
#    sh install.sh uninstall    # hapus semua
#
#  ALAMAT PAYOUT: WAJIB diisi wallet BNT Anda sendiri (93 karakter, huruf/angka base58).
#    PAYOUT=<alamat-93-char-anda> sh install.sh
#  Repo ini SENGAJA tidak menyertakan alamat wallet siapa pun.
# ==============================================================================
set -u

SEINE_VER="${SEINE_VER:-v0.3.1}"
GH_REPO="zpalmtree/seine"
UA="seine-installer/2.0"

PAYOUT="${PAYOUT:-}"
POOL_URL="${POOL_URL:-stratum+tcp://bntpool.com:3333}"
DIR="${DIR:-/opt/seine}"
WORKER="${WORKER:-$(hostname 2>/dev/null | cut -c1-24)}"
[ -z "${WORKER:-}" ] && WORKER="worker-$(date +%s | tail -c 5)"
AUTO_UPDATE="${AUTO_UPDATE:-1}"
AU_UNIT="seine-autoupdate.service"
AU_TIMER="seine-autoupdate.timer"
MODE="${1:-install}"

say() { echo "[bnt] $*"; }
die() { echo "[bnt] ERROR: $*" >&2; exit 1; }

# ---- helper jaringan / hash --------------------------------------------------
dl() {  # dl <url> <out>
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL -m 900 --retry 3 --retry-delay 2 --retry-all-errors -A "$UA" -o "$2" "$1" 2>/dev/null
  elif command -v wget >/dev/null 2>&1; then
    wget -q -T 300 -U "$UA" -O "$2" "$1" 2>/dev/null
  elif command -v python3 >/dev/null 2>&1; then
    python3 - "$1" "$2" <<'PY' 2>/dev/null
import sys, urllib.request
r = urllib.request.Request(sys.argv[1], headers={"User-Agent": "seine-installer/2.0"})
open(sys.argv[2], "wb").write(urllib.request.urlopen(r, timeout=600).read())
PY
  else
    return 1
  fi
}

dl_text() {  # dl_text <url> -> stdout
  T=$(mktemp 2>/dev/null || echo /tmp/.bnt.$$)
  if dl "$1" "$T" && [ -s "$T" ]; then cat "$T"; rm -f "$T"; return 0; fi
  rm -f "$T"; return 1
}

sha_of() {  # sha_of <file>
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | awk '{print $1}'
  elif command -v python3 >/dev/null 2>&1; then
    python3 -c "import hashlib,sys;print(hashlib.sha256(open(sys.argv[1],'rb').read()).hexdigest())" "$1"
  fi
}

ver_of() {  # ver_of <binary> -> x.y.z
  [ -x "$1" ] || return 1
  "$1" --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1
}

latest_tag() {  # latest_tag -> vX.Y.Z dari rilis resmi GitHub
  dl_text "https://api.github.com/repos/$GH_REPO/releases/latest" \
    | grep -m1 '"tag_name"' | sed 's/.*"tag_name": *"//;s/".*//'
}

# ---- arsitektur --------------------------------------------------------------
ARCH=$(uname -m)
case "$ARCH" in
  x86_64|amd64)
    ASSET='seine-linux-x86_64.tar.gz'
    SHA256='ad8736fda31c4815eb2672f2e6fd1974f295f47e03d22b49f384cceb5fef2d81' ;;
  aarch64|arm64)
    ASSET='seine-linux-aarch64.tar.gz'
    SHA256='d601b1f2dd7dbed26b2cf36e9c64354860a95d82aed98afa0ce991bcfc41e861' ;;
  *)
    ASSET=''; SHA256='' ;;
esac

MEM_MB=$(awk '/MemTotal/{printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 2048)
for f in /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes; do
  if [ -r "$f" ]; then
    v=$(cat "$f" 2>/dev/null)
    case "$v" in ''|max|*[!0-9]*) : ;; *)
      cm=$(( v / 1048576 ))
      [ "$cm" -gt 0 ] && [ "$cm" -lt "$MEM_MB" ] && MEM_MB=$cm ;;
    esac
  fi
done
CPU=$(nproc 2>/dev/null || echo 1)
if [ -z "${THREADS:-}" ] || [ "${THREADS}" = "auto" ]; then
  THREADS=$(( (MEM_MB - 700) / 2100 ))
  [ "$THREADS" -gt "$CPU" ] && THREADS=$CPU
  [ "$THREADS" -lt 1 ] && THREADS=1
fi
CPU_QUOTA="${CPU_QUOTA:-$(( CPU * 90 ))%}"

HAS_SD=0
if [ "$(id -u 2>/dev/null || echo 1)" = 0 ] && command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then HAS_SD=1; fi

BASE_URL="https://github.com/$GH_REPO/releases/download/$SEINE_VER"

# ---- sub-perintah ------------------------------------------------------------
if [ "$MODE" = "status" ]; then
  say "versi terpasang : $(ver_of "$DIR/seine" 2>/dev/null || echo '-')"
  if [ "$HAS_SD" = 1 ] && [ -f "/etc/systemd/system/bnt-miner.service" ]; then
    say "service         : bnt-miner -> $(systemctl is-active bnt-miner 2>/dev/null) / $(systemctl is-enabled bnt-miner 2>/dev/null)"
    say "auto-update     : $AU_TIMER -> $(systemctl is-enabled "$AU_TIMER" 2>/dev/null || echo 'tidak-terpasang')"
    systemctl list-timers "$AU_TIMER" --no-pager 2>/dev/null | sed -n 2p
    echo "--- 12 baris log terakhir ---"
    journalctl -u bnt-miner -n 12 --no-pager 2>/dev/null
  else
    pgrep -ax seine 2>/dev/null || echo "seine tidak jalan"
    [ -f "$DIR/sup.pid" ] && say "supervisor pid : $(cat "$DIR/sup.pid" 2>/dev/null)"
    echo "--- 12 baris log terakhir ($DIR/mine.log) ---"
    tail -12 "$DIR/mine.log" 2>/dev/null
  fi
  exit 0
fi

if [ "$MODE" = "check" ]; then
  CUR=$(ver_of "$DIR/seine" 2>/dev/null || echo '-')
  LAT=$(latest_tag 2>/dev/null || echo '-')
  say "terpasang : ${CUR:-'-'}"
  say "terbaru   : ${LAT:-'-'}   (rilis resmi github.com/$GH_REPO)"
  if [ "${CUR#v}" = "${LAT#v}" ]; then say "status    : sudah versi terbaru"; else say "status    : ada versi baru (jalankan: sh $0 update-now)"; fi
  exit 0
fi

if [ "$MODE" = "uninstall" ]; then
  if command -v systemctl >/dev/null 2>&1 && [ -f /etc/systemd/system/bnt-miner.service ]; then
    systemctl disable --now "$AU_TIMER" >/dev/null 2>&1
    systemctl stop bnt-miner 2>/dev/null
    systemctl disable bnt-miner 2>/dev/null
    rm -f /etc/systemd/system/bnt-miner.service "/etc/systemd/system/$AU_UNIT" "/etc/systemd/system/$AU_TIMER"
    systemctl daemon-reload
    say "service bnt-miner + timer $AU_TIMER dihapus"
  fi
  if [ -f "$DIR/sup.pid" ]; then kill "$(cat "$DIR/sup.pid")" 2>/dev/null; fi
  pkill -x seine 2>/dev/null && say "proses seine dihentikan"
  rm -rf "$DIR"
  say "selesai, tidak ada yang tersisa di $DIR"
  exit 0
fi

# ---- update-now: dipanggil timer (systemd) atau sup.sh (container) -----------
if [ "$MODE" = "update-now" ]; then
  LOGTAG="seine-autoupdate"
  BIN="$DIR/seine"
  STAMP="$DIR/.last_update_check"
  [ -x "$BIN" ] || { echo "[$LOGTAG] SKIP: binary $BIN tidak ada"; exit 1; }
  [ -n "$ASSET" ] || { echo "[$LOGTAG] SKIP: arsitektur $(uname -m) tidak didukung"; exit 1; }

  CUR=$(ver_of "$BIN")
  LAT=$(latest_tag)
  [ -n "${LAT:-}" ] || { echo "[$LOGTAG] SKIP: GitHub API tidak terbaca (jaringan?)"; date -u +%s > "$STAMP" 2>/dev/null; exit 1; }
  date -u +%s > "$STAMP" 2>/dev/null
  echo "[$LOGTAG] lokal=${CUR:-?} terbaru=$LAT (sumber: rilis resmi $GH_REPO)"
  if [ "${CUR#v}" = "${LAT#v}" ]; then echo "[$LOGTAG] OK: sudah versi terbaru ($CUR)"; exit 0; fi

  URLBASE="https://github.com/$GH_REPO/releases/download/$LAT"
  T=$(mktemp -d)
  OFF=$(dl_text "$URLBASE/SHA256SUMS.txt" | awk -v a="$ASSET" '$2==a || $2=="*"a {print $1}' | head -1)
  if [ -z "${OFF:-}" ]; then echo "[$LOGTAG] GAGAL: SHA256SUMS.txt rilis $LAT tidak memuat $ASSET"; rm -rf "$T"; exit 1; fi
  if ! dl "$URLBASE/$ASSET" "$T/$ASSET" || [ ! -s "$T/$ASSET" ]; then
    echo "[$LOGTAG] GAGAL: download $ASSET dari rilis resmi $LAT"; rm -rf "$T"; exit 1
  fi
  GOT=$(sha_of "$T/$ASSET")
  if [ "$GOT" != "$OFF" ]; then
    echo "[$LOGTAG] GAGAL: sha256 tidak cocok (dapat $GOT, resmi $OFF) -> tidak dieksekusi"; rm -rf "$T"; exit 1
  fi
  echo "[$LOGTAG] sha256 VERIFIED: $GOT"
  if ! tar xzf "$T/$ASSET" -C "$T" 2>/dev/null; then echo "[$LOGTAG] GAGAL: ekstrak"; rm -rf "$T"; exit 1; fi
  NEW=$(find "$T" -type f -name seine | head -1)
  [ -n "${NEW:-}" ] || { echo "[$LOGTAG] GAGAL: binary tidak ada di arsip"; rm -rf "$T"; exit 1; }
  chmod +x "$NEW" 2>/dev/null
  NEWV=$(ver_of "$NEW")
  [ -n "${NEWV:-}" ] || { echo "[$LOGTAG] GAGAL: binary baru tidak bisa dijalankan"; rm -rf "$T"; exit 1; }

  BAK="$BIN.bak-$(date +%Y%m%d%H%M%S 2>/dev/null)"
  cp -a "$BIN" "$BAK" 2>/dev/null
  RESTART_SD=0
  if [ "$HAS_SD" = 1 ] && [ -f /etc/systemd/system/bnt-miner.service ]; then
    RESTART_SD=1
    systemctl stop bnt-miner >/dev/null 2>&1
  else
    if [ -f "$DIR/sup.pid" ]; then kill "$(cat "$DIR/sup.pid")" 2>/dev/null; fi
    pkill -x seine 2>/dev/null
    sleep 2
  fi
  if ! install -m 755 "$NEW" "$BIN"; then
    echo "[$LOGTAG] GAGAL: tidak bisa menulis $BIN"
    [ -f "$BAK" ] && install -m 755 "$BAK" "$BIN"
    [ "$RESTART_SD" = 1 ] && systemctl start bnt-miner >/dev/null 2>&1
    rm -rf "$T"; exit 1
  fi
  echo "[$LOGTAG] BINER DIGANTI: $CUR -> $NEWV"
  if [ "$RESTART_SD" = 1 ]; then
    systemctl start bnt-miner >/dev/null 2>&1
    sleep 6
    ST=$(systemctl is-active bnt-miner 2>/dev/null)
    echo "[$LOGTAG] bnt-miner -> $ST"
    if [ "$ST" != "active" ]; then
      echo "[$LOGTAG] ROLLBACK: service tidak aktif, balikin biner lama"
      [ -f "$BAK" ] && install -m 755 "$BAK" "$BIN"
      systemctl start bnt-miner >/dev/null 2>&1; sleep 4
      echo "[$LOGTAG] bnt-miner -> $(systemctl is-active bnt-miner 2>/dev/null)"
      rm -rf "$T"; exit 1
    fi
  else
    # container tanpa systemd: hidupkan supervisor lagi
    if [ -x "$DIR/sup.sh" ]; then
      nohup "$DIR/sup.sh" >/dev/null 2>&1 &
      echo $! > "$DIR/sup.pid"
      sleep 8
      pgrep -x seine >/dev/null 2>&1 && echo "[$LOGTAG] seine jalan lagi (pid $(pgrep -x seine | head -1))" \
        || { echo "[$LOGTAG] ROLLBACK: seine tidak hidup, balikin biner lama"
             [ -f "$BAK" ] && install -m 755 "$BAK" "$BIN"
             nohup "$DIR/sup.sh" >/dev/null 2>&1 & echo $! > "$DIR/sup.pid"
             rm -rf "$T"; exit 1; }
    fi
  fi
  rm -rf "$T"
  exit 0
fi

# ==============================================================================
#  INSTALL (default)
# ==============================================================================
say "=============================================================="
say " rencana install"
say "--------------------------------------------------------------"
say " box         : $ARCH, RAM ${MEM_MB} MB, ${CPU} vCPU"
say " lane        : $THREADS  (tiap lane butuh ~2.1 GB RAM)"
say " worker name : $WORKER"
say " pool        : $POOL_URL   (langsung, tanpa relay)"
say " payout      : $PAYOUT"
say " versi seine : $SEINE_VER (tag terkunci)"
say " sumber      : $BASE_URL/$ASSET"
say " verifikasi  : sha256 file == SHA256SUMS.txt resmi == hash di script"
say " instal ke   : $DIR"
say " persistensi : $([ "$HAS_SD" = 1 ] && echo "systemd bnt-miner, Restart=always, enable saat boot" || echo "nohup supervisor (container tanpa systemd)")"
say " cpu limit   : $CPU_QUOTA"
if [ "$AUTO_UPDATE" = 1 ]; then
  say " auto-update : ON  -> $([ "$HAS_SD" = 1 ] && echo "$AU_TIMER harian" || echo "cek tiap 6 jam di dalam sup.sh")"
  say "               sumber HANYA rilis resmi GitHub, sha256 dicek, gagal = rollback"
else
  say " auto-update : OFF (AUTO_UPDATE=0)"
fi
say " uninstall   : sh $0 uninstall"
say "=============================================================="
[ "${DRYRUN:-0}" = 1 ] && { say "DRYRUN=1 -> berhenti di sini, tidak ada yang diubah"; exit 0; }

[ -n "$ASSET" ] || die "arsitektur $ARCH tidak didukung (cuma x86_64 / aarch64)"
if [ -z "${PAYOUT}" ]; then
  printf "\n  PAYOUT belum diisi.\n\n  Cara pakai:\n    PAYOUT=<alamat-wallet-BNT-anda> sh install.sh\n\n  Alamat wallet BNT ada di blocknet-core wallet Anda (93 karakter).\n  Jangan pakai alamat dari repo ini - repo ini tidak menyimpan wallet siapa pun.\n\n" >&2
  exit 1
fi
[ "${#PAYOUT}" -eq 93 ] || die "alamat payout harus 93 karakter (ini ${#PAYOUT}). Pakai wallet BNT Anda."
[ "$HAS_SD" = 0 ] && [ "$(id -u)" != 0 ] && say "peringatan: bukan root, sistem mungkin butuh sudo"

# ---- download binary resmi + verifikasi sha256 -------------------------------
mkdir -p "$DIR" 2>/dev/null || die "tidak bisa membuat $DIR (coba: DIR=/tmp/seine sh $0)"
rm -f "$DIR/$ASSET" "$DIR/SHA256SUMS.txt"

say ""
say "1/2 ambil SHA256SUMS.txt resmi rilis $SEINE_VER"
dl "$BASE_URL/SHA256SUMS.txt" "$DIR/SHA256SUMS.txt" \
  || die "tidak bisa ambil SHA256SUMS.txt resmi (jaringan ke github.com?). Script berhenti."
OFFICIAL=$(awk -v a="$ASSET" '$2==a || $2=="*"a {print $1}' "$DIR/SHA256SUMS.txt" | head -1)
[ -n "${OFFICIAL:-}" ] || { rm -f "$DIR/SHA256SUMS.txt"; die "SHA256SUMS.txt resmi tidak memuat $ASSET - ditolak"; }
say "   resmi  : $OFFICIAL"
[ "$OFFICIAL" = "$SHA256" ] || { rm -f "$DIR/SHA256SUMS.txt"; die "hash resmi beda dari hash di script - ditolak"; }
say "   cocok dengan hash di dalam script ini"

say ""
say "2/2 download $ASSET dari rilis resmi $SEINE_VER"
dl "$BASE_URL/$ASSET" "$DIR/$ASSET" \
  || die "download gagal (jaringan box ini ke github.com diblok/lambat). Jalankan ulang, tidak ada fallback mirror."
ACTUAL=$(sha_of "$DIR/$ASSET")
say "   aktual : ${ACTUAL:-<kosong>}"
if [ -z "${ACTUAL:-}" ] || [ "$ACTUAL" != "$OFFICIAL" ]; then
  rm -f "$DIR/$ASSET" "$DIR/SHA256SUMS.txt"
  die "sha256 TIDAK COCOK - file ditolak, tidak dieksekusi"
fi
say "   VERIFIED: file == SHA256SUMS.txt resmi == hash script"

tar xzf "$DIR/$ASSET" -C "$DIR" || die "extract gagal (file kepotong?)"
rm -f "$DIR/$ASSET" "$DIR/SHA256SUMS.txt"
[ -x "$DIR/seine" ] || chmod +x "$DIR/seine" 2>/dev/null
[ -s "$DIR/seine" ] || die "binary seine tidak ada setelah extract"
say "   binary : $DIR/seine ($(wc -c < "$DIR/seine") byte, $(ver_of "$DIR/seine" 2>/dev/null || echo '?'))"

# salinan installer ini supaya auto-update bisa memanggil update-now tanpa file lain
install -m 755 "$0" "$DIR/install.sh" 2>/dev/null || cp "$0" "$DIR/install.sh"

# ---- jalankan ----------------------------------------------------------------
# sengaja TANPA --auto-update: update diurus timer/sup.sh (sha256 dicek dulu)
ARGS="--pool-url $POOL_URL --pool-worker $WORKER --address $PAYOUT --threads $THREADS --cpu-page-mode auto"
say ""
say "perintah miner:"
say "  $DIR/seine $ARGS"
say ""

if [ "$HAS_SD" = 1 ]; then
  say "menulis /etc/systemd/system/bnt-miner.service"
  cat > /etc/systemd/system/bnt-miner.service <<EOF
# dibuat oleh install.sh
# audit: journalctl -u bnt-miner -f     |     hapus: sh $DIR/install.sh uninstall
[Unit]
Description=Seine BNT miner ($WORKER)
Documentation=https://github.com/$GH_REPO
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
WorkingDirectory=$DIR
Environment=PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ExecStart=$DIR/seine $ARGS
Restart=always
RestartSec=20
Nice=10
CPUQuota=$CPU_QUOTA
LimitNOFILE=65535
StandardOutput=journal
StandardError=journal

[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  systemctl enable bnt-miner >/dev/null 2>&1
  systemctl restart bnt-miner
  sleep 12
  say "status  : $(systemctl is-active bnt-miner)"
  say "enabled : $(systemctl is-enabled bnt-miner 2>/dev/null)"
  journalctl -u bnt-miner -n 8 --no-pager 2>/dev/null | sed 's/^/    /'

  # ---- auto-update harian via systemd timer ----
  if [ "$AUTO_UPDATE" = 1 ]; then
    say ""
    say "pasang auto-update harian (systemd timer)"
    cat > "/etc/systemd/system/$AU_UNIT" <<EOF
# dibuat oleh install.sh - log: journalctl -u $AU_UNIT
[Unit]
Description=Seine auto-update (rilis resmi GitHub, sha256 verified)
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/bin/sh $DIR/install.sh update-now
Nice=10
TimeoutStartSec=900
EOF
    cat > "/etc/systemd/system/$AU_TIMER" <<EOF
[Unit]
Description=Seine auto-update harian

[Timer]
OnBootSec=15min
OnUnitActiveSec=24h
RandomizedDelaySec=30min
Persistent=true

[Install]
WantedBy=timers.target
EOF
    systemctl daemon-reload
    systemctl enable --now "$AU_TIMER" >/dev/null 2>&1
    say "   timer : $(systemctl is-enabled "$AU_TIMER" 2>/dev/null || echo gagal) / $(systemctl is-active "$AU_TIMER" 2>/dev/null || echo -)"
    systemctl list-timers "$AU_TIMER" --no-pager 2>/dev/null | sed -n '1,2p' | sed 's/^/   /'
  fi
else
  say "tidak ada systemd -> supervisor nohup, log $DIR/mine.log"
  pkill -x seine 2>/dev/null
  if [ -f "$DIR/sup.pid" ]; then kill "$(cat "$DIR/sup.pid")" 2>/dev/null; fi
  cat > "$DIR/sup.sh" <<EOF
#!/bin/sh
# supervisor sederhana: jalankan ulang miner kalau mati. Hentikan: kill \$(cat $DIR/sup.pid)
# sekalian cek update tiap 6 jam (AUTO_UPDATE=$AUTO_UPDATE)
while true; do
  NOW=\$(date -u +%s 2>/dev/null || echo 0)
  LAST=\$(cat $DIR/.last_update_check 2>/dev/null || echo 0)
  case "\$LAST" in ''|*[!0-9]*) LAST=0 ;; esac
  if [ "$AUTO_UPDATE" = 1 ] && [ \$(( NOW - LAST )) -ge 21600 ]; then
    /bin/sh $DIR/install.sh update-now >> $DIR/autoupdate.log 2>&1
  fi
  cd $DIR && $DIR/seine $ARGS >> $DIR/mine.log 2>&1
  echo "[\$(date -u +%FT%TZ)] miner berhenti, restart 10s" >> $DIR/mine.log
  sleep 10
done
EOF
  chmod +x "$DIR/sup.sh"
  nohup "$DIR/sup.sh" >/dev/null 2>&1 &
  echo $! > "$DIR/sup.pid"
  sleep 15
  say "supervisor pid: $(cat "$DIR/sup.pid" 2>/dev/null)"
  tail -8 "$DIR/mine.log" 2>/dev/null | sed 's/^/    /'
  if [ "$AUTO_UPDATE" = 1 ]; then
    say "auto-update : cek tiap 6 jam di dalam sup.sh -> log $DIR/autoupdate.log"
  fi
fi

echo ""
say "SELESAI."
say "worker = $WORKER   lane = $THREADS   pool = $POOL_URL   versi = $SEINE_VER"
say "pantau di https://bntpool.com -> cari worker bernama '$WORKER'"
say "cek update : sh $DIR/install.sh check | update-now"
say "berhenti total: sh $DIR/install.sh uninstall"