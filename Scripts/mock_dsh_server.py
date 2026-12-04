#!/usr/bin/env python3
"""纯 stdlib 的 dsh web 协议 mock，用于 dsh-duo 的端到端验证。

实现 dsh-go 实测 wire：
  GET  /?token=TEST        → 303 + Set-Cookie: dsh-auth-...=v1....
  POST /api/<ns>/<method>  → {"type":"server-response","result":{"ok":true,"value":...}}
  WS   /api/remote.mux     → open $events → ready；open session/follow → snapshot+event+chunk

只用于测试，不参与 App 编译。
"""
import base64
import hashlib
import http.server
import json
import socket
import struct
import threading
import uuid

PORT = 19765
TOKEN = "TESTTOKEN"

SESSIONS = [
    {"sessionId": "sess-aaa", "updatedAt": 1764800000000, "running": False,
     "blank": False, "agentAvailable": True, "origin": None,
     "projections": {"asOfSeq": 3, "kind": "sequenced",
                     "values": {"title": "整理 Q4 财报", "agentPreset": "default",
                                "todos": [{"text": "汇总 12 个文件"}]}}},
    {"sessionId": "sess-bbb", "updatedAt": 1764700000000, "running": False,
     "blank": False, "agentAvailable": False, "origin": None,
     "projections": {"asOfSeq": 1, "kind": "sequenced",
                     "values": {"title": "修复登录态竞态"}}},
]

COMPANION_SNAPSHOT = {
    "storeId": "store-test", "revision": 7, "memoryRevision": 1,
    "state": {"valence": 0.8, "energy": 0.6, "closeness": 0.42,
              "activity": "play", "thought": "测试伙伴"},
    "capabilities": {"memories": True, "automaticRecall": False},
}
COMPANION_MEMORIES = {
    "storeId": "store-test", "revision": 7,
    "memories": [
        {"id": "m1", "text": "用户喜欢咖啡", "kind": "preference",
         "keywords": ["咖啡"], "pinned": True},
    ],
}

def _json(handler, obj):
    handler.send_response(200)
    handler.send_header("Content-Type", "application/json")
    data = json.dumps(obj).encode()
    handler.send_header("Content-Length", str(len(data)))
    handler.end_headers()
    handler.wfile.write(data)

def ws_accept(key: str) -> str:
    return base64.b64encode(hashlib.sha1((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").encode()).digest()).decode()

def frame_send(conn, text: str):
    data = text.encode()
    header = bytearray([0x81])
    n = len(data)
    if n < 126:
        header.append(n)
    elif n < 65536:
        header.append(126); header += struct.pack("!H", n)
    else:
        header.append(127); header += struct.pack("!Q", n)
    conn.sendall(bytes(header) + data)

def frame_recv(conn):
    def exact(n):
        buf = b""
        while len(buf) < n:
            chunk = conn.recv(n - len(buf))
            if not chunk: return None
            buf += chunk
        return buf
    h = exact(2)
    if not h: return None
    b1, b2 = h[0], h[1]
    opcode = b1 & 0x0F
    masked = b2 & 0x80
    n = b2 & 0x7F
    if n == 126: n = struct.unpack("!H", exact(2))[0]
    elif n == 127: n = struct.unpack("!Q", exact(8))[0]
    mask = exact(4) if masked else None
    payload = exact(n)
    if payload is None: return None
    if mask:
        payload = bytes(b ^ mask[i % 4] for i, b in enumerate(payload))
    if opcode == 0x8: return None
    return payload.decode(errors="replace")

class Handler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass

    def do_GET(self):
        if self.path.startswith("/?token="):
            token = self.path.split("token=", 1)[1]
            if token != TOKEN:
                self.send_response(401); self.send_header("Content-Length", "0"); self.end_headers(); return
            self.send_response(303)
            self.send_header("Set-Cookie", f"dsh-auth-test=v1.payload.sig; Max-Age=2592000; Path=/; HttpOnly; SameSite=Strict")
            self.send_header("Location", "./")
            self.send_header("Content-Length", "0")
            self.end_headers()
        elif self.path == "/":
            self.send_response(200); self.send_header("Content-Length", "2"); self.end_headers(); self.wfile.write(b"ok")
        elif self.path == "/dsh-go/v1/companion":
            _json(self, COMPANION_SNAPSHOT)
        elif self.path == "/dsh-go/v1/companion/memories":
            _json(self, COMPANION_MEMORIES)
        else:
            self.send_response(404); self.send_header("Content-Length", "0"); self.end_headers()

    def do_POST(self):
        n = int(self.headers.get("Content-Length", 0))
        body = json.loads(self.rfile.read(n))
        if self.path == "/dsh-go/v1/companion/events":
            _json(self, {**COMPANION_SNAPSHOT, "revision": body.get("expectedRevision", 7) + 1,
                         "state": {**COMPANION_SNAPSHOT["state"], "activity": body.get("type", "idle")}})
            return
        if self.path == "/dsh-go/v1/companion/memories":
            _json(self, {"revision": body.get("expectedRevision", 7) + 1})
            return
        if self.path == "/dsh-go/v1/companion/memories/delete":
            _json(self, {"revision": body.get("expectedRevision", 7) + 1})
            return
        method = body.get("method", "")
        rpcid = body.get("rpcId", "")
        if method == "session/list":
            value = SESSIONS
        elif method == "session/prompt":
            value = {"accepted": True}
        elif method == "session/cancel":
            value = {"accepted": True}
        elif method == "$events/result":
            value = {"ok": True}
        elif method == "session/create":
            value = {"sessionId": "sess-new"}
        else:
            value = {}
        resp = {"type": "server-response", "rpcId": rpcid,
                "result": {"ok": True, "value": value}}
        data = json.dumps(resp).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_CONNECT(self):
        pass

class WSHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass

    def do_GET(self):
        if self.path != "/api/remote.mux":
            self.send_response(404); self.end_headers(); return
        key = self.headers.get("Sec-WebSocket-Key", "")
        self.send_response(101)
        self.send_header("Upgrade", "websocket")
        self.send_header("Connection", "Upgrade")
        self.send_header("Sec-WebSocket-Accept", ws_accept(key))
        self.end_headers()
        conn = self.connection
        client_id = "client-" + uuid.uuid4().hex[:8]
        while True:
            raw = frame_recv(conn)
            if raw is None: break
            try: msg = json.loads(raw)
            except: continue
            t = msg.get("type")
            if t == "open":
                endpoint = msg.get("endpoint", "")
                sid = msg.get("streamId", "")
                if endpoint == "$events":
                    frame_send(conn, json.dumps({"type": "item", "streamId": sid,
                        "value": {"type": "ready", "clientId": client_id,
                                  "host": {"home": "/Users/test"}}}))
                    # 推一个审批 waterfall，验证审批映射
                    frame_send(conn, json.dumps({"type": "item", "streamId": sid,
                        "value": {"type": "waterfall", "event": "approval/request",
                                  "eventId": "evt-1", "agentId": "sess-aaa",
                                  "request": {"toolName": "write_file", "reason": "写配置文件",
                                              "path": "/tmp/x.txt",
                                              "displayReason": {"zh": "写入 /tmp/x.txt", "en": "write file"}}}}))
                elif endpoint == "session/follow":
                    frame_send(conn, json.dumps({"type": "item", "streamId": sid,
                        "value": {"type": "snapshot", "sessionId": "sess-aaa", "cursor": 2,
                                  "records": [
                                      {"event": {"seq": 1, "time": 1764800000000, "type": "user/message",
                                                 "data": {"id": "m1", "role": "user",
                                                          "content": [{"type": "text", "text": "你好"}]}}},
                                      {"event": {"seq": 2, "time": 1764800001000, "type": "assistant/message",
                                                 "data": {"message": {"id": "m2", "role": "assistant",
                                                          "content": [{"type": "text", "text": "收到"}]}}}},
                                  ], "assistantStream": {"revision": 0}, "projections": {}}}))
                    frame_send(conn, json.dumps({"type": "item", "streamId": sid,
                        "value": {"type": "chunk", "attemptId": "att-1", "text": "流式片段", "revision": 1}}))
            elif t == "ping":
                frame_send(conn, json.dumps({"type": "pong"}))
        conn.close()

class ThreadingServer(http.server.ThreadingHTTPServer):
    daemon_threads = True
    allow_reuse_address = True

def serve_plain():
    ThreadingServer(("127.0.0.1", PORT), Handler).serve_forever()

def serve_ws():
    s = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    s.bind(("127.0.0.1", PORT))
    s.listen(16)
    while True:
        conn, _ = s.accept()
        threading.Thread(target=handle_conn, args=(conn,), daemon=True).start()

def handle_conn(conn):
    # 读请求头，判断是不是 WS upgrade
    data = b""
    while b"\r\n\r\n" not in data:
        chunk = conn.recv(4096)
        if not chunk: conn.close(); return
        data += chunk
    head, rest = data.split(b"\r\n\r\n", 1)
    lines = head.decode(errors="replace").split("\r\n")
    first = lines[0]
    headers = {}
    for l in lines[1:]:
        if ":" in l:
            k, v = l.split(":", 1); headers[k.strip()] = v.strip()
    if "Upgrade" in headers.get("Connection", "") and headers.get("Upgrade", "").lower() == "websocket":
        # 交给 WSHandler 的逻辑：直接在这里实现
        key = headers.get("Sec-WebSocket-Key", "")
        conn.sendall((f"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\n"
                      f"Connection: Upgrade\r\nSec-WebSocket-Accept: {ws_accept(key)}\r\n\r\n").encode())
        client_id = "client-" + uuid.uuid4().hex[:8]
        # frame_recv 需要 socket 对象；包一层
        class Sock:
            def __init__(self, c, buf): self.c=c; self.buf=bytearray(buf)
            def recv(self, n):
                if self.buf:
                    take = bytes(self.buf[:n]); del self.buf[:n]; return take
                return self.c.recv(n)
            def sendall(self, b): self.c.sendall(b)
        sock = Sock(conn, rest)
        while True:
            raw = frame_recv(sock)
            if raw is None: break
            try: msg = json.loads(raw)
            except: continue
            if msg.get("type") == "open":
                endpoint, sid = msg.get("endpoint", ""), msg.get("streamId", "")
                if endpoint == "$events":
                    ready = {"type": "ready", "clientId": client_id, "host": {"home": "/Users/test"}}
                    frame_send(sock, json.dumps({"type": "item", "streamId": sid, "value": ready}))
                    approval = {
                        "type": "waterfall", "event": "approval/request",
                        "eventId": "evt-1", "agentId": "sess-aaa",
                        "request": {"toolName": "write_file", "reason": "写配置文件",
                                    "path": "/tmp/x.txt",
                                    "displayReason": {"zh": "写入 /tmp/x.txt", "en": "write file"}},
                    }
                    frame_send(sock, json.dumps({"type": "item", "streamId": sid, "value": approval}))
                elif endpoint == "session/follow":
                    snapshot = {
                        "type": "snapshot", "sessionId": "sess-aaa",
                        "records": [
                            {"event": {"seq": 1, "time": 1764800000000, "type": "user/message",
                                       "data": {"id": "m1", "role": "user",
                                                "content": [{"type": "text", "text": "你好"}]}}},
                            {"event": {"seq": 2, "time": 1764800001000, "type": "assistant/message",
                                       "data": {"message": {"id": "m2", "role": "assistant",
                                                            "content": [{"type": "text", "text": "收到"}]}}}},
                            {"event": {"seq": 3, "time": 1764800002000, "type": "tool/call",
                                       "data": {"name": "write_file", "arguments": "{\"path\":\"/tmp/x.txt\"}"}}},
                        ],
                        "cursor": 3,
                        "assistantStream": {"revision": 0}, "projections": {},
                    }
                    frame_send(sock, json.dumps({"type": "item", "streamId": sid, "value": snapshot}))
                    chunk = {"type": "chunk", "attemptId": "att-1", "text": "流式片段", "revision": 1}
                    frame_send(sock, json.dumps({"type": "item", "streamId": sid, "value": chunk}))
        conn.close()
    else:
        # 普通 HTTP：简单响应
        path = first.split(" ")[1]
        if path.startswith("/?token="):
            token = path.split("token=",1)[1]
            if token != TOKEN:
                conn.sendall(b"HTTP/1.1 401 Unauthorized\r\nContent-Length: 0\r\n\r\n")
            else:
                conn.sendall((f"HTTP/1.1 303 See Other\r\nSet-Cookie: dsh-auth-test=v1.payload.sig; Max-Age=2592000; Path=/; HttpOnly\r\n"
                              f"Location: ./\r\nContent-Length: 0\r\n\r\n").encode())
        elif path.startswith("/dsh-go/v1/companion"):
            n = int(headers.get("Content-Length", 0))
            while len(rest) < n:
                rest += conn.recv(n - len(rest))
            body = json.loads(rest[:n].decode()) if n else {}
            if path == "/dsh-go/v1/companion":
                obj = COMPANION_SNAPSHOT
            elif path == "/dsh-go/v1/companion/memories" and first.startswith("GET"):
                obj = COMPANION_MEMORIES
            elif path == "/dsh-go/v1/companion/memories":
                obj = {"revision": body.get("expectedRevision", 7) + 1}
            elif path == "/dsh-go/v1/companion/events":
                obj = {**COMPANION_SNAPSHOT, "revision": body.get("expectedRevision", 7) + 1,
                       "state": {**COMPANION_SNAPSHOT["state"], "activity": body.get("type", "idle")}}
            elif path == "/dsh-go/v1/companion/memories/delete":
                obj = {"revision": body.get("expectedRevision", 7) + 1}
            else:
                obj = COMPANION_SNAPSHOT
            data = json.dumps(obj).encode()
            conn.sendall((f"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {len(data)}\r\nConnection: close\r\n\r\n").encode() + data)
        elif path.startswith("/api/"):
            n = int(headers.get("Content-Length", 0))
            # body 可能还没读完
            while len(rest) < n:
                rest += conn.recv(n - len(rest))
            body = json.loads(rest[:n].decode())
            method, rpcid = body.get("method",""), body.get("rpcId","")
            value = SESSIONS if method == "session/list" else {"accepted": True} if method in ("session/prompt","session/cancel") else {"sessionId":"sess-new"} if method=="session/create" else {"ok":True}
            data = json.dumps({"type":"server-response","rpcId":rpcid,"result":{"ok":True,"value":value}}).encode()
            conn.sendall((f"HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {len(data)}\r\nConnection: close\r\n\r\n").encode()+data)
        else:
            conn.sendall(b"HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nok")
        conn.close()

if __name__ == "__main__":
    print(f"mock dsh web on 127.0.0.1:{PORT}, token={TOKEN}", flush=True)
    serve_ws()
