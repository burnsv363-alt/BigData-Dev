#!/usr/bin/env python3
"""Lightweight local web server and YARN REST proxy for Project 4 visualization console."""

import argparse
import json
import os
import posixpath
import urllib.error
import urllib.parse
import urllib.request
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

ROOT_DIR = os.path.dirname(os.path.abspath(__file__))
DATA_JSON = os.path.join(ROOT_DIR, "data", "metrics-export.json")
ALLOWED_MASTERS = {"192.168.73.129", "master", "127.0.0.1", "localhost"}


_DIRECT_OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))


def fetch_json(url, timeout=2.5):
    req = urllib.request.Request(url, headers={"Accept": "application/json"})
    with _DIRECT_OPENER.open(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


class DashboardHandler(SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def translate_path(self, path):
        clean_path = urllib.parse.urlsplit(path).path
        clean_path = posixpath.normpath(urllib.parse.unquote(clean_path))
        parts = [p for p in clean_path.split("/") if p and p not in (".", "..")]
        full = ROOT_DIR
        for part in parts:
            full = os.path.join(full, part)
        return full

    def send_json(self, code, payload):
        body = json.dumps(payload, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        parsed = urllib.parse.urlsplit(self.path)
        if parsed.path == "/api/health":
            self.send_json(200, {"ok": True})
            return

        if parsed.path == "/api/data":
            if not os.path.isfile(DATA_JSON):
                self.send_json(404, {"error": "metrics-export.json not found"})
                return
            with open(DATA_JSON, "r", encoding="utf-8") as f:
                self.send_json(200, json.load(f))
            return

        if parsed.path == "/api/live/yarn":
            qs = urllib.parse.parse_qs(parsed.query)
            master = qs.get("master", [self.server.default_master])[0].strip()
            if master not in ALLOWED_MASTERS:
                self.send_json(400, {"online": False, "error": f"Unsupported master host: {master}"})
                return
            base_rm = f"http://{master}:8088/ws/v1/cluster"
            base_hs = f"http://{master}:19888/ws/v1/history"
            result = {"online": False, "master": master}
            try:
                metrics = fetch_json(f"{base_rm}/metrics")
                nodes = fetch_json(f"{base_rm}/nodes")
                scheduler = fetch_json(f"{base_rm}/scheduler")
                apps = fetch_json(f"{base_rm}/apps?limit=30")
                history_online = False
                try:
                    fetch_json(f"{base_hs}/info", timeout=1.5)
                    history_online = True
                except Exception:
                    history_online = False
                result.update({
                    "online": True,
                    "history_online": history_online,
                    "metrics": metrics.get("clusterMetrics", {}),
                    "nodes": nodes.get("nodes", {}).get("node", []),
                    "scheduler": scheduler.get("scheduler", {}).get("schedulerInfo", {}),
                    "apps": apps.get("apps", {}).get("app", []) if apps.get("apps") else [],
                })
                self.send_json(200, result)
            except (urllib.error.URLError, TimeoutError, OSError) as exc:
                result["error"] = str(exc)
                self.send_json(200, result)
            return

        if parsed.path == "/":
            self.path = "/index.html"
        super().do_GET()

    def log_message(self, format, *args):
        return


def main():
    parser = argparse.ArgumentParser(description="Serve Project 4 Visualization Console")
    parser.add_argument("--host", default="127.0.0.1", help="Bind host (default 127.0.0.1)")
    parser.add_argument("--port", type=int, default=8765, help="Bind port (default 8765)")
    parser.add_argument("--master", default="192.168.73.129", help="Default YARN ResourceManager host")
    args = parser.parse_args()
    ALLOWED_MASTERS.add(args.master)

    httpd = ThreadingHTTPServer((args.host, args.port), DashboardHandler)
    httpd.default_master = args.master
    print(f"Project 4 Console running at http://{args.host}:{args.port}/ (master={args.master})")
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()


if __name__ == "__main__":
    main()
