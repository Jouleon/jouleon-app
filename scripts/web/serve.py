#!/usr/bin/env python3
"""Serves the web demo build (app/build/web) on http://127.0.0.1:8080 with the COOP/COEP
headers that the threaded WebAssembly core needs (GitHub Pages gets them from
coi-serviceworker.js instead). For local testing only.

    python3 scripts/web/serve.py [--port 8080] [--dir app/build/web] [--no-isolation-headers]

--no-isolation-headers serves like GitHub Pages (no COOP/COEP); coi-serviceworker.js then makes
the page cross-origin isolated.
"""
import argparse
import functools
import http.server
import pathlib


class Handler(http.server.SimpleHTTPRequestHandler):
    isolation_headers = True

    extensions_map = {
        **http.server.SimpleHTTPRequestHandler.extensions_map,
        ".wasm": "application/wasm",
        ".mjs": "text/javascript",
        ".js": "text/javascript",
    }

    def end_headers(self):
        if self.isolation_headers:
            self.send_header("Cross-Origin-Opener-Policy", "same-origin")
            self.send_header("Cross-Origin-Embedder-Policy", "require-corp")
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def log_message(self, fmt, *args):
        pass


def main():
    root = pathlib.Path(__file__).resolve().parents[2]
    ap = argparse.ArgumentParser()
    ap.add_argument("--port", type=int, default=8080)
    ap.add_argument("--dir", default=str(root / "app" / "build" / "web"))
    ap.add_argument("--no-isolation-headers", action="store_true")
    a = ap.parse_args()
    Handler.isolation_headers = not a.no_isolation_headers
    handler = functools.partial(Handler, directory=a.dir)
    with http.server.ThreadingHTTPServer(("127.0.0.1", a.port), handler) as srv:
        print(f"serving {a.dir} on http://127.0.0.1:{a.port}/")
        srv.serve_forever()


if __name__ == "__main__":
    main()
