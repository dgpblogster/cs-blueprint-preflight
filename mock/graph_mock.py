#!/usr/bin/env python3
"""A deliberately tiny stand-in for the one Microsoft Graph call preflight.ps1 makes.

It serves GET /v1.0/servicePrincipals(appId='<guid>') and returns one of the four
states the real directory can be in. It exists so the script's decision logic can
be exercised without a tenant, and so the README's output table is produced by
running the code rather than by describing it.

    python graph_mock.py --state signin_disabled --port 8777
"""
import argparse
import json
import pathlib
import re
import threading
from http.server import BaseHTTPRequestHandler, HTTPServer

FIXTURES = pathlib.Path(__file__).parent / "fixtures"
SP_PATH = re.compile(r"^/v1\.0/servicePrincipals\(appId='([^']+)'\)")


class Handler(BaseHTTPRequestHandler):
    state = "ok"

    def _send(self, code, payload):
        body = json.dumps(payload).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if self.path == "/health":
            return self._send(200, {"ok": True, "state": self.state})

        m = SP_PATH.match(self.path)
        if not m:
            return self._send(404, {"error": {"code": "ResourceNotFound"}})

        if self.state == "absent":
            # Graph's shape when the service principal does not exist in the tenant.
            return self._send(404, {"error": {
                "code": "Request_ResourceNotFound",
                "message": "Resource does not exist or one of its queried "
                           "reference-property objects are not present.",
            }})

        payload = json.loads((FIXTURES / f"{self.state}.json").read_text(encoding="utf-8"))
        payload["appId"] = m.group(1)
        return self._send(200, payload)

    def log_message(self, *args):
        pass  # keep the test output readable


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--state", required=True,
                    choices=["ok", "signin_disabled", "msft_disabled", "absent"])
    ap.add_argument("--port", type=int, default=8777)
    args = ap.parse_args()

    Handler.state = args.state
    srv = HTTPServer(("127.0.0.1", args.port), Handler)
    threading.Thread(target=srv.serve_forever, daemon=True).start()
    print(f"READY {args.state} {args.port}", flush=True)
    try:
        threading.Event().wait()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
