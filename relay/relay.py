#!/usr/bin/env python3
"""
relay.py - TCP stratum relay kecil untuk mining BNT (Blocknet).

Kenapa perlu relay?
  Beberapa host/container suka memutus koneksi stratum jangka panjang ke pool
  publik (RST / koneksi mati setelah beberapa menit). Relay ini duduk di
  depan pool, menjaga koneksi ke pool tetap hidup, dan miner konek ke sini.

Cara pakai:
  python3 relay.py                       # listen 0.0.0.0:8443 -> bntpool.com:3333
  RELAY_PORT=443 python3 relay.py        # pakai port lain
  RELAY_PORTS=8443,443 python3 relay.py  # banyak port sekaligus
  STATUS_PORT=8444 python3 relay.py      # endpoint status JSON (opsional)

Status:  curl -s http://127.0.0.1:8444/   ->  {"active":..,"total":..,"rejected":..}

Zero dependency. Cuma stdlib.
"""
import json
import os
import socket
import socketserver
import threading
import time

UPSTREAM_HOST = os.environ.get("UPSTREAM_HOST", "bntpool.com")
UPSTREAM_PORT = int(os.environ.get("UPSTREAM_PORT", "3333"))
PORTS = os.environ.get("RELAY_PORTS") or os.environ.get("RELAY_PORT") or "8443"
PORTS = [int(p) for p in PORTS.split(",") if p.strip()]
STATUS_PORT = int(os.environ.get("STATUS_PORT") or os.environ.get("RELAY_STATUS_PORT") or "0")
IDLE_TIMEOUT = int(os.environ.get("IDLE_TIMEOUT", "900"))
CONNECT_TRIES = int(os.environ.get("CONNECT_TRIES", "3"))

stats = {"active": 0, "total": 0, "rejected": 0, "bytes_up": 0, "bytes_down": 0,
         "upstream_fail": 0, "started": int(time.time())}
lock = threading.Lock()


def log(msg):
    print(time.strftime("%Y-%m-%d %H:%M:%S"), msg, flush=True)


def bump(key, n=1):
    with lock:
        stats[key] = stats.get(key, 0) + n


def connect_upstream():
    last = None
    for i in range(CONNECT_TRIES):
        try:
            s = socket.create_connection((UPSTREAM_HOST, UPSTREAM_PORT), timeout=15)
            return s
        except OSError as e:
            last = e
            time.sleep(1.5 * (i + 1))
    raise last


class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        client = self.request
        try:
            client.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1)
            client.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
            client.settimeout(IDLE_TIMEOUT)
        except OSError:
            pass

        try:
            upstream = connect_upstream()
        except Exception as e:
            bump("rejected")
            bump("upstream_fail")
            log("upstream gagal: %s" % e)
            return

        for s in (client, upstream):
            try:
                s.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1)
                s.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
                s.settimeout(IDLE_TIMEOUT)
            except OSError:
                pass

        bump("total")
        bump("active")
        peer = "%s:%s" % self.client_address[:2]
        log("connect %s" % peer)

        def pump(src, dst, key):
            try:
                while True:
                    data = src.recv(65536)
                    if not data:
                        break
                    dst.sendall(data)
                    bump(key, len(data))
            except Exception:
                pass
            finally:
                for s in (src, dst):
                    try:
                        s.shutdown(socket.SHUT_RDWR)
                    except OSError:
                        pass

        t = threading.Thread(target=pump, args=(upstream, client, "bytes_down"), daemon=True)
        t.start()
        pump(client, upstream, "bytes_up")
        try:
            t.join(timeout=5)
        except Exception:
            pass
        bump("active", -1)
        for s in (client, upstream):
            try:
                s.close()
            except OSError:
                pass
        log("disconnect %s" % peer)


class Server(socketserver.ThreadingTCPServer):
    daemon_threads = True
    allow_reuse_address = True
    request_queue_size = 1024


def serve_port(port):
    srv = Server(("0.0.0.0", port), Handler)
    log("relay listening :%d -> %s:%d" % (port, UPSTREAM_HOST, UPSTREAM_PORT))
    srv.serve_forever()


def status_server():
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    class H(BaseHTTPRequestHandler):
        def do_GET(self):
            with lock:
                body = json.dumps(dict(stats, upstream="%s:%d" % (UPSTREAM_HOST, UPSTREAM_PORT),
                                       ports=PORTS, uptime=int(time.time()) - stats["started"])).encode()
            self.send_response(200)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *a):
            pass

    log("status listening :%d" % STATUS_PORT)
    ThreadingHTTPServer(("0.0.0.0", STATUS_PORT), H).serve_forever()


if __name__ == "__main__":
    if STATUS_PORT:
        threading.Thread(target=status_server, daemon=True).start()
    threads = []
    for p in PORTS[:-1]:
        t = threading.Thread(target=serve_port, args=(p,), daemon=True)
        t.start()
        threads.append(t)
    serve_port(PORTS[-1])