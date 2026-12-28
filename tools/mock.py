#!/usr/bin/env python3
"""Argus 后端的替身：把 Tests/mock 里的假数据按此刻的时间端出来，给界面测试与截图用。只听本机。"""
import json, pathlib, sys, time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

HERE = pathlib.Path(__file__).resolve().parent.parent / "Tests" / "mock"
FILES = {p.stem: json.loads(p.read_text()) for p in HERE.glob("*.json")}
TAKEN = FILES["snapshot"]["now"]
BELL = {"on": False}
ALIAS = {}
PASSWORD, EDIT = "Correct-Horse-9", "demo-edit"
ACCOUNT = {"id": "1", "given_name": "明", "middle_name": "", "family_name": "林", "avatar": "", "birthday_year": 1990, "birthday_month": 5, "birthday_day": 4,
           "notification_email": "", "locate": "NZ", "language": "zh", "create_time": "2026-01-01T00:00:00Z", "last_login_time": ""}
TOKENS = [{"id": "11", "value": "", "name": "Argus · tokyo", "date": {"year": 2026, "month": 12, "day": 27}},
          {"id": "12", "value": "", "name": "9F3A1", "date": {"year": 2026, "month": 12, "day": 20}}]
PASSKEYS = [{"id": "QUJD", "name": "Safari", "date": {"year": 2026, "month": 9, "day": 2}, "isEnabled": True}]


# 事件多到要翻页：把录下的那几件按天往前抄
PAST = [{**x, "id": 1000 - n * 10 - i, "opened_at": x["opened_at"] - n * 86400, "closed_at": x["closed_at"] - n * 86400}
        for n in range(8) for i, x in enumerate(FILES["incidents"]["past"])]


def fresh(x):
    """所有时刻一起挪到现在：假数据里只有时刻落在录制前后几个月之内。"""
    if isinstance(x, dict):
        return {k: fresh(v) for k, v in x.items()}
    if isinstance(x, list):
        return [fresh(v) for v in x]
    if isinstance(x, (int, float)) and not isinstance(x, bool) and abs(x - TAKEN) < 90 * 86400:
        return x + int(time.time()) - TAKEN
    return x


def named(x):
    """有别名的，名字换成别名；原名留在 original。"""
    if isinstance(x, list):
        return [named(v) for v in x]
    if not isinstance(x, dict):
        return x
    x = {k: named(v) for k, v in x.items()}
    if "original" in x:
        kind = "" if isinstance(x["id"], str) else "server:" if "region" in x else "service:"
        x["name"] = ALIAS.get(f"{kind}{x['id']}") or x["original"]
    return x


class Mock(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *_):
        pass

    def say(self, data, status=200):
        self.bare({"code": status, "data": named(data)}, status)

    def bare(self, data, status=200):
        body = json.dumps(data).encode()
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
            self.wfile.write(f"data: {json.dumps(named(fresh(FILES['snapshot'])))}\n\n".encode())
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
            case ["session" | "snapshot" | "traffic" | "alerts" as name]:
                self.say(fresh(FILES[name]))
            case ["incidents"]:
                page, size = int(q.get("page", 1)), int(q.get("size", 50))
                self.say(fresh({"open": FILES["incidents"]["open"], "past": PAST[(page - 1) * size:page * size], "more": page * size < len(PAST), "total": len(PAST)}))
            case ["phones"]:
                self.say({"phones": [{"id": 1, "name": "iPhone", "model": "iPhone18,1", "created_at": 0, "seen_at": 0, "bell": BELL["on"], "here": True}]})
            case ["services", "uptime"]:
                self.say(FILES["uptime"])
            case ["services", "latency"]:
                self.say(fresh(FILES["latency"]))
            case ["servers", _, "history"]:
                self.say(fresh(FILES["history-" + q["range"]]))
            case ["incidents", id]:
                all = FILES["incidents"]["open"] + PAST
                self.say(fresh(next(x for x in all if x["id"] == int(id))))
            case ["traffic", "origins"]:
                self.say(fresh(FILES["origins"]))
            case ["traffic", "node"]:
                self.say(fresh(FILES["node"]))
            case ["traffic", "edge"]:
                at = {n["id"]: n for n in flow["nodes"]}
                edge = next(e for e in flow["edges"] if (e["from"], e["to"]) == (q["from"], q["to"]))
                self.say(fresh({"at": TAKEN, "from": at[q["from"]], "to": at[q["to"]], "edge": edge, "curve": FILES["node"]["curve"]}))
            case _:
                self.say(None, 404)

    def account(self, path, body):
        """Apollo 那一边：登录换码、账户资料。"""
        if path == "account/app/login":
            if body.get("password") == "slow-down":
                return self.say(None, 429)
            if body.get("password") != PASSWORD:
                return self.say(None, 401)
            return self.say({"token": "demo-account"})
        if path.startswith("passkeys/login/"):
            if path.endswith("start"):
                return self.say({"options_json": json.dumps({"publicKey": {"challenge": "AAAA", "rpId": "example.com"}}), "session_id": "s"})
            key = json.loads(body["assertion"])
            return self.say({"token": "demo-account"}) if any(p["id"] == key["id"] for p in PASSKEYS) else self.say(None, 401)
        if self.headers.get("Authorization") != "Bearer demo-account":
            return self.say(None, 401)
        match path.rsplit("/", 1)[-1]:
            case "GetUserInfo":
                return self.say(ACCOUNT)
            case "GetUserSecurityInfo":
                return self.say({"contacts": [{"id": "1", "value": "demo@example.com", "type": 1, "phoneRegion": "", "primary": True}],
                                 "passwordUpdatedDate": {"year": 2026, "month": 10, "day": 3}, "accountSecurityTokenNum": len(TOKENS), "passkeysNum": len(PASSKEYS),
                                 "thirdPartyAccounts": {"github": True, "google": False}})
            case "authorize":
                return self.bare({"code": "demo-code"})
            case "start":
                return self.say({"options_json": json.dumps({"publicKey": {"challenge": "AAAA", "rp": {"id": "example.com"}, "user": {"id": "AAAAAAAAAAAAAAAAAAAAAQ"}}}), "session_id": "s"})
            case "finish":
                PASSKEYS.insert(0, {"id": json.loads(body["credential"])["id"], "name": body["name"], "date": {"year": 2026, "month": 12, "day": 28}, "isEnabled": True})
            case "GetTenPasskeys":
                return self.say({"passkeys": PASSKEYS if body["page"] == 1 else []})
            case "RemovePasskey":
                PASSKEYS[:] = [p for p in PASSKEYS if p["id"] != body["id"]]
            case "UpdateName":
                ACCOUNT.update(body)
            case "UpdateBirthday":
                ACCOUNT.update({f"birthday_{k}": v for k, v in body.items()})
            case "GetTenSubsystemTokens":
                return self.say({"tokens": TOKENS if body["page"] == 1 else []})
            case "RemoveSubsystemToken":
                TOKENS[:] = [t for t in TOKENS if t["id"] != body["id"]]
            case "ChangePassword":
                if body["current_password"] != PASSWORD:
                    return self.say(None, 401)
                return self.say({"ok": True, "token": "demo-account"})
        self.say({"ok": True})

    def write(self, parts, body):
        """改服务器、服务、规则、渠道：改的是内存里的假数据，下一帧就看得见。"""
        lists = {"servers": FILES["snapshot"]["servers"], "services": FILES["snapshot"]["services"],
                 "rules": FILES["alerts"]["rules"], "channels": FILES["alerts"]["channels"]}
        match parts:
            case ["alias"]:
                ALIAS[body["thing"]] = body["alias"].strip()
            case ["ssh", "look"]:
                return self.say({"failed": "unreachable"} if body["host"] == "192.0.2.1" else {"fingerprint": "SHA256:uTf0Y3Jm8yq2kQz7bB1vE5nXoW9sLcD4hRaGpK6iM2w"})
            case ["ssh", "install"]:
                return self.say({"id": 9, "name": body["name"] or "new-server"} if body["password"] != "nope" else {"failed": "login", "output": ""})
            case ["channels", _, "test"]:
                return self.say({"ok": True, "error": None})
            case ["servers", id, "key"]:
                return self.say({"id": int(id), "key": "0" * 64})
            case [name] if name in lists:
                new = max([x["id"] for x in lists[name]], default=0) + 1
                blank = {"health": "waiting", "eyes": [], "latency_ms": None, "cert_days": None} if name == "services" else {}
                lists[name].append({**body, "id": new, "original": body.get("name", ""), **blank} if name != "rules" else {**body, "id": new})
                return self.say({"id": new, "key": "0" * 64})
            case [name, id] if name in lists:
                at = next((x for x in lists[name] if x["id"] == int(id)), None)
                if at is None:
                    return self.say(None, 404)
                if self.command == "DELETE":
                    lists[name].remove(at)
                else:
                    at.update(body)
                    if "original" in at:
                        at["original"] = body["name"]
            case _:
                return self.say(None, 404)
        self.say({"ok": True})

    def change(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        body = json.loads(raw or b"{}")
        path = urlparse(self.path).path.removeprefix("/api/v1/").removeprefix("/")
        if path.startswith(("sso/", "account/", "passkeys/")):
            return self.account(path, body)
        if path in ("phone/sign-in", "phone/claim"):
            return self.say({"id": 1, "token": "demo", "edit": EDIT, "person": FILES["session"]})
        if not path.startswith(("phone", "phones")):
            # 网页带的是 CSRF，手机带的是改动钥匙
            if EDIT != self.headers.get("X-Argus-Edit") and not self.headers.get("X-Csrf-Token"):
                return self.say(None, 403)
            return self.write(path.split("/"), body)
        if "bark" in body:
            if body["bark"] and not body["bark"].startswith("https://"):
                return self.say(None, 400)
            BELL["on"] = bool(body["bark"])
        self.say({"ok": True, "error": None, "bark": ""})

    do_PUT = do_POST = do_DELETE = change


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1]) if len(sys.argv) > 1 else 21790), Mock).serve_forever()
