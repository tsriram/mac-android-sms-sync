"""Loopback-only HTTPS/WSS fixture. Events contain paths only, never credentials."""
import base64
import hashlib
import hmac
import http.server
import json
from pathlib import Path
import ssl
import sys
import time

root = Path(sys.argv[1])
(root / "events").write_text("")

def sign(code, *parts):
    """The same proof the phone and Mac compute; see PairingOffer in either app."""
    return hmac.new(code.encode(), ("SMSync pairing 2\n" + "\n".join(parts)).encode(), hashlib.sha256).hexdigest()

CODE = "K7QF2M9XR4TB8WNC"


class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_args):
        pass

    def event(self):
        with (root / "events").open("a") as output:
            output.write(self.path + "\n")

    def response(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def authorized(self):
        return self.headers.get("Authorization") == "Bearer " + "a" * 64

    def proven(self, form):
        return form[70:77] == "&proof=" and form[77:] == sign(CODE, "mac", identity, form[6:70])

    def do_POST(self):
        self.event()
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        if self.path == "/api/pair" and self.proven(body.decode()):
            nonce = body.decode()[6:70]
            self.response(200, {"paired": True, "deviceToken": "a" * 64, "deviceName": "TLS fixture",
                                "proof": sign(CODE, "phone", identity, nonce, "a" * 64)})
        elif self.path == "/api/unpair" and self.authorized():
            self.response(200, {"revoked": True})
        else:
            self.response(401, {"error": "Unauthorized"})

    def do_GET(self):
        self.event()
        if not self.authorized():
            self.response(401, {"error": "Unauthorized"})
        elif self.path.split("?", 1)[0] == "/api/info":
            self.response(200, {"deviceName": "TLS fixture", "totalSMS": 0, "lastMessageTimestamp": 0, "version": "2"})
        elif self.path.startswith("/api/sms"):
            self.send_response(302)
            self.send_header("Location", "/leak")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif self.path == "/ws":
            key = self.headers["Sec-WebSocket-Key"]
            accept = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
            self.send_response(101)
            self.send_header("Upgrade", "websocket")
            self.send_header("Connection", "Upgrade")
            self.send_header("Sec-WebSocket-Accept", accept)
            self.end_headers()
            payload = b"secure event"
            self.wfile.write(bytes([0x81, len(payload)]) + payload)
            self.wfile.flush()
            time.sleep(2)
            self.close_connection = True
        else:
            self.response(404, {})

server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
context.minimum_version = ssl.TLSVersion.TLSv1_2
context.set_ecdh_curve("prime256v1")
identity = hashlib.sha256((root / "cert.der").read_bytes()).hexdigest()
context.load_cert_chain(root / "cert.pem", root / "key.pem")
server.socket = context.wrap_socket(server.socket, server_side=True)
(root / "port").write_text(str(server.server_port))
server.serve_forever()
