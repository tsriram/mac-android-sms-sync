"""Loopback-only fake phone for the Mac sync coordinator. Holds generated messages, never real ones.

Serves the phone's HTTPS/WSS protocol on one port and a plain test-control endpoint on another.
"""
import base64
import bisect
import hashlib
import hmac
import http.server
import json
from pathlib import Path
import socket
import socketserver
import ssl
import struct
import sys
import threading
import time
from urllib.parse import parse_qs, unquote, urlsplit

root = Path(sys.argv[1])
TOKEN = "a" * 64
lock = threading.RLock()
messages = {}
state = {"revision": 0, "delay": 0.0, "codesDelayed": False, "region": None, "macName": None, "senders": 0,
         "code": None, "impostor": False, "revoked": False, "approvingCodes": False}
requests = []
sockets = set()
phone = None
identity = None


def sign(code, *parts):
    """The same proof the phone and Mac compute; see PairingOffer in either app."""
    return hmac.new(code.encode(), ("SMSync pairing 2\n" + "\n".join(parts)).encode(), hashlib.sha256).hexdigest()


def digest():
    """Fingerprint of the whole history, computed the same way by the Mac test."""
    with lock:
        lines = [f"{i}|{m['address']}|{m['body']}" for i, m in sorted(messages.items())]
    return hashlib.sha256("\n".join(lines).encode()).hexdigest()


def row(i):
    if state["senders"]:
        return {"id": i, "address": f"+1555{i * 7919 % state['senders']:07d}", "body": f"message {i} " + "text " * (i % 40),
                "date": 1_600_000_000_000 + i // 3 * 1000, "type": 2 if i % 5 == 0 else 1, "read": True}
    return {"id": i, "address": f"+1555{i % 7:07d}", "body": f"message {i}", "date": 1_700_000_000_000 + i * 1000,
            "type": 1, "read": True}


def keyed(i):
    """Once a country is set, every number belongs to one conversation."""
    return messages[i] | ({"key": "+15550000000"} if state["region"] else {})


class Phone(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_args):
        pass

    def reply(self, status, body):
        data = json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Connection", "close")
        self.end_headers()
        self.wfile.write(data)
        self.close_connection = True

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", "0")))
        requests.append(self.path)
        if self.path == "/api/pair":
            form = {k: v[0] for k, v in parse_qs(body.decode()).items()}
            if state["impostor"]:  # Claims success without knowing the code.
                return self.reply(200, {"paired": True, "deviceToken": TOKEN, "proof": "0" * 64, "deviceName": "Impostor"})
            if not state["code"] or form["proof"] != sign(state["code"], "mac", identity, form["nonce"]):
                return self.reply(401, {"paired": False})
            state["macName"] = unquote(self.headers.get("X-SMSync-Mac-Name", ""))
            state["revoked"] = False
            self.reply(200, {"paired": True, "deviceToken": TOKEN, "deviceName": "Fake phone",
                             "proof": sign(state["code"], "phone", identity, form["nonce"], TOKEN)})
        elif self.path == "/api/unpair" and self.authorized():
            self.reply(200, {"revoked": True})
        else:
            self.reply(401, {"error": "Unauthorized"})

    def authorized(self):
        return not state["revoked"] and self.headers.get("Authorization") == "Bearer " + TOKEN

    def do_GET(self):
        parts = urlsplit(self.path)
        query = {k: int(v[0]) for k, v in parse_qs(parts.query).items()}
        requests.append(self.path)
        if not self.authorized():
            return self.reply(401, {"error": "Unauthorized"})
        if parts.path == "/ws":
            return self.live()
        with lock:
            if parts.path == "/api/info":
                info = {"deviceName": "Fake phone", "version": "2.0", "syncProtocol": 2, "recentPreview": True,
                        "historyRevision": f"fake:{state['revision']}", "codesDelayed": state["codesDelayed"]}
                if state["approvingCodes"]:
                    info["approvingCodes"] = True
                if state["region"]:
                    info["numberRegion"] = state["region"]
                if not query.get("light"):
                    info.update(totalSMS=len(messages), lastMessageTimestamp=0)
                return self.reply(200, info)
            if parts.path == "/api/contacts":
                return self.reply(200, {"contacts": [], "total": 0})
            ids = sorted(messages)
            if parts.path == "/api/recent":
                ids = ids[-200:]
                upper = ids[-1] if ids else 0
                return self.reply(200, {"protocol": 2, "after": 0, "upper": upper, "next": upper, "hasMore": False,
                                        "messages": [keyed(i) for i in ids]})
            if parts.path == "/api/sync":
                after = query["after"]
                upper = query.get("upper", ids[-1] if ids else 0)
                found = ids[bisect.bisect_right(ids, after):bisect.bisect_right(ids, upper)]
                page = found[:200]
                more = len(found) > 200
                body = {"protocol": 2, "after": after, "upper": upper, "next": page[-1] if more else upper,
                        "hasMore": more, "messages": [keyed(i) for i in page]}
                delay = state["delay"]
            else:
                return self.reply(404, {})
        time.sleep(delay)
        self.reply(200, body)

    def live(self):
        key = self.headers["Sec-WebSocket-Key"]
        accept = base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()
        self.send_response(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", accept)
        self.end_headers()
        self.wfile.flush()
        self.close_connection = True
        sockets.add(self)
        try:
            while True:
                head = self.rfile.read(2)
                if len(head) < 2:
                    return
                size = head[1] & 0x7F
                if size == 126:
                    size = struct.unpack(">H", self.rfile.read(2))[0]
                mask = self.rfile.read(4)
                data = bytes(b ^ mask[n % 4] for n, b in enumerate(self.rfile.read(size)))
                if head[0] & 0x0F == 9:
                    self.frame(0x8A, data)
                elif head[0] & 0x0F == 8:
                    return
        except (OSError, ValueError):
            pass
        finally:
            sockets.discard(self)

    def frame(self, kind, data):
        self.wfile.write(bytes([kind, len(data)]) + data)
        self.wfile.flush()


class Server(http.server.ThreadingHTTPServer):
    daemon_threads = True

    def server_bind(self):
        # The standard version also looks up this machine's name, which can take many seconds.
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]

    def handle_error(self, *_args):
        pass  # Dropped connections are part of the scenarios.


def start(port=0, name="phone"):
    global phone, identity
    server = Server(("127.0.0.1", port), Phone)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_2
    context.set_ecdh_curve("prime256v1")
    context.load_cert_chain(root / f"{name}.pem", root / f"{name}.key")
    pem = (root / f"{name}.pem").read_text()
    identity = hashlib.sha256(ssl.PEM_cert_to_DER_cert(pem)).hexdigest()
    server.socket = context.wrap_socket(server.socket, server_side=True)
    phone = server
    threading.Thread(target=server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True).start()
    return server.server_port


def stop():
    phone.shutdown()
    phone.server_close()
    for client in list(sockets):
        try:
            socket.socket.shutdown(client.connection, socket.SHUT_RDWR)
        except OSError:
            pass


class Control(http.server.BaseHTTPRequestHandler):
    def log_message(self, *_args):
        pass

    def do_POST(self):
        command = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        with lock:
            state["senders"] = command.get("senders", state["senders"])
            for i in range(1, command.get("fill", 0) + 1):
                messages[i] = row(i)
            for i in command.get("edit", []):
                messages[i] = messages[i] | {"body": f"edited {i}"}
            for i in command.get("add", []):
                messages[i] = row(i)
            for i in command.get("remove", []):
                messages.pop(i, None)
            if command.get("clear"):
                messages.clear()
            for key in ("delay", "codesDelayed", "region", "code", "impostor", "revoked", "approvingCodes"):
                if key in command:
                    state[key] = command[key]
            if command.get("changed"):
                state["revision"] += 1
        if command.get("stop"):
            stop()
        if "start" in command:
            start(main_port, command["start"])
        if command.get("hint"):
            for client in list(sockets):
                client.frame(0x81, b'{"event":"sync_required"}')
        seen = list(requests)
        if command.get("forget"):
            requests.clear()
        data = json.dumps({"requests": seen, "live": len(sockets), "macName": state["macName"],
                           "digest": digest() if command.get("digest") else ""}).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


main_port = start()
control = Server(("127.0.0.1", 0), Control)
(root / "ports.tmp").write_text(f"{main_port} {control.server_port}\n")
(root / "ports.tmp").rename(root / "ports")
control.serve_forever()
