#!/usr/bin/env python3
"""CeleauCloud wake service (Raspberry Pi).

GET  /status       -> {"nas": "up"|"down"}
POST /wake         -> 202 {"sent": true} | 429
POST /sync         -> 202 {"started": true} | 409 running | 429 too soon | 503 NAS down
                      | 501 sync not configured
GET  /sync/status  -> {"state": "idle|running|done|failed", "started": ISO|null,
                       "finished": ISO|null, "exit_code": int|null, "detail": str|null}

Every request needs the header: Authorization: Bearer <WAKE_TOKEN>
"""
import hmac
import json
import os
import shlex
import socket
import subprocess
import threading
import time
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TOKEN = os.environ["WAKE_TOKEN"]
NAS_MAC = os.environ["NAS_MAC"]
NAS_IP = os.environ["NAS_IP"]
NAS_PORT = int(os.environ.get("NAS_PORT", "8080"))
BROADCAST = os.environ.get("BROADCAST", "255.255.255.255")
BIND_IP = os.environ["BIND_IP"]
PORT = int(os.environ.get("PORT", "8787"))

# Command that runs the SnapRAID sync on the NAS, e.g.
# ssh -i /home/example/.ssh/id_ed25519 -o BatchMode=yes -o ConnectTimeout=10 \
#     example@192.0.2.10 sudo -n snapraid -c /etc/snapraid/array1.conf sync
SYNC_CMD = os.environ.get("SYNC_CMD", "").strip()
SYNC_MIN_INTERVAL = int(os.environ.get("SYNC_MIN_INTERVAL", "60"))  # seconds
SYNC_TIMEOUT = int(os.environ.get("SYNC_TIMEOUT", str(6 * 3600)))   # seconds

last_wake = 0.0
last_sync_request = 0.0
sync_lock = threading.Lock()
sync_state = {
    "state": "idle",
    "started": None,
    "finished": None,
    "exit_code": None,
    "detail": None,
}


def now_iso():
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


def nas_up():
    try:
        with socket.create_connection((NAS_IP, NAS_PORT), timeout=1.5):
            return True
    except OSError:
        return False


def send_wol():
    mac = bytes.fromhex(NAS_MAC.replace(":", "").replace("-", ""))
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
        s.sendto(b"\xff" * 6 + mac * 16, (BROADCAST, 9))


def run_sync():
    """Runs SYNC_CMD in the background and records the result."""
    detail = None
    code = None
    try:
        result = subprocess.run(
            shlex.split(SYNC_CMD),
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            timeout=SYNC_TIMEOUT,
        )
        code = result.returncode
        # Last lines only, enough to understand a failure.
        lines = [l for l in (result.stdout or "").splitlines() if l.strip()]
        detail = "\n".join(lines[-15:]) or None
    except subprocess.TimeoutExpired:
        detail = "Sync stopped: it took longer than %d s." % SYNC_TIMEOUT
    except Exception as e:  # missing ssh, bad command...
        detail = "Sync could not start: %s" % e
    with sync_lock:
        sync_state["state"] = "done" if code == 0 else "failed"
        sync_state["finished"] = now_iso()
        sync_state["exit_code"] = code
        sync_state["detail"] = detail


class Handler(BaseHTTPRequestHandler):
    def _auth(self):
        header = self.headers.get("Authorization", "")
        return hmac.compare_digest(header, "Bearer " + TOKEN)

    def _send(self, code, payload):
        body = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path not in ("/status", "/sync/status"):
            return self._send(404, {"error": "not_found"})
        if not self._auth():
            return self._send(401, {"error": "unauthorized"})
        if self.path == "/status":
            return self._send(200, {"nas": "up" if nas_up() else "down"})
        with sync_lock:
            return self._send(200, dict(sync_state))

    def do_POST(self):
        global last_wake, last_sync_request
        if self.path not in ("/wake", "/sync"):
            return self._send(404, {"error": "not_found"})
        if not self._auth():
            return self._send(401, {"error": "unauthorized"})

        if self.path == "/wake":
            if time.time() - last_wake < 30:
                return self._send(429, {"error": "too_many_requests"})
            last_wake = time.time()
            send_wol()
            return self._send(202, {"sent": True})

        # /sync
        if not SYNC_CMD:
            return self._send(501, {"error": "sync_not_configured"})
        with sync_lock:
            if sync_state["state"] == "running":
                return self._send(409, {"error": "already_running"})
            if time.time() - last_sync_request < SYNC_MIN_INTERVAL:
                return self._send(429, {"error": "too_many_requests"})
            if not nas_up():
                return self._send(503, {"error": "nas_down"})
            last_sync_request = time.time()
            sync_state.update(
                state="running",
                started=now_iso(),
                finished=None,
                exit_code=None,
                detail=None,
            )
        threading.Thread(target=run_sync, daemon=True).start()
        return self._send(202, {"started": True})

    def log_message(self, *args):
        pass


ThreadingHTTPServer((BIND_IP, PORT), Handler).serve_forever()
