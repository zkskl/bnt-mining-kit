# Troubleshooting

Urutan probe yang benar: **box dulu, pool kemudian, jaringan terakhir.**
Jangan langsung nuduh pool.

## 1. Miner mati / restart terus

```sh
systemctl status bnt-miner --no-pager
systemctl show bnt-miner -p NRestarts
journalctl -u bnt-miner -n 80 --no-pager
```

Baca dua hal: **exit code** dan **baris terakhir sebelum mati**.

| Log terakhir | Arti |
|---|---|
| `precomputing refs` lalu `Killed` | RAM tidak cukup → turunkan lane |
| `configured CPU lanes need ~2.00 GiB RAM ... available ~769 MiB` | precheck menolak, sama: lane terlalu banyak |
| `connection reset by peer` | koneksi stratum diputus → relay |
| `failed to connect` | DNS/firewall box |
| exit code 127 | `nohup` gagal, biasanya `mine.sh` tidak ada di direktori yang sama dengan binary |

Perbaikan paling sering: `THREADS=1` lalu install ulang.

## 2. Jalan tapi hashrate 0.0

Hashrate di awal **selalu** rendah. Itu rata-rata yang merambat, bukan
kecepatan instan. Jangan lihat hashrate, lihat **jumlah share accepted**:

```sh
journalctl -u bnt-miner -f | grep -i "accepted"
```

- share pertama: 60–120 detik setelah start
- hashrate stabil: ~15–30 menit
- worker muncul di dashboard pool: setelah share pertama diterima

Kalau 10 menit belum ada satu share pun padahal CPU 100%, curiga koneksi
(bagian 4), bukan CPU.

## 3. Worker tidak muncul di pool

- nama worker dipotong **24 karakter**, jangan pakai spasi
- worker baru tidak tampil sampai ada share accepted
- kalau pakai relay: pastikan relay benar-benar meneruskan data (lihat `docs/relay.md`)

Cek dari sisi box:

```sh
ss -tnp | grep seine          # ada koneksi ESTABLISHED ke pool/relay?
```

## 4. Koneksi putus berulang

Tes jalur langsung, tanpa miner:

```sh
# ganti host/port sesuai pool yang dipakai
timeout 10 nc -v bntpool.com 3333 </dev/null
```

- **connect sukses lalu langsung EOF/RST** → jalur ke pool tidak stabil
  (sering terjadi di container/NAT ketat). Solusi: pasang relay sendiri,
  miner konek ke relay.
- **timeout / refused** → port keluar diblok firewall box atau provider.

Kalau relay sudah dipasang tapi miner masih putus, tes relay-nya:

```sh
timeout 10 nc -v 127.0.0.1 8443 </dev/null
curl -s http://127.0.0.1:8444/    # rejected naik = relay tidak bisa ke upstream
```

## 5. Update gagal / sha256 mismatch

```sh
sh update.sh status
```

- `sha256 mismatch` → file download korup. Ulangi; kalau konsisten, cek ruang disk.
- biner lama tetap jalan, karena rollback otomatis. Mining tidak ikut mati.
- `latest` di GitHub tidak bisa diakses → masalah jaringan box, bukan script.

## 6. Uninstall bersih

```sh
sh install.sh uninstall
```

Kalau pakai cron (tanpa systemd), pastikan tidak ada sisa entri:

```sh
crontab -l
```

## 7. Container tanpa systemd

Installer otomatis pakai `sup.sh`:

```sh
ps aux | grep -E '[s]up.sh|[s]eine'
tail -f /root/seine/mine.log
```

`pkill` di dalam container: pakai pola bracket atau `pkill -x`, kalau tidak
shell yang menjalankan script ikut ke-SIGTERM (gejalanya: terminal seperti
hang padahal miner sudah mati).