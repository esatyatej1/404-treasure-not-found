"""Ghost Signal - QR size test sheet.

Builds qr_test_sheet.html: 3 cm QR stickers that point at <base>/G/CODE,
so you can print one A4 page and check every phone reads them.

<base> is the Cloudflare tunnel address (https://....trycloudflare.com) or a
LAN address (http://192.168.x.x:8081). It is written in capitals so the QR
uses the compact alphanumeric mode.

Run in WSL with the backend venv (it has segno):
  /home/satya/treasure-hunt-2026/backend/.venv/bin/python build_test_sheet.py https://xxxx.trycloudflare.com
"""
import os
import sys

import segno

HERE = os.path.dirname(os.path.abspath(__file__))
BASE = (sys.argv[1] if len(sys.argv) > 1 else "http://192.168.1.118:8081").rstrip("/").upper()

SIZES_MM = [30]
CODES = ["T30A", "T30B", "T30C"]
BORDER = 2  # white margin in modules, counted inside the stated size


def qr_svg(text, size_mm):
    q = segno.make(text, error="m", boost_error=False)
    m = [list(r) for r in q.matrix]
    n = len(m) + 2 * BORDER
    rects = "".join(
        f'<rect x="{x + BORDER}" y="{y + BORDER}" width="1.02" height="1.02"/>'
        for y, row in enumerate(m) for x, v in enumerate(row) if v)
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {n} {n}" '
           f'width="{size_mm}mm" height="{size_mm}mm" shape-rendering="crispEdges">'
           f'<rect width="{n}" height="{n}" fill="#fff"/><g fill="#000">{rects}</g></svg>')
    return svg, q.version, len(m)


def sticker(code, size_mm, with_code):
    url = f"{BASE}/G/{code}"
    svg, ver, mods = qr_svg(url, size_mm)
    label = f'<div class="code" style="font-size:{max(2.2, size_mm / 10):.1f}mm">{code}</div>' if with_code else ""
    return f'<div class="sticker">{svg}{label}</div>', ver, mods


rows = []
info = None
for s, c in ((s, c) for s in SIZES_MM for c in CODES):
    a, ver, mods = sticker(c, s, True)
    b, _, _ = sticker(c + "Q", s, False)
    info = (ver, mods)
    rows.append(f"""
<tr>
  <td class="size"><b>{s / 10:g} cm</b><br>{c}<br><span>square {s / (mods + 2 * BORDER):.2f} mm</span></td>
  <td>{a}<div class="tag">with code</div></td>
  <td>{b}<div class="tag">QR only</div></td>
  <td class="notes"><div class="line">Phone 1: ____</div><div class="line">Phone 2: ____</div><div class="line">Phone 3: ____</div></td>
</tr>""")

html = f"""<!doctype html>
<html><head><meta charset="utf-8"><title>Ghost Signal - QR size test</title>
<style>
  @page {{ size: A4; margin: 12mm; }}
  * {{ box-sizing: border-box; }}
  body {{ font-family: Segoe UI, Arial, sans-serif; color: #111; margin: 0; padding: 12mm; max-width: 210mm; }}
  @media print {{ body {{ padding: 0; }} .noprint {{ display: none; }} }}
  h1 {{ font-size: 18px; margin: 0 0 2px; letter-spacing: 1px; }}
  .sub {{ font-size: 11px; color: #444; margin-bottom: 8px; }}
  ol {{ font-size: 11px; margin: 4px 0 10px; padding-left: 18px; }}
  table {{ border-collapse: collapse; width: 100%; }}
  td {{ border-top: 1px solid #ccc; padding: 5mm 3mm; vertical-align: middle; text-align: center; }}
  td.size {{ text-align: left; font-size: 13px; width: 28mm; }}
  td.size span {{ font-size: 10px; color: #666; }}
  .sticker {{ display: inline-block; padding: 1.5mm; border: 0.3mm dashed #999; line-height: 0; }}
  .sticker svg {{ display: block; }}
  .code {{ line-height: 1; font-family: Consolas, monospace; font-weight: 700; letter-spacing: 0.6mm; margin-top: 1mm; }}
  .tag {{ font-size: 9px; color: #777; margin-top: 1mm; }}
  td.notes {{ text-align: left; font-size: 11px; width: 40mm; }}
  .line {{ margin: 2mm 0; }}
  .ruler {{ margin-top: 6mm; font-size: 10px; color: #444; }}
  .ruler div {{ width: 50mm; height: 3mm; border: 0.3mm solid #000; border-top: none;
               background: repeating-linear-gradient(90deg,#000 0 0.3mm,transparent 0.3mm 10mm); }}
  .tip {{ background: #fff6d6; border: 1px solid #e6c95c; padding: 8px 10px; font-size: 12px; margin-bottom: 10px; }}
</style></head>
<body>
<div class="tip noprint"><b>Before printing:</b> in the print box choose <b>Scale: 100% / Actual size</b> (not "Fit to page"),
and turn off headers and footers. Plain or matte paper.</div>
<h1>GHOST SIGNAL · QR SIZE TEST</h1>
<div class="sub">Codes point to {BASE.lower()}/G/… · QR version {info[0]} ({info[1]}×{info[1]} squares) · error correction M</div>
<ol>
  <li>Laptop: <b>start_share.bat</b> and the tunnel are running. Phones can use mobile data (no Wi-Fi needed).</li>
  <li>Open the normal phone camera (or Google Lens), hold it 10–25 cm away, tap the link.</li>
  <li>A green page saying <b>Signal received</b> with the code (e.g. T30A) means it worked. Write ✓ or ✗ per phone.</li>
  <li>Note whether the 4-letter code under the QR is wanted or not.</li>
</ol>
<table>{''.join(rows)}</table>
<div class="ruler">Check print scale: this bar must measure exactly 5 cm.<div></div></div>
</body></html>"""

out = os.path.join(HERE, "qr_test_sheet.html")
with open(out, "w", encoding="utf-8", newline="\n") as f:
    f.write(html)
print("wrote", out, "version", info)
