# Relay stratum

## Kapan perlu relay

Pool stratum adalah koneksi TCP panjang. Banyak host memutus koneksi diam
setelah beberapa menit (NAT timeout, container network yang agresif, kebijakan
provider). Gejalanya: miner jalan, share masuk beberapa, lalu `connection reset`
dan restart. Di sisi pool, worker terlihat hidup-mati.

Relay menyelesaikan ini karena koneksi ke pool dijaga dari satu host yang stabil,
dan miner konek ke relay di jaringan lokal/datacenter yang sama.

## Pasang

```sh
sh relay/install-relay.sh 8443           # satu port
sh relay/install-relay.sh 8443 8444      # port relay + port status JSON
sh relay/install-relay.sh remove         # cabut
```

Hasilnya unit `bnt-relay.service`, file di `/opt/bnt-relay/relay.py`.

```sh
systemctl status bnt-relay --no-pager
curl -s http://127.0.0.1:8444/
```

Contoh status:

```json
{"active":3,"total":17,"rejected":0,"bytes_up":128,"bytes_down":9412,
 "upstream_fail":0,"started":1762390000,"upstream":"bntpool.com:3333",
 "ports":[8443],"uptime":412}
```

Yang dibaca:

| Field | Arti |
|---|---|
| `active` | koneksi miner yang sedang hidup |
| `total` | total koneksi sejak proses start |
| `rejected` | gagal konek ke upstream |
| `upstream_fail` | jumlah kegagalan membuka koneksi ke pool |
| `bytes_down` | data dari pool ke miner (harus naik terus) |

`rejected` naik terus = relay tidak bisa keluar ke pool, masalah jaringan host relay.
`bytes_down` diam padahal `active` > 0 = miner tidak mengirim share.

## Pakai di miner

```sh
PAYOUT=<alamat> POOL_URL=stratum+tcp://IP-BOX-RELAY:8443 sh install.sh
```

Atau kalau miner sudah jalan, ubah argumen di unit:

```sh
systemctl edit --full bnt-miner
systemctl daemon-reload && systemctl restart bnt-miner
```

## Soal dev fee

`seine` menagih dev fee:

| `--pool-url` | Dev fee |
|---|---|
| hostname `bntpool.com` | **1,0%** |
| selain itu (IP relay, hostname lain) | **2,5%** |

Jadi relay by-IP menaikkan dev fee dari 1,0% jadi 2,5%. Itu trade-off yang
disengaja: stabilitas koneksi vs 1,5% hasil.

Kalau mau dua-duanya, taruh relay di belakang hostname pool lewat DNS sendiri
dan pastikan `--pool-url` tetap memakai nama, bukan IP. Kalau tidak mau repot,
konek langsung ke `bntpool.com:3333` — script default memang begitu.

## Batasan

- relay **tidak** menambah hashrate. Dia hanya menjaga koneksi.
- relay **tidak** menyimpan share; semua akuntansi tetap di pool.
- satu relay cukup untuk puluhan miner. Jangan pasang satu relay per miner.
- relay tidak butuh wallet, tidak butuh config. Zero state.