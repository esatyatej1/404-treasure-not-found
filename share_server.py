"""Serve the built web app and proxy /api to the backend, so other laptops
on the same network only need one URL:  http://<this-pc-ip>:8081
Run build_share.bat once after code changes, then start_share.bat."""
import email.utils, gzip, http.client, http.server, os, socketserver, sys, threading

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "frontend", "build", "web")
BACKEND = ("127.0.0.1", 8000)
PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8081

# Text-like files shrink a lot; images and audio are already compressed.
GZIP_TYPES = (".js", ".json", ".wasm", ".html", ".css", ".svg", ".ttf", ".otf")
_gz = {}  # file path -> (mtime, size, gzipped bytes); rebuilt when the file changes
_gz_lock = threading.Lock()


def gzipped(path):
    """The gzipped file and its mtime. Compressed once, then served from memory."""
    st = os.stat(path)
    with _gz_lock:
        hit = _gz.get(path)
        if not hit or hit[:2] != (st.st_mtime, st.st_size):
            with open(path, "rb") as f:
                hit = _gz[path] = (st.st_mtime, st.st_size, gzip.compress(f.read(), 6))
    return hit[2], st.st_mtime


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *a, **k):
        super().__init__(*a, directory=ROOT, **k)

    def _proxy(self):
        body = None
        n = int(self.headers.get("Content-Length") or 0)
        if n:
            body = self.rfile.read(n)
        headers = {k: v for k, v in self.headers.items() if k.lower() not in ("host", "connection")}
        try:
            c = http.client.HTTPConnection(*BACKEND, timeout=15)
            c.request(self.command, self.path, body, headers)
            r = c.getresponse()
            data = r.read()
        except Exception:
            self.send_error(502, "Backend not reachable")
            return
        self.send_response(r.status)
        for k, v in r.getheaders():
            if k.lower() not in ("transfer-encoding", "connection", "content-length"):
                self.send_header(k, v)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def handle_one(self):
        if self.path.startswith("/api/"):
            return self._proxy()
        return None

    def _beacon(self):
        """Ghost Signal QR links look like /G/CODE (short, uppercase, so the
        QR stays tiny). Real codes open the app with ?scan=CODE, which sends the
        scan for the logged-in team. Test-sheet codes (they contain a 0, which
        real codes never do) only show a "scan works" page."""
        code = "".join(ch for ch in self.path[3:].split("?")[0].upper() if ch.isalnum())[:8]
        if code and "0" not in code:
            self.send_response(302)
            self.send_header("Location", f"/?scan={code}")
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", "0")
            self.end_headers()
            return
        html = f"""<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<title>Signal {code}</title></head><body style="margin:0;background:#0b0f14;color:#c8ffe9;font-family:system-ui,sans-serif;
display:flex;min-height:100vh;align-items:center;justify-content:center;text-align:center">
<div><div style="font-size:14px;letter-spacing:4px;opacity:.7">GHOST SIGNAL · SCAN TEST</div>
<div style="font-size:56px;font-weight:800;margin:12px 0;color:#5cffb5">{code or "?"}</div>
<div style="font-size:18px">Signal received. This phone can scan the code.</div></div></body></html>""".encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(html)))
        self.end_headers()
        self.wfile.write(html)

    # Cloudflare (public address) would otherwise keep old app files for hours,
    # so app files are sent with no-cache, and the entry files carry the build
    # time (?v=...) so a new build is always fetched fresh.
    def end_headers(self):
        if not self.path.startswith("/api/"):
            self.send_header("Cache-Control", "no-cache")
        super().end_headers()

    def _accepts_gzip(self) -> bool:
        return "gzip" in self.headers.get("Accept-Encoding", "").lower()

    def _send_gzipped(self) -> bool:
        """Send an app file gzipped. False: not a case for it, send it as is."""
        path = self.translate_path(self.path)
        if not self._accepts_gzip() or not path.lower().endswith(GZIP_TYPES) or self.headers.get("Range"):
            return False
        try:
            data, mtime = gzipped(path)
        except OSError:
            return False
        try:
            seen = email.utils.parsedate_to_datetime(self.headers["If-Modified-Since"]).timestamp()
        except (TypeError, ValueError, KeyError):
            seen = None
        fresh = seen is not None and int(mtime) <= seen
        self.send_response(304 if fresh else 200)
        self.send_header("Vary", "Accept-Encoding")
        self.send_header("Last-Modified", self.date_time_string(int(mtime)))
        if not fresh:
            self.send_header("Content-Type", self.guess_type(path))
            self.send_header("Content-Encoding", "gzip")
            self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        if not fresh:
            self.wfile.write(data)
        return True

    def _build_stamp(self) -> str:
        try:
            return str(int(os.path.getmtime(os.path.join(ROOT, "main.dart.js"))))
        except OSError:
            return "0"

    def _stamped(self, name: str, ctype: str, old: str, new: str):
        try:
            with open(os.path.join(ROOT, name), "rb") as f:
                data = f.read().decode("utf-8").replace(old, new).encode("utf-8")
        except OSError:
            return super().do_GET()
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path.startswith("/api/"):
            return self._proxy()
        if self.path[:3].upper() == "/G/":
            return self._beacon()
        path = self.path.split("?")[0]
        v = self._build_stamp()
        if path in ("/", "/index.html"):
            return self._stamped("index.html", "text/html; charset=utf-8",
                                 '"flutter_bootstrap.js"', f'"flutter_bootstrap.js?v={v}"')
        if path == "/flutter_bootstrap.js":
            return self._stamped("flutter_bootstrap.js", "application/javascript",
                                 '"mainJsPath":"main.dart.js"', f'"mainJsPath":"main.dart.js?v={v}"')
        if not self._send_gzipped():
            super().do_GET()

    def do_POST(self): self._proxy()
    def do_PUT(self): self._proxy()
    def do_DELETE(self): self._proxy()
    def do_OPTIONS(self): self._proxy()


class Server(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True


if __name__ == "__main__":
    print(f"Serving on http://0.0.0.0:{PORT}")
    Server(("0.0.0.0", PORT), Handler).serve_forever()
