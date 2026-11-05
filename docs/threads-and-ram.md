# Thread / RAM — angka sebenarnya

Miner `seine` pakai Argon2id dengan arena besar. Ini bukan miner yang bisa
di-oversubscribe santai; dia alokasi memorinya di awal dan langsung ditolak
kalau tidak muat.

## Angka terukur

| Item | Nilai |
|---|---|
| RSS per lane (thread) | **≈ 2,02 GiB** |
| RSS 1 lane | 2,12 GiB |
| RSS 2 lane | 4,03 GiB |
| Hashrate per lane (Xeon 8488C, 2023) | ≈ 0,93 H/s |
| Hashrate per lane (Xeon 8280, 2019) | ≈ 0,55 H/s |
| Hashrate per lane (AMD EPYC 7713, clock dipin 2,0 GHz) | ≈ 0,55 H/s |
| Waktu share pertama | 60–120 detik |

Pelajaran penting: **generasi CPU lebih menentukan daripada jumlah core.**
Box 2 vCPU Xeon 8488C bisa lebih cepat dari box 6 vCPU Xeon 8280.

## Rumus lane

```
lane = min(nproc, floor((RAM_GB - 1) / 2.02))
```

`-1` GiB dipakai OS + agent + buffer page cache.

Contoh:

- 4 GiB, 2 vCPU → `min(2, floor(3/2.02)) = 1`
- 7,6 GiB, 2 vCPU → `min(2, floor(6.6/2.02)) = 2`
- 15,6 GiB, 2 vCPU → `min(2, 7) = 2` (CPU yang jadi batas)
- 15,6 GiB, 6 vCPU → `min(6, 7) = 6`
- 31 GiB, 8 vCPU → `min(8, 14) = 8`

## Jangan lakukan ini

**Lane > nproc.** Lane tambahan cuma time-share core yang sama. Hasrate total
naik sedikit, RAM kepakai dobel, dan risiko OOM naik. Di box 2 vCPU, lane ke-3
hampir selalu minus.

**HugePages di box kecil.** HugePages mengunci memori di awal. Per lane butuh
~2 GiB terkunci. Aturan praktis: baru aman kalau **RAM ≥ 16 GiB dan sisa bebas
≥ 4,5 GiB setelah miner jalan**. Di box 7,5 GiB hasilnya OOM.

```sh
# cek dulu sebelum mengaktifkan
grep MemAvailable /proc/meminfo
sysctl vm.nr_hugepages      # 0 = mati (default aman)
```

**`--allow-oversubscribe`.** Flag ini memaksa miner jalan walau precheck RAM
gagal. Hasilnya sisa RAM ~200 MB dan miner masuk loop OOM/restart.

## Tanda RAM sudah kelewat

```sh
free -m                          # lihat "available", bukan "free"
dmesg | grep -i "killed process" # OOM killer
journalctl -u bnt-miner -n 50    # service restart berulang
systemctl show bnt-miner -p NRestarts
```

Gejala khas: log berhenti tepat setelah `precomputing refs` lalu `Killed`.
Itu RAM, **bukan** binary rusak atau pool down.

## Container / panel

Di dalam container, `nproc` dan `MemTotal` melaporkan **host**, bukan limit
container. Jadi deteksi otomatis bisa salah besar. Ambil limit sebenarnya:

```sh
cat /sys/fs/cgroup/memory.max 2>/dev/null || cat /sys/fs/cgroup/memory/memory.limit_in_bytes
cat /sys/fs/cgroup/cpu.max 2>/dev/null
```

Kalau `memory.max` = `max` (tanpa limit), pakai `MemAvailable` sebagai patokan
dan paksa lane secara eksplisit:

```sh
PAYOUT=<alamat> THREADS=1 sh install.sh
```