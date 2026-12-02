#!/usr/bin/env python3
"""Tiny threaded HTTPS server on 127.0.0.1:443 for the isolated-measuring tests.

Answers every GET/HEAD with 200 "ok"; a Host starting with "stall." gets the
headers and 4 KB of a 100 KB body, then the transfer freezes; a ClientHello
naming dpi.* fails the handshake (a name the provider blocks). Usage: https_stub.py <cert.pem> <key.pem>

The TLS handshake runs in the per-connection thread, not in accept(): a
connection whose ClientHello never arrives (a "drop" candidate) must not stall
the other connections of the same measuring batch.
"""
import http.server, socketserver, ssl, sys, time

CTX = None


class Handler(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def setup(self):
        self.request.settimeout(6)
        self.request = CTX.wrap_socket(self.request, server_side=True)
        super().setup()

    def _ok(self, body=True):
        host = self.headers.get("Host", "")
        if host.startswith("hold"):
            self.nreq = getattr(self, "nreq", 0) + 1
            if host.startswith("holdcut.") and self.nreq > 3:
                time.sleep(12)      # a flow cut in the middle: no answer any more
                return
        self.send_response(200)
        if host.startswith("hold"):
            self.send_header("Connection", "keep-alive")
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", "2")
        self.end_headers()
        if body:
            self.wfile.write(b"ok")

    def do_GET(self):
        if self.headers.get("Upgrade", "").lower() == "websocket":
            import base64, hashlib
            k = self.headers.get("Sec-WebSocket-Key", "")
            acc = base64.b64encode(hashlib.sha1((k + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
            self.protocol_version = "HTTP/1.1"
            self.send_response(101)
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.send_header("Sec-WebSocket-Accept", acc)
            self.end_headers()
            hello = b'{"op":8,"d":{"v":8,"heartbeat_interval":13750}}'
            self.wfile.write(bytes([0x81, len(hello)]) + hello)
            self.wfile.flush()
            self.close_connection = True
            return
        if self.headers.get("Host", "").startswith("stall."):
            self.send_response(200)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", "100000")
            self.end_headers()
            self.wfile.write(b"x" * 4096)
            self.wfile.flush()
            try:
                self.request.settimeout(1)
                self.request.recv(1)      # the client gives up or 1 s passes
            except Exception:
                pass
            return
        if self.path.startswith("/big"):
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("Content-Length", str(524288))
            self.end_headers()
            self.wfile.write(b"z" * 524288)
            return
        self._ok()

    def do_POST(self):
        n = int(self.headers.get("Content-Length", "0") or 0)
        if self.headers.get("Host", "").startswith("stall."):
            try:
                self.rfile.read(min(n, 16384))
            except Exception:
                pass
            time.sleep(12)          # never read the rest, never answer
            return
        while n > 0:
            chunk = self.rfile.read(min(n, 65536))
            if not chunk:
                break
            n -= len(chunk)
        self._ok()

    def do_HEAD(self):
        self._ok(False)


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    allow_reuse_address = True
    daemon_threads = True
    request_queue_size = 1024

    def handle_error(self, request, client_address):
        pass   # failed handshakes are expected


def make_ctx(cert, key):
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.options |= ssl.OP_NO_TLSv1 | ssl.OP_NO_TLSv1_1
    ctx.load_cert_chain(cert, key)
    return ctx


if __name__ == "__main__":
    CTX = make_ctx(sys.argv[1], sys.argv[2])
    def sni(sock, name, ctx):
        if name and name.startswith("dpi."):
            return ssl.ALERT_DESCRIPTION_HANDSHAKE_FAILURE
        return None
    CTX.sni_callback = sni
    HOST = sys.argv[3] if len(sys.argv) > 3 else "127.0.0.1"
    SILENT = sys.argv[4] if len(sys.argv) > 4 else "127.0.0.8"
    def silent():
        import socket
        ls = socket.socket()
        ls.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        ls.bind((SILENT, 443))
        ls.listen(64)
        held = []
        while True:
            c, _ = ls.accept()
            held.append(c)
            del held[:-200]
    import threading
    threading.Thread(target=silent, daemon=True).start()
    for p in (2053, 8443):
        threading.Thread(target=Server((HOST, p), Handler).serve_forever, daemon=True).start()
    srv = Server((HOST, 443), Handler)
    print("https stub on %s:443, silent on %s:443" % (HOST, SILENT))
    sys.stdout.flush()
    srv.serve_forever()
