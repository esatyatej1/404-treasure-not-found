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


# The page a phone opens from a Round 8 sticker. One small file with nothing else
# to load, so it opens at once on mobile data. Without JavaScript the code just shows.
_PAGE_HEAD = """<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><meta name="robots" content="noindex">
<title>Ghost Signal</title><style>
body{margin:0;min-height:100vh;min-height:100svh;display:flex;align-items:center;justify-content:center;padding:20px;
box-sizing:border-box;background:#e9dcbc;color:#3a2814;font-family:Georgia,'Times New Roman',serif;text-align:center;
-webkit-user-select:none;user-select:none}
main{width:100%;max-width:400px;box-sizing:border-box;padding:32px 18px;background:#f3e8cc;border:1.5px solid #80500c;
border-radius:4px;box-shadow:0 5px 14px rgba(60,35,10,.2)}
h1{margin:0 0 20px;font-size:26px;color:#8b2e1a}
p{margin:0;font-size:19px;line-height:1.4;min-height:2.8em;text-wrap:balance}
.box{position:relative;margin:0 0 20px;border:2px dashed #80500c;background:#faf2dd}
.c{padding:34px 0 34px .16em;white-space:nowrap;letter-spacing:.16em;
font:700 clamp(30px,17vw,72px)/1.1 Consolas,Menlo,'Roboto Mono','Droid Sans Mono',monospace}
.js .c{visibility:hidden}.js .on .c{visibility:visible}
canvas{position:absolute;inset:-2px;width:calc(100% + 4px);height:calc(100% + 4px);touch-action:none;cursor:pointer;
transition:opacity .45s;-webkit-user-select:none;user-select:none;-webkit-touch-callout:none}
</style></head><body><main><h1>Ghost Signal</h1>"""

NO_CODE_PAGE = _PAGE_HEAD + "<p>There is no code in this link. Scan the sticker again.</p></main></body></html>"

SCRATCH_PAGE = _PAGE_HEAD + """<script>document.documentElement.className='js'</script>
<div class="box" id="box"><div class="c" id="code">%CODE%</div></div>
<p id="tip" aria-live="polite">Type this code on your team's laptop.</p>
<script>
(function(){
var box=document.getElementById('box'),tip=document.getElementById('tip'),done=tip.textContent;
var cv=document.createElement('canvas'),g=cv.getContext&&cv.getContext('2d');
if(!g){box.className='box on';return}
cv.tabIndex=0;cv.setAttribute('role','button');cv.setAttribute('aria-label','Scratch card. Press Enter to reveal the code.');
box.appendChild(cv);
var W=cv.offsetWidth,H=cv.offsetHeight,d=Math.min(window.devicePixelRatio||1,3),R=14;
cv.width=W*d;cv.height=H*d;g.scale(d,d);
// Gold foil with a fine hatch.
var f=g.createLinearGradient(0,0,W,H);
f.addColorStop(0,'#b98a3a');f.addColorStop(.45,'#e6c67c');f.addColorStop(.6,'#d2a751');f.addColorStop(1,'#a5752a');
g.fillStyle=f;g.fillRect(0,0,W,H);
g.strokeStyle='rgba(90,55,10,.16)';g.lineWidth=1;g.beginPath();
for(var x=-H;x<W;x+=9){g.moveTo(x,H);g.lineTo(x+H,0)}g.stroke();
g.fillStyle='#4a2c08';g.textAlign='center';g.textBaseline='middle';g.font='700 24px Georgia,serif';
g.fillText('Scratch here',W/2,H/2);
box.className='box on';tip.textContent='Rub the gold card with your finger to reveal your code.';
// Scratched share, counted on a grid over the middle, where the code is.
var NX=16,NY=6,hit={},n=0,last=null,open=false;
function reveal(){if(open)return;open=true;cv.style.opacity=0;cv.style.pointerEvents='none';tip.textContent=done;
if(navigator.vibrate)try{navigator.vibrate(60)}catch(e){}
setTimeout(function(){cv.remove()},500)}
function at(e){var r=cv.getBoundingClientRect();return{x:(e.clientX-r.left)*W/r.width,y:(e.clientY-r.top)*H/r.height}}
function rub(a,b){
g.globalCompositeOperation='destination-out';g.lineCap='round';g.lineWidth=R*2;g.strokeStyle='#000';
g.beginPath();g.moveTo(a.x,a.y);g.lineTo(b.x+.01,b.y);g.stroke();
var dx=b.x-a.x,dy=b.y-a.y,L=dx*dx+dy*dy||1;
for(var i=0;i<NX;i++)for(var j=0;j<NY;j++){var k=i+'_'+j;if(hit[k])continue;
var px=W*(.12+.76*(i+.5)/NX),py=H*(.2+.6*(j+.5)/NY),t=Math.max(0,Math.min(1,((px-a.x)*dx+(py-a.y)*dy)/L));
var ex=px-a.x-t*dx,ey=py-a.y-t*dy;if(ex*ex+ey*ey<R*R){hit[k]=1;n++}}}
cv.addEventListener('pointerdown',function(e){e.preventDefault();last=at(e);try{cv.setPointerCapture(e.pointerId)}catch(_){ }rub(last,last)});
cv.addEventListener('pointermove',function(e){if(!last)return;
var es=e.getCoalescedEvents?e.getCoalescedEvents():[];if(!es.length)es=[e];
es.forEach(function(q){var p=at(q);rub(last,p);last=p});
if(n>=NX*NY*.6)reveal()});
['pointerup','pointercancel'].forEach(function(t){cv.addEventListener(t,function(){last=null})});
cv.addEventListener('keydown',function(e){if(e.key==='Enter'||e.key===' '){e.preventDefault();reveal()}});
})();
</script></main></body></html>"""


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
        QR stays tiny). The page only shows the code, under a scratch card, for
        the team to type on its laptop: no login, and no word on whether the
        sticker is a beacon, a decoy or the Ghost Room."""
        code = "".join(ch for ch in self.path[3:].split("?")[0].upper() if ch.isascii() and ch.isalnum())[:8]
        html = (SCRATCH_PAGE.replace("%CODE%", code) if code else NO_CODE_PAGE).encode()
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
    # Connections that may wait their turn. The default (5) turned devices away
    # when 50 of them opened the app at the same moment.
    request_queue_size = 256


if __name__ == "__main__":
    print(f"Serving on http://0.0.0.0:{PORT}")
    Server(("0.0.0.0", PORT), Handler).serve_forever()
