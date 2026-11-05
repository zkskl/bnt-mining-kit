# BNT Mining Kit

Script setup mining **Blocknet (BNT)** pakai miner open-source [`seine`](https://github.com/zpalmtree/seine) — satu baris paste, langsung jalan, auto-update harian.

![shell](https://img.shields.io/badge/shell-POSIX-4EAA25?logo=gnubash&logoColor=white)
![platform](https://img.shields.io/badge/linux-x86__64%20%7C%20aarch64-0b7285)
![systemd](https://img.shields.io/badge/systemd%20%7C%20nohup-supported-2496ED)
![wallet](https://img.shields.io/badge/wallet-none%20stored-c0392b)
![license](https://img.shields.io/badge/license-MIT-c9a96e)

> **Repo ini tidak menyimpan alamat wallet apa pun.** Semua alamat payout diisi oleh kamu sendiri lewat variabel `PAYOUT`. Tidak ada telemetri, tidak ada mirror pribadi — semua download langsung dari rilis resmi GitHub.

---

## Isi repo

| Path | Fungsi |
|---|---|
| `scripts/install.sh` | Installer utama. Deteksi systemd/nohup, verifikasi sha256, rollback otomatis kalau update gagal. |
| `scripts/update.sh` | Upgrade box yang **sudah** mining tanpa menyentuh config / worker / threads. |
| `scripts/autoupdate.sh` | Pasang timer harian (systemd timer atau cron) yang manggil `update.sh update-now`. |
| `relay/relay.py` | Relay stratum TCP (stdlib doang). Buat box yang koneksinya suka diputus pool. |
| `relay/install-relay.sh` | Bikin relay di atas jadi service systemd. |
| `docs/` | Catatan thread/RAM, troubleshooting, dan relay. |

---

## Butuh apa

- Linux x86_64 atau aarch64 (VPS, dedi, container, WSL)
- RAM **minimal 2 GiB per lane** (1 lane ≈ 2,02 GiB RSS)
- Port keluar TCP 3333 **atau** relay sendiri
- Wallet BNT (93 karakter, huruf+angka) — dari wallet `blocknet-core`

---

## Quick start

### 1. Install di box baru

```sh
PAYOUT=<alamat-93-char-kamu> sh install.sh
```

Atau langsung dari repo ini:

```sh
curl -fsSLO https://raw.githubusercontent.com/zkskl/bnt-mining-kit/main/scripts/install.sh
PAYOUT=<alamat-93-char-kamu> sh install.sh
```

Yang dilakukan installer:

1. deteksi arsitektur (`x86_64` / `aarch64`)
2. download rilis `seine` dari **tag tetap** di GitHub resmi
3. cocokkan `sha256` dengan `SHA256SUMS.txt` rilis — tidak cocok = stop
4. hitung lane otomatis dari RAM (bisa dipaksa pakai `THREADS=`)
5. pasang service: `systemd` kalau ada, kalau tidak `sup.sh` supervisor
6. pasang auto-update harian
7. print status + perintah cek log

### 2. Opsi installer

```sh
PAYOUT=<alamat> sh install.sh                 # install + jalan + auto-update ON
PAYOUT=<alamat> THREADS=2 sh install.sh       # paksa jumlah lane
PAYOUT=<alamat> WORKER=box-jakarta-01 sh install.sh
PAYOUT=<alamat> AUTO_UPDATE=0 sh install.sh   # tanpa auto-update
PAYOUT=<alamat> POOL_URL=stratum+tcp://IP-RELAY:8443 sh install.sh
DRYRUN=1 PAYOUT=<alamat> sh install.sh        # cuma tampilkan rencana, tidak nulis apa pun
```

### 3. Cek kondisi box

```sh
sh install.sh status      # unit, versi, lane, args, jadwal update
sh install.sh check       # versi terbaru di GitHub (tanpa ubah apa pun)
sh install.sh update-now  # update sekarang
sh install.sh uninstall   # hapus semuanya
```

---

## Update box yang sudah jalan

Jangan install ulang. Pakai ini — config, worker, threads, dan pool tetap dipakai ulang:

```sh
curl -fsSLO https://raw.githubusercontent.com/zkskl/bnt-mining-kit/main/scripts/update.sh
sh update.sh
```

```sh
sh update.sh              # cek + upgrade ke rilis resmi terbaru
sh update.sh update-now   # dipakai timer
sh update.sh status       # versi terpasang vs versi terbaru
```

Verifikasi tetap sama: `sha256` harus sama dengan `SHA256SUMS.txt` rilis resmi. Gagal → biner lama dikembalikan (rollback otomatis), mining tidak mati.

## Auto-update harian

```sh
sh autoupdate.sh          # pasang timer (systemd) atau cron
sh autoupdate.sh status   # jadwal + log terakhir
sh autoupdate.sh remove   # cabut
```

Default: tiap hari **04:17**, random delay ±30 menit, `Persistent=true` (kalau box mati saat jadwal, jalan begitu nyala).

---

## Berapa lane (thread) yang aman

Rumus gampang:

```
lane = min(nproc, floor((RAM_GB - 1) / 2.02))
```

| RAM | vCPU | Lane yang masuk akal |
|---|---|---|
| 4 GiB | 2 | 1 |
| 7,5 GiB | 2–4 | 2 |
| 16 GiB | 2 | 2 (CPU yang jadi batas, bukan RAM) |
| 16 GiB | 6 | 6 |
| 32 GiB | 8 | 8 |

Dua aturan yang mahal kalau dilanggar:

- **Jangan lebih dari `nproc`.** Lane ke-3 di box 2 vCPU cuma berebut core yang sama, total hashrate naik tipis, RAM kepakai dobel.
- **HugePages jangan diaktifkan di box < 16 GiB.** Butuh ~2 GiB terkunci per lane; kalau tidak muat, miner langsung OOM.
- **Jangan pakai `--allow-oversubscribe`.** Sisa RAM jadi ~200 MB dan miner masuk loop OOM.

Detail: [`docs/threads-and-ram.md`](docs/threads-and-ram.md)

---

## Relay (opsional)

Kalau miner sering mati sendiri padahal pool sehat, biasanya koneksi stratum-nya yang diputus di jalan. Relay di depan pool menyelesaikan ini:

```sh
sh relay/install-relay.sh 8443 8444       # port relay 8443, status JSON 8444
curl -s http://127.0.0.1:8444/            # lihat active/total/rejected
```

Lalu install miner dengan `POOL_URL=stratum+tcp://IP-BOX-RELAY:8443`.

Catatan: `seine` menagih **dev fee 2,5%** kalau `--pool-url` menunjuk host selain `bntpool.com` (relay by IP ikut kena 2,5%, konek langsung ke `bntpool.com` cuma 1,0%). Kalau dev fee lebih penting daripada stabilitas, konek langsung.

Detail: [`docs/relay.md`](docs/relay.md)

---

## Verifikasi & keamanan

Yang bisa kamu audit sendiri sebelum menjalankan:

```sh
# 1. lihat seluruh isi script
curl -fsSL https://raw.githubusercontent.com/zkskl/bnt-mining-kit/main/scripts/install.sh | less

# 2. cek tidak ada alamat wallet di dalamnya
grep -nE '[1-9A-HJ-NP-Za-km-z]{90,}' scripts/*.sh

# 3. dry-run dulu
DRYRUN=1 PAYOUT=<alamat> sh install.sh
```

Prinsip yang dipakai:

- sumber binary cuma **satu**: rilis resmi `zpalmtree/seine`
- tag versi dikunci, bukan `latest`, jadi file tidak berubah diam-diam
- `sha256` dicocokkan dua kali (nilai tertanam + `SHA256SUMS.txt` rilis)
- persistensi cuma systemd `Restart=always` atau supervisor shell
- ada `uninstall` bawaan, tidak ada yang disembunyikan

---

## Troubleshooting cepat

| Gejala | Penyebab | Aksi |
|---|---|---|
| `Killed` tepat setelah `precomputing refs` | RAM kurang | turunkan lane: `THREADS=1 sh install.sh` |
| Jalan tapi hashrate `0.0` | share pertama belum masuk (~1–2 menit), pool avg lambat | tunggu, cek `accepted` bukan hashrate |
| Restart terus (`NRestarts` naik) | OOM loop | cek `journalctl -u bnt-miner -n 50`, kurangi lane |
| `connection reset` berulang | koneksi stratum diputus | pasang relay |
| Worker tidak muncul di pool | belum ada share accepted | tunggu ~75 detik, cek nama worker (maks 24 char) |
| `sha256 mismatch` | download korup / jaringan | ulangi, atau cek `update.sh status` |

Lengkap: [`docs/troubleshooting.md`](docs/troubleshooting.md)

---

## FAQ

**Alamat wallet-nya di mana?**
Tidak ada di repo ini, dan itu disengaja. Alamat payout diambil dari `PAYOUT` yang kamu isi sendiri. Kalau kamu clone repo ini dan menjalankannya tanpa `PAYOUT`, installer akan berhenti dan menampilkan cara pakainya.

**Ini open source?**
Ya, MIT. Script-nya shell biasa, miner-nya [`zpalmtree/seine`](https://github.com/zpalmtree/seine).

**Bisa jalan di container tanpa systemd?**
Bisa. Installer otomatis pakai `sup.sh` supervisor (loop restart). Cocok buat container panel/Pterodactyl.

**Berapa hashrate per box?**
Tergantung CPU. Xeon 8488C (2023) ≈ 0,9–1,0 H/s per lane. Xeon 8280 (2019) ≈ 0,55 H/s per lane. Box 2 vCPU dengan 2 lane biasanya 1,1–1,9 H/s.

**Pool-nya bisa diganti?**
Ya, `POOL_URL=`. Default `stratum+tcp://bntpool.com:3333`.

---

## Lisensi

MIT — lihat [LICENSE](LICENSE). Miner `seine` punya lisensinya sendiri di repo aslinya. Pakai dengan risiko sendiri; mining itu listrik dan waktu, bukan jaminan cuan.