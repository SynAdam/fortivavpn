"""A stand-in for the Fortiva backend, for router/test/e2e.sh.

It answers the calls the router's agent makes, hands out the one door the
test runs, and keeps every event the router sends in /tmp/events.jsonl and
every call for doors in /tmp/configs.jsonl so the test can read them, and
the device each config call names in /tmp/app_configs.jsonl. A
second location is sent by name only, as the backend does for places the
router may choose, and its door comes once the router picks it. Its answer
about Premium says it is on sale and keys are taken, so the router offers the
website. Standard library only, so it runs in a bare Python image.

    python3 fake_api.py PORT DOOR_LINK
"""

import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(sys.argv[1])
LINK = sys.argv[2]
EVENTS = "/tmp/events.jsonl"
REGISTERS = "/tmp/registers.jsonl"
CONFIGS = "/tmp/configs.jsonl"
APP_CONFIGS = "/tmp/app_configs.jsonl"

# The location known by name, and its door: the same one under another name.
FAR = {"server_id": 2, "country_code": "NL", "city": "Amsterdam", "label": "Fortiva NL Amsterdam"}
FAR_LINK = LINK.split("#")[0] + "#Fortiva%20NL%20Amsterdam"

# GET /devices/{id}/billing, as the backend answers a device without Premium
# while sales are on and keys are taken.
BILLING = {
    "enabled": True,
    "premium": {"active": False, "until": None},
    "plans": [],
    "rails": {"google_play": False, "crypto": False, "telegram": False, "codes": True, "play_restore": False},
    "networks": [],
    "move_limit": 3,
    "move_window_days": 30,
}

QUOTA = {
    "unlimited": False,
    "limit_bytes": 1 << 30,
    "used_bytes": 0,
    "remaining_bytes": 1 << 30,
    "blocked": False,
}


class Handler(BaseHTTPRequestHandler):
    def _body(self):
        n = int(self.headers.get("Content-Length") or 0)
        return json.loads(self.rfile.read(n) or b"{}") if n else {}

    def _send(self, obj, status=200):
        data = json.dumps(obj).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/api/v1/app/config":
            with open(APP_CONFIGS, "a") as f:
                f.write(json.dumps({"device_id": self.headers.get("X-Device-Id")}) + "\n")
            return self._send({"api_relays": []})
        if self.path.startswith("/api/v1/devices/") and self.path.endswith("/billing"):
            return self._send(BILLING)
        return self._send({"detail": "not found"}, 404)

    def do_POST(self):
        body = self._body()
        platform = self.headers.get("X-App-Platform")
        if platform != "router":
            return self._send({"detail": f"platform {platform}"}, 400)
        if self.path == "/api/v1/devices/register":
            with open(REGISTERS, "a") as f:
                f.write(json.dumps(body) + "\n")
            return self._send({"ok": True})
        if self.path == "/api/v1/configs/dedicated":
            with open(CONFIGS, "a") as f:
                f.write(json.dumps(body) + "\n")
            path = {
                "server_id": 1,
                "inbound_id": 1,
                "door": "tcp-none",
                "label": "Test server",
                "uri": LINK,
                "preferred": True,
            }
            answer = {"configs": [LINK], "paths": [path], "quota": QUOTA}
            if body.get("picked_server_id") == FAR["server_id"]:
                answer["paths"].append({**path, "server_id": FAR["server_id"], "uri": FAR_LINK, "preferred": False})
            elif body.get("picked_server_id"):
                answer["pick"] = "no"
            if body.get("offers") is True and len(answer["paths"]) == 1:
                answer["locations"] = [FAR]
            return self._send(answer)
        if self.path.endswith("/events"):
            with open(EVENTS, "a") as f:
                for e in body.get("events", []):
                    f.write(json.dumps({**e, "via_tunnel": body.get("via_tunnel")}) + "\n")
            return self._send({"accepted": len(body.get("events", []))})
        return self._send({"detail": "not found"}, 404)

    def log_message(self, fmt, *args):
        sys.stderr.write("api: " + (fmt % args) + "\n")


ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
