#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# HP6ELA IAX2 lab (phase G): local mock of the AllStarLink App Authentication API, written from ASL002
# (asl-standards 34be0335). Loopback only; lab credentials only. It never contacts api.allstarlink.org.
#   POST /v1/appauth/request  {"username","password","client-id","request-id"?} -> {"status","auth-token","request-id"?}
#   GET  /v1/appauth/validate?t=TOKEN&u=CALLSIGN                             -> "OHYES<CALL>" | "" | "?"
# One-time tokens (GETDEL semantics), at most 3 live per username+client-id, 1 request/s per client-id (HTTP 429).
#   mock_asl_api.py <port> <callsign> <password-env-var> <log>
import hashlib, json, os, re, secrets, sys, threading, time, uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

PORT, CALL, PWVAR, LOG = int(sys.argv[1]), sys.argv[2].upper(), sys.argv[3], sys.argv[4]
PASSWORD = os.environ.get(PWVAR, "")
lock = threading.Lock()
tokens = {}          # sha256 hex -> (username, client-id)
live = {}            # (username, client-id) -> [token]
last_req = {}        # client-id -> monotonic time
UUID4 = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$")


def log(line):
    with open(LOG, "a") as f:
        f.write(time.strftime("%H:%M:%S ") + line + "\n")


class H(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def reply(self, code, body, ctype):
        b = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(b)))
        self.end_headers()
        self.wfile.write(b)

    def do_POST(self):
        if urlparse(self.path).path != "/v1/appauth/request":
            return self.reply(404, "", "text/plain")
        try:
            req = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))))
        except Exception:
            return self.reply(400, "", "text/plain")
        if not isinstance(req, dict):
            return self.reply(400, "", "text/plain")
        rid = req.get("request-id")
        out = {"status": False, "auth-token": None}
        if isinstance(rid, str) and len(rid) <= 64:
            out["request-id"] = rid
        u, p, cid = req.get("username"), req.get("password"), req.get("client-id")
        ok_types = all(isinstance(x, str) and 0 < len(x) <= 64 for x in (u, p, cid))
        if not ok_types or not UUID4.match(cid or "") or ("request-id" in req and "request-id" not in out):
            log("request malformed")
            return self.reply(200, json.dumps(out), "application/json")
        with lock:
            now = time.monotonic()
            if now - last_req.get(cid, -10) < 1.0:
                last_req[cid] = now
                log("request rate-limited")
                return self.reply(429, json.dumps(out), "application/json")
            last_req[cid] = now
            if u.upper() != CALL or not secrets.compare_digest(p, PASSWORD):
                log("request denied")
                return self.reply(200, json.dumps(out), "application/json")
            tok = hashlib.sha256(secrets.token_bytes(32)).hexdigest()
            key = (CALL, cid)
            tokens[tok] = key
            lst = live.setdefault(key, [])
            lst.append(tok)
            while len(lst) > 3:
                tokens.pop(lst.pop(0), None)
        out.update({"status": True, "auth-token": tok})
        log("request ok (token issued)")
        return self.reply(200, json.dumps(out), "application/json")

    def do_GET(self):
        url = urlparse(self.path)
        if url.path != "/v1/appauth/validate":
            return self.reply(404, "", "text/plain")
        q = parse_qs(url.query, keep_blank_values=True)
        t, u = q.get("t", [None])[0], q.get("u", [None])[0]
        if t is None or u is None or u == "":
            log("validate ?")
            return self.reply(200, "?", "text/plain")
        with lock:
            key = tokens.pop(t, None)          # GETDEL: consumed whatever the callsign
            if key:
                lst = live.get(key, [])
                if t in lst:
                    lst.remove(t)
        if key and key[0] == u.upper():
            log("validate OHYES")
            return self.reply(200, "OHYES" + key[0], "text/plain")
        log("validate empty")
        return self.reply(200, "", "text/plain")


ThreadingHTTPServer(("127.0.0.1", PORT), H).serve_forever()
