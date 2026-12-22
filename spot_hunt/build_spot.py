"""Round 2 - Hidden Clue Images: content + image builder.

Makes 10 unique sets. Each set is three "plates":

  Plate 1  Spot the differences. Two busy desk scenes, 8 differences. SIX of
           them each hide one letter (read left to right); two are decoys.
           The six letters spell the plate-1 word.
  Plate 2  A message hidden in a near-invisible pattern. Only the app's
           "contrast lens" (or a photo editor) brings it out. It is a
           Vigenere cipher whose KEY is the plate-1 word.
  Plate 3  Count the triangles of each legend colour in a crowded field of
           shapes (other shapes and other colours are decoys). The four
           counts, in legend order, are the final code.

Answers live only in sets.json (server side). Images are deterministic per set.

Run:  python spot_hunt/build_spot.py
"""
from __future__ import annotations

import colorsys
import json
import math
import random
import shutil
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

HERE = Path(__file__).resolve().parent
OUT = HERE / "out"
BACKEND_DATA = Path(r"\\wsl.localhost\Ubuntu-22.04\home\satya\treasure-hunt-2026\backend\data\spot")
FONT_BOLD = "C:/Windows/Fonts/arialbd.ttf"

W, H = 1000, 640          # plate 1 canvas
P2W, P2H = 1000, 560      # plate 2 canvas
P3W, P3H = 1000, 700      # plate 3 canvas
SS = 2                    # supersampling for smooth edges

# Unique across all sets, no word reused.
PLATE1_WORDS = ["ANCHOR", "BEACON", "CASTLE", "DRAGON", "EMBLEM", "FALCON", "GOBLET", "HELMET", "JIGSAW", "KNIGHT"]
PLATE2_WORDS = ["LANTERN", "COMPASS", "PHANTOM", "VOYAGER", "CRYSTAL", "MYSTERY", "PIRATES", "CAPTAIN", "HARBOUR", "JOURNEY"]

# ---------------------------------------------------------------- plate 1
PALETTE = [(214, 72, 66), (66, 120, 214), (72, 168, 98), (232, 188, 60), (150, 96, 200),
           (232, 128, 60), (60, 170, 170), (210, 100, 150), (120, 120, 130), (90, 60, 40)]
BG = (226, 214, 190)
BASE_R = {"mug": 34, "book": 44, "plant": 40, "clock": 34, "lamp": 42, "monitor": 50, "keyboard": 52,
          "phone": 32, "notebook": 42, "pencil": 46, "stapler": 36, "cup": 32, "sticky": 30,
          "ruler": 52, "coin": 24}
NAMES = {"mug": "mug", "book": "book", "plant": "plant", "clock": "clock", "lamp": "lamp", "monitor": "monitor",
         "keyboard": "keyboard", "phone": "phone", "notebook": "notebook", "pencil": "pencil",
         "stapler": "stapler", "cup": "glass", "sticky": "sticky note", "ruler": "ruler", "coin": "coin"}
FLIPPABLE = {"mug", "notebook", "pencil", "phone", "lamp", "stapler"}
COUNTABLE = {"book": (2, 5), "plant": (3, 6), "monitor": (2, 5), "keyboard": (2, 4), "notebook": (3, 6),
             "ruler": (4, 8), "phone": (1, 4)}


def shade(c, k):
    return tuple(max(0, min(255, int(v * k))) for v in c)


def hue_shift(c, deg):
    h, s, v = colorsys.rgb_to_hsv(*[x / 255 for x in c])
    r, g, b = colorsys.hsv_to_rgb((h + deg / 360) % 1, s, v)
    return (int(r * 255), int(g * 255), int(b * 255))


def draw_obj(d: ImageDraw.ImageDraw, o: dict) -> None:
    """Draw one desk object. All maths in supersampled pixels."""
    t, s, c = o["t"], o["s"] * SS, o["col"]
    x, y = o["x"] * SS, o["y"] * SS
    f = -1 if o.get("flip") else 1
    n = o.get("n", 3)
    dark = shade(c, 0.7)
    ink = (50, 45, 55)

    def R(x0, y0, x1, y1, fill, r=0, outline=None):
        box = [x + min(x0, x1) * s, y + min(y0, y1) * s, x + max(x0, x1) * s, y + max(y0, y1) * s]
        d.rounded_rectangle(box, radius=r * s, fill=fill, outline=outline, width=SS)

    def E(x0, y0, x1, y1, fill, outline=None):
        d.ellipse([x + x0 * s, y + y0 * s, x + x1 * s, y + y1 * s], fill=fill, outline=outline, width=SS)

    def P(pts, fill):
        d.polygon([(x + px * s, y + py * s) for px, py in pts], fill=fill)

    def Ln(x0, y0, x1, y1, col, w=2):
        d.line([x + x0 * s, y + y0 * s, x + x1 * s, y + y1 * s], fill=col, width=int(w * SS))

    if t == "mug":
        R(-20, -22, 20, 24, c, 5)
        E(-20, -26, 20, -16, (70, 45, 30))
        d.arc([x + (14 * f - 14) * s, y - 12 * s, x + (14 * f + 14) * s, y + 14 * s], 270 if f > 0 else 90,
              90 if f > 0 else 270, fill=dark, width=int(5 * SS))
        Ln(-20, 12, 20, 12, dark, 2)
    elif t == "book":
        R(-36, -26, 36, 26, c, 3)
        R(-36, -26, -28, 26, dark, 2)
        for i in range(n):
            yy = -16 + i * (30 / max(1, n - 1)) if n > 1 else 0
            Ln(-18, yy, 24, yy, (245, 240, 225), 2)
    elif t == "plant":
        P([(-16, 6), (16, 6), (11, 30), (-11, 30)], (176, 92, 60))
        for i in range(n):
            ang = math.radians(-160 + i * (140 / max(1, n - 1)))
            lx, ly = math.cos(ang) * 22, math.sin(ang) * 22 - 6
            E(lx - 11, ly - 11, lx + 11, ly + 11, (60, 150, 70), (40, 110, 55))
    elif t == "clock":
        E(-30, -30, 30, 30, (248, 246, 238), ink)
        for i in range(12):
            a = math.radians(i * 30)
            Ln(math.sin(a) * 24, -math.cos(a) * 24, math.sin(a) * 28, -math.cos(a) * 28, ink, 2)
        a = math.radians(o.get("a", 0))
        Ln(0, 0, math.sin(a) * 24, -math.cos(a) * 24, ink, 2)
        Ln(0, 0, 14, 0, c, 3)
    elif t == "lamp":
        E(-18 * f if f < 0 else -18, 20, 18, 30, (90, 90, 100))
        Ln(0, 24, 4 * f, -10, (90, 90, 100), 4)
        P([(-26 + 8 * f, -42), (22 + 8 * f, -42), (32 + 8 * f, -10), (-36 + 8 * f, -10)], c)
    elif t == "monitor":
        R(-44, -34, 44, 22, (60, 60, 70), 4)
        R(-39, -29, 39, 17, c, 2)
        for i in range(n):
            yy = -22 + i * 8
            Ln(-30, yy, -30 + 20 + (i % 3) * 18, yy, (250, 250, 250), 2)
        R(-8, 22, 8, 32, (60, 60, 70))
        R(-20, 32, 20, 38, (60, 60, 70), 2)
    elif t == "keyboard":
        R(-50, -16, 50, 16, (70, 72, 82), 4)
        for r in range(n):
            for k in range(9):
                R(-44 + k * 10, -12 + r * 8 if n > 2 else -10 + r * 11, -37 + k * 10,
                  -7 + r * 8 if n > 2 else -4 + r * 11, (200, 202, 210), 1)
    elif t == "phone":
        R(-14, -26, 14, 26, (40, 40, 48), 5)
        R(-11, -21, 11, 18, c, 2)
        for i in range(n):
            E(-8 + i * 6, -16, -4 + i * 6, -12, (255, 255, 255))
        E(-3 * f, 20, 3 * f if f > 0 else 3, 25, (110, 110, 120))
    elif t == "notebook":
        R(-28, -36, 28, 36, c, 3)
        for i in range(n):
            Ln(-18, -22 + i * 11, 22, -22 + i * 11, (245, 245, 245), 2)
        for i in range(7):
            E(-30 * f - 4, -30 + i * 9, -30 * f + 4, -24 + i * 9, (60, 60, 70))
    elif t == "pencil":
        R(-44 * f, -5, 24 * f, 5, c, 1)
        P([(24 * f, -5), (44 * f, 0), (24 * f, 5)], (235, 205, 160))
        P([(38 * f, -1.5), (44 * f, 0), (38 * f, 1.5)], (40, 40, 40))
        R(-44 * f, -5, -38 * f, 5, (230, 150, 160))
    elif t == "stapler":
        R(-30 * f, -8, 30 * f, 8, c, 4)
        R(-30 * f, -16, 22 * f, -6, dark, 3)
    elif t == "cup":
        P([(-18, -24), (18, -24), (13, 26), (-13, 26)], (225, 238, 245))
        P([(-16, -4), (16, -4), (13, 26), (-13, 26)], c)
    elif t == "sticky":
        R(-24, -24, 24, 24, c, 1)
        Ln(-15, -10, 15, -10, (90, 80, 60), 2)
        Ln(-15, 0, 8, 0, (90, 80, 60), 2)
    elif t == "ruler":
        R(-50, -9, 50, 9, c, 2)
        for i in range(n * 2 + 1):
            xx = -44 + i * (88 / (n * 2))
            Ln(xx, -9, xx, -3 if i % 2 else 1, ink, 1.5)
    elif t == "coin":
        E(-20, -20, 20, 20, (226, 182, 60), (170, 130, 30))
        for i in range(n):
            E(-12 + i * 8 - 2, -3, -12 + i * 8 + 2, 3, (170, 130, 30))


def render_scene(objs: list[dict], seed: int) -> Image.Image:
    img = Image.new("RGB", (W * SS, H * SS), BG)
    d = ImageDraw.Draw(img)
    rnd = random.Random(seed * 99 + 1)           # identical texture in A and B
    for _ in range(60):
        x0, y0 = rnd.randint(0, W), rnd.randint(0, H)
        d.line([x0 * SS, y0 * SS, (x0 + rnd.randint(40, 160)) * SS, (y0 + rnd.randint(-3, 3)) * SS],
               fill=shade(BG, 0.96), width=SS * 2)
    for o in objs:
        if not o.get("gone"):
            draw_obj(d, o)
    return img.resize((W, H), Image.LANCZOS)


def build_scene_objects(rnd: random.Random) -> list[dict]:
    kinds = list(BASE_R)
    objs: list[dict] = []
    tries = 0
    want = 40
    while len(objs) < want and tries < 6000:
        tries += 1
        t = rnd.choice(kinds)
        s = rnd.uniform(0.9, 1.12)
        r = BASE_R[t] * s
        x = rnd.uniform(r + 22, W - r - 22)
        y = rnd.uniform(r + 22, H - r - 22)
        if any(math.hypot(x - o["x"], y - o["y"]) < r + o["r"] + 6 for o in objs):
            continue
        o = {"t": t, "x": x, "y": y, "s": s, "r": r, "col": rnd.choice(PALETTE),
             "flip": rnd.random() < 0.5 if t in FLIPPABLE else False}
        if t in COUNTABLE:
            o["n"] = rnd.randint(*COUNTABLE[t])
        if t == "coin":
            o["n"] = 2
        if t == "clock":
            o["a"] = rnd.choice([30, 60, 100, 150, 200, 250, 300])
        objs.append(o)
    return objs


def pick_diffs(objs, rnd: random.Random, k: int = 8):
    """Choose k well-separated objects and a modification for each."""
    for _ in range(400):
        chosen = rnd.sample(objs, k)
        ok = all(math.hypot(a["x"] - b["x"], a["y"] - b["y"]) > 130
                 for i, a in enumerate(chosen) for b in chosen[i + 1:])
        # letter order is left to right: keep the x gaps clear
        xs = sorted(o["x"] for o in chosen)
        if ok and all(b - a > 55 for a, b in zip(xs, xs[1:])):
            break
    mods = []
    used: dict[str, int] = {}
    for o in chosen:
        opts = ["color", "remove", "move", "scale"]
        if o["t"] in FLIPPABLE:
            opts.append("flip")
        if o["t"] in COUNTABLE:
            opts += ["count", "count"]
        if o["t"] == "clock":
            opts += ["hands", "hands"]
        opts = [m for m in opts if used.get(m, 0) < 2] or opts
        m = rnd.choice(opts)
        used[m] = used.get(m, 0) + 1
        mods.append((o, m))
    return mods


def apply_mod(o: dict, m: str, rnd: random.Random):
    """Return (modified copy, centre x, centre y, radius)."""
    n = dict(o)
    cx, cy, r = o["x"], o["y"], o["r"]
    if m == "color":
        n["col"] = hue_shift(o["col"], rnd.choice([-1, 1]) * rnd.uniform(38, 58))
    elif m == "remove":
        n["gone"] = True
    elif m == "move":
        a = rnd.uniform(0, math.tau)
        dx, dy = math.cos(a) * 30, math.sin(a) * 30
        n["x"] = min(W - o["r"] - 8, max(o["r"] + 8, o["x"] + dx))
        n["y"] = min(H - o["r"] - 8, max(o["r"] + 8, o["y"] + dy))
        cx, cy = (o["x"] + n["x"]) / 2, (o["y"] + n["y"]) / 2
        r = o["r"] + math.hypot(n["x"] - o["x"], n["y"] - o["y"]) / 2
    elif m == "scale":
        n["s"] = o["s"] * 0.8
    elif m == "flip":
        n["flip"] = not o["flip"]
    elif m == "count":
        lo, hi = COUNTABLE[o["t"]]
        n["n"] = o["n"] + 1 if o["n"] < hi else o["n"] - 1
    elif m == "hands":
        n["a"] = (o["a"] + 70) % 360
    return n, cx, cy, r


def _try_plate1(set_no: int, word: str, rnd: random.Random):
    objs = build_scene_objects(rnd)
    mods = pick_diffs(objs, rnd)
    b_objs = [dict(o) for o in objs]
    diffs = []
    for o, m in mods:
        i = objs.index(o)
        new, cx, cy, r = apply_mod(o, m, rnd)
        b_objs[i] = new
        diffs.append({"cx": cx, "cy": cy, "r": r, "kind": m, "obj": NAMES[o["t"]]})
    a = render_scene(objs, set_no)
    b = render_scene(b_objs, set_no)
    # Six differences carry a letter; the two decoys are chosen by the RNG.
    order = sorted(range(len(diffs)), key=lambda i: diffs[i]["cx"])
    decoys = set(rnd.sample(range(8), 2))
    carry = [i for i in order if i not in decoys]
    for slot, i in enumerate(carry):
        diffs[i]["letter"] = word[slot]
        diffs[i]["slot"] = slot
    for i in decoys:
        diffs[i]["letter"] = None
        diffs[i]["slot"] = None
    # verify: pixels differ inside every region and nowhere else
    da = np.abs(np.asarray(a, dtype=int) - np.asarray(b, dtype=int)).sum(axis=2) > 40
    yy, xx = np.mgrid[0:H, 0:W]
    covered = np.zeros((H, W), bool)
    for df in diffs:
        reg = (xx - df["cx"]) ** 2 + (yy - df["cy"]) ** 2 <= (df["r"] + 10) ** 2
        covered |= reg
        if (da & reg).sum() <= 60:
            raise ValueError("invisible difference")
    if (da & ~covered).any():
        raise ValueError("stray difference")
    quarters = [0, 0, 0, 0]
    for df in diffs:
        quarters[(df["cy"] > H / 2) * 2 + (df["cx"] > W / 2)] += 1
    p1 = {
        "word": word, "w": W, "h": H,
        "diffs": [{"idx": i, "cx": round(d["cx"] / W, 5), "cy": round(d["cy"] / H, 5),
                   "r": round(d["r"], 1), "letter": d["letter"], "slot": d["slot"],
                   "obj": d["obj"], "kind": d["kind"]} for i, d in enumerate(diffs)],
        "hint1": f"By quarter of the picture, differences sit like this: top-left {quarters[0]}, "
                 f"top-right {quarters[1]}, bottom-left {quarters[2]}, bottom-right {quarters[3]}.",
        "hint2": "One difference you have not found yet involves the {obj}.",
    }
    return a, b, p1


def build_plate1(set_no: int, word: str):
    for attempt in range(60):
        try:
            return _try_plate1(set_no, word, random.Random(1000 + set_no + attempt * 7919))
        except ValueError:
            continue
    raise RuntimeError(f"plate 1 set {set_no}: no clean scene found")


# ---------------------------------------------------------------- plate 2
def vigenere(text: str, key: str) -> str:
    return "".join(chr((ord(c) - 65 + ord(key[i % len(key)]) - 65) % 26 + 65) for i, c in enumerate(text))


P2_BASE = 84            # the app's contrast lens pivots on this grey level
P2_REAL = 4             # real text is this much brighter than the background


def build_plate2(set_no: int, key: str, answer: str):
    rnd = np.random.default_rng(2000 + set_no)
    prnd = random.Random(2000 + set_no)
    cipher = vigenere(answer, key)
    img = rnd.normal(P2_BASE, 1.0, (P2H, P2W, 3))
    real = Image.new("L", (P2W, P2H), 0)
    decoy = Image.new("L", (P2W, P2H), 0)
    big = ImageFont.truetype(FONT_BOLD, 150)
    d = ImageDraw.Draw(real)
    track = 12
    widths = [d.textlength(ch, font=big) for ch in cipher]
    total = sum(widths) + track * (len(cipher) - 1)
    x = (P2W - total) / 2
    for ch, wd in zip(cipher, widths):
        d.text((x, P2H / 2 - 95), ch, font=big, fill=255)
        x += wd + track
    dd = ImageDraw.Draw(decoy)
    for _ in range(14):
        f = ImageFont.truetype(FONT_BOLD, prnd.randint(34, 70))
        tmp = Image.new("L", (160, 110), 0)
        ImageDraw.Draw(tmp).text((10, 10), prnd.choice("ABCDEFGHJKLMNPRSTUVWXYZ23456789") * prnd.randint(1, 3),
                                 font=f, fill=255)
        tmp = tmp.rotate(prnd.uniform(-60, 60), expand=True)
        decoy.paste(tmp, (prnd.randint(0, P2W - 160), prnd.randint(0, P2H - 110)), tmp)
    # blobs that look like writing but are not
    for _ in range(10):
        x0, y0 = prnd.randint(0, P2W), prnd.randint(0, P2H)
        dd.line([x0, y0, x0 + prnd.randint(-120, 120), y0 + prnd.randint(-90, 90)], fill=255, width=prnd.randint(4, 9))
    rm = np.asarray(real) > 127
    dm = np.asarray(decoy) > 127
    img[dm & ~rm] -= P2_REAL
    img[rm] += P2_REAL
    out = Image.fromarray(np.clip(np.rint(img), 0, 255).astype("uint8"), "RGB")
    return out, {
        "answer": answer, "cipher": cipher,
        "hint1": "It is a Vigenere cipher. The key is the word you found on Plate 1.",
        "hint2": f"The answer starts with {answer[:3]}.",
    }


# ---------------------------------------------------------------- plate 3
LEG_COLORS = {"red": (226, 62, 52), "blue": (52, 112, 228), "green": (52, 176, 84), "yellow": (240, 204, 40)}
OTHER = {"orange": (244, 138, 36), "teal": (36, 176, 176)}


def tri_pts(cx, cy, r, ang):
    return [(cx + math.cos(ang + k * math.tau / 3) * r, cy + math.sin(ang + k * math.tau / 3) * r) for k in range(3)]


def build_plate3(set_no: int, used_codes: set[str]):
    rnd = random.Random(3000 + set_no)
    while True:
        order = rnd.sample(list(LEG_COLORS), 4)
        counts = [rnd.randint(3, 9) for _ in order]
        code = "".join(map(str, counts))
        if code not in used_codes and len(set(counts)) >= 3:
            break
    plan = []   # (shape, colour)
    for name, n in zip(order, counts):
        plan += [("tri", LEG_COLORS[name])] * n
        plan += [("circle", LEG_COLORS[name])] * rnd.randint(4, 8)
        plan += [("square", LEG_COLORS[name])] * rnd.randint(4, 8)
    for c in OTHER.values():
        plan += [("tri", c)] * rnd.randint(3, 6)
        plan += [("circle", c)] * rnd.randint(2, 5)
        plan += [("square", c)] * rnd.randint(2, 5)
    rnd.shuffle(plan)
    top = 130
    placed: list[tuple[float, float, float]] = []
    img = Image.new("RGB", (P3W * SS, P3H * SS), (22, 28, 44))
    d = ImageDraw.Draw(img)
    for shape, col in plan:
        for _ in range(4000):
            r = rnd.uniform(15, 25)
            x = rnd.uniform(r + 14, P3W - r - 14)
            y = rnd.uniform(top + r + 14, P3H - r - 14)
            if all(math.hypot(x - px, y - py) > r + pr + 7 for px, py, pr in placed):
                break
        else:
            raise RuntimeError("could not place all shapes")
        placed.append((x, y, r))
        c = tuple(max(0, min(255, v + rnd.randint(-14, 14))) for v in col)
        ang = rnd.uniform(0, math.tau)
        if shape == "tri":
            d.polygon([(px * SS, py * SS) for px, py in tri_pts(x, y, r * 1.12, ang)], fill=c)
        elif shape == "circle":
            d.ellipse([(x - r * 0.92) * SS, (y - r * 0.92) * SS, (x + r * 0.92) * SS, (y + r * 0.92) * SS], fill=c)
        else:
            q = r * 0.86
            d.polygon([((x + math.cos(ang + k * math.pi / 2 + math.pi / 4) * q * 1.41) * SS,
                        (y + math.sin(ang + k * math.pi / 2 + math.pi / 4) * q * 1.41) * SS)
                       for k in range(4)], fill=c)
    # legend strip: four numbered swatches, in counting order
    font = ImageFont.truetype(FONT_BOLD, 22 * SS)
    d.rectangle([0, 0, P3W * SS, (top - 12) * SS], fill=(14, 18, 30))
    for i, name in enumerate(order):
        cx = (130 + i * 245) * SS
        d.ellipse([cx - 34 * SS, 30 * SS, cx + 34 * SS, 98 * SS], fill=LEG_COLORS[name])
        d.text((cx + 52 * SS, 48 * SS), str(i + 1), font=font, fill=(237, 230, 214))
    img = img.resize((P3W, P3H), Image.LANCZOS)
    return img, {
        "code": code, "order": order,
        "hint1": "Count only triangles, and only in the four legend colours. Circles, squares and other colours are noise.",
        "hint2": f"The first digit is {code[0]}.",
    }


# ------------------------------------------------------------------ main
def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    sets, codes = [], set()
    for n in range(1, 11):
        a, b, p1 = build_plate1(n, PLATE1_WORDS[n - 1])
        p2img, p2 = build_plate2(n, PLATE1_WORDS[n - 1], PLATE2_WORDS[n - 1])
        p3img, p3 = build_plate3(n, codes)
        codes.add(p3["code"])
        a.save(OUT / f"s{n:02d}_p1a.png", optimize=True)
        b.save(OUT / f"s{n:02d}_p1b.png", optimize=True)
        p2img.save(OUT / f"s{n:02d}_p2.png", optimize=True)
        p3img.save(OUT / f"s{n:02d}_p3.png", optimize=True)
        sets.append({"set": n, "plate1": p1, "plate2": p2, "plate3": p3})
        print(f"set {n:2d}: {p1['word']:7s} -> {p2['cipher']:8s} -> {p2['answer']:8s} code {p3['code']} "
              f"kinds {sorted(d['kind'] for d in p1['diffs'])}")
    (OUT / "sets.json").write_text(json.dumps({"sets": sets}, indent=1), encoding="utf-8")
    if BACKEND_DATA.parent.exists():
        BACKEND_DATA.mkdir(parents=True, exist_ok=True)
        for f in OUT.iterdir():
            shutil.copy2(f, BACKEND_DATA / f.name)
        print("copied to", BACKEND_DATA)


if __name__ == "__main__":
    main()
