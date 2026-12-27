#!/usr/bin/env python3
"""Argus 后端的替身：把 Tests/mock 里的假数据按此刻的时间端出来，给界面测试与截图用。只听本机。"""
import json, pathlib, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

HERE = pathlib.Path(__file__).resolve().parent.parent / "Tests" / "mock"
FILES = {p.stem: json.loads(p.read_text()) for p in HERE.glob("*.json")}
TAKEN = FILES["snapshot"]["now"]
BELL = {"on": False}


def fresh(x):
    """所有时刻一起挪到现在：假数据里只有时刻落在录制前后几个月之内。"""
    if isinstance(x, dict):
        return {k: fresh(v) for k, v in x.items()}
    if isinstance(x, list):
        return [fresh(v) for v in x]
    if isinstance(x, (int, float)) and not isinstance(x, bool) and abs(x - TAKEN) < 90 * 86400:
        return x + int(time.time()) - TAKEN
    return x


class Mock(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def say(self, data, status=200):
        body = json.dumps({"code": status, "data": data}).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def live(self):
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Connection", "close")
        self.end_headers()
        while True:
            self.wfile.write(f"data: {json.dumps(fresh(FILES['snapshot']))}\n\n".encode())
            self.wfile.flush()
            time.sleep(2)

    def do_GET(self):
        url = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(url.query).items()}
        path = url.path.removeprefix("/api/v1/")
        if self.headers.get("Authorization") != "Bearer demo":
            return self.say(None, 401)
        flow = FILES["traffic"]
        match path.split("/"):
            case ["live"]:
                try:
                    self.live()
                except OSError:
                    self.close_connection = True
            case ["session" | "snapshot" | "incidents" | "traffic" as name]:
                self.say(fresh(FILES[name]))
            case ["phones"]:
                self.say({"phones": [{"id": 1, "name": "iPhone", "model": "iPhone18,1", "created_at": 0, "seen_at": 0, "bell": BELL["on"], "here": True}]})
            case ["services", "uptime"]:
                self.say(FILES["uptime"])
            case ["services", "latency"]:
                self.say(fresh(FILES["latency"]))
            case ["servers", _, "history"]:
                self.say(fresh(FILES["history-" + q["range"]]))
            case ["incidents", id]:
                all = FILES["incidents"]["open"] + FILES["incidents"]["past"]
                self.say(fresh(next(x for x in all if x["id"] == int(id))))
            case ["traffic", "node"]:
                self.say(fresh(FILES["node"]))
            case ["traffic", "edge"]:
                at = {n["id"]: n for n in flow["nodes"]}
                edge = next(e for e in flow["edges"] if (e["from"], e["to"]) == (q["from"], q["to"]))
                self.say(fresh({"at": TAKEN, "from": at[q["from"]], "to": at[q["to"]], "edge": edge, "curve": FILES["node"]["curve"]}))
            case _:
                self.say(None, 404)

    def change(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        body = json.loads(raw or b"{}")
        if "bark" in body:
            if body["bark"] and not body["bark"].startswith("https://"):
                return self.say(None, 400)
            BELL["on"] = bool(body["bark"])
        self.say({"ok": True, "error": None, "bark": ""})

    do_PUT = do_POST = do_DELETE = change


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 21790), Mock).serve_forever()
