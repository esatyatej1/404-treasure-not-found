"""End-to-end check of Round 8 (Ghost Signal). Run inside WSL against a THROWAWAY backend copy:
    cd <backend copy> && <venv>/bin/python /path/test_ghost.py http://localhost:8018
Imports app.ghost from the current directory to read routes, codes and ciphers.
"""
import json, re, sys, time, urllib.error, urllib.request
sys.path.insert(0, ".")
from app import ghost

BASE = sys.argv[1].rstrip("/")
ADMIN = {"X-Admin-Key": "Admin@123#"}
fails = []


def call(method, path, body=None, headers=None, raw=False):
    req = urllib.request.Request(BASE + path, method=method, headers={"Content-Type": "application/json", **(headers or {})},
                                 data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            data = r.read()
            return r.status, (data.decode() if raw else json.loads(data or b"null"))
    except urllib.error.HTTPError as e:
        try: return e.code, json.loads(e.read())
        except Exception: return e.code, None


def check(name, cond, extra=""):
    print(("PASS " if cond else "FAIL ") + name + (f"  {extra}" if extra and not cond else ""))
    if not cond: fails.append(name)


# ---------------------------------------------------------------- ciphers can be undone
AL = ghost.AL
MORSE_BACK = {v: k for k, v in ghost.MORSE.items()}


def unshift(s, n): return ghost._shift(s, -n)


def unvig(s, key):
    out, i = [], 0
    for c in s:
        if c in AL:
            out.append(AL[(AL.index(c) - AL.index(key[i % len(key)])) % 26]); i += 1
        else:
            out.append(c)
    return "".join(out)


def unrail(s, rails=3):
    t = s.replace(" ", "")
    n = len(t)
    pattern, r, d = [], 0, 1
    for _ in range(n):
        pattern.append(r)
        if r == 0: d = 1
        elif r == rails - 1: d = -1
        r += d
    counts = [pattern.count(i) for i in range(rails)]
    rows, pos = [], 0
    for c in counts:
        rows.append(list(t[pos:pos + c])); pos += c
    return "".join(rows[p].pop(0) for p in pattern)


# Each opener uses only what the players see: the seal as sent, plus the words already won.
def open_light(kind, li):
    out = ""
    for f in li["frames"]:
        if f["solid"]:
            r, c = divmod(f["cell"], 5)
            if kind == "left": c = (c + 1) % 5
            if kind == "above": r = (r + 1) % 5
            out += li["grid"][r * 5 + c]
    return out[::-1] if kind == "back" else out


def open_word(kind, text, light):
    if kind == "square":
        sq = ""
        for c in light + AL:
            if c != "J" and c not in sq: sq += c
        return "".join(sq[(int(p[0]) - 1) * 5 + int(p[1]) - 1] for p in text.split())
    if kind == "numbers": return "".join(AL[26 - (int(x) - AL.index(light[0]) - 1)] for x in text.split("-"))
    if kind == "morse":
        sw = str.maketrans(".-", "-.")
        return unshift("".join(MORSE_BACK[x.translate(sw)] for x in text.split()), len(light))
    return unvig(text[::-1], light)


def open_riddle(outer, text, word):
    if outer == "mirror": t = ghost._atbash(text)
    elif outer == "backward": t = " ".join(w[::-1] for w in text.split())
    elif outer == "rail": t = unrail(text)
    else: t = " ".join(unshift(w, i) for i, w in enumerate(text.split(), 1))
    return unvig(t, word)


places = json.load(open("data/ghost/locations.json"))
codes = json.load(open("data/ghost/codes.json"))
riddles = [b["riddle"] for b in places["beacons"]]
bad = 0
for n, s in ghost.SETS.items():
    for k, x in enumerate(s["seals"]):
        riddle = riddles[s["route"][k] - 1] if k < ghost.N_STEPS else places["ghost_room"]["riddle"]
        a = open_light(x["light_kind"], ghost.light_seal(x["light_kind"], x["light"], n * 10 + k))
        b = open_word(x["word_kind"], ghost.word_seal(x["word_kind"], x["word"], a)[0], a)
        c = open_riddle(x["outer"], ghost.riddle_seal(x["outer"], riddle, b)[0], b)
        if (a, b, c.replace(" ", "")) != (x["light"], x["word"], ghost.plain(riddle).replace(" ", "")):
            bad += 1
            print("   cannot open", n, k, x, a, b, c)
check("all 120 seals (10 routes x 4 places x 3) open", bad == 0)
check("each route meets 4 different kinds of every seal",
      all(len({x[key] for x in s["seals"]}) == 4 for s in ghost.SETS.values() for key in ("light_kind", "word_kind", "outer")))
R = [s["route"] for s in ghost.SETS.values()]
check("3 beacons a route, all 20 in use", all(len(set(r)) == 3 for r in R) and len({b for r in R for b in r}) == 20)
check("no two routes meet at the same step", all(len({r[k] for r in R}) == 10 for k in range(3)))
check("no two routes share more than one beacon", all(len(set(a) & set(b)) < 2 for i, a in enumerate(R) for b in R[:i]))
sw = [x[y] for s in ghost.SETS.values() for x in s["seals"] for y in ("light", "word")]
check("80 different seal words, no J", len(set(sw)) == 80 and not any("J" in w for w in sw))

# ---------------------------------------------------------------- teams
teams = []
for i in range(1, 11):
    st, t = call("POST", "/api/teams", {"team_name": f"G{i}", "leader": f"L{i}", "members": [f"a{i}", f"b{i}", f"c{i}", f"d{i}"]})
    assert st == 201, t
    st, lg = call("POST", "/api/login", {"username": t["username"], "password": t["password"]})
    teams.append({"code": t["code"], "auth": {"Authorization": "Bearer " + lg["token"]}})

st, b = call("POST", "/api/ghost/start", headers=teams[0]["auth"])
check("start refused while not live", st == 409, str(b))
st, b = call("POST", "/api/ghost/scan", {"code": codes["B1"]}, teams[0]["auth"])
check("scan refused while not live", st == 409, str(b))
for _n in range(1, 8):   # rounds open in order: close the earlier ones
    call("PUT", f"/api/admin/rounds/{_n}", {"status": "closed"}, ADMIN)
call("PUT", "/api/admin/rounds/8", {"status": "live"}, ADMIN)
for t in teams:
    st, s = call("POST", "/api/ghost/start", headers=t["auth"]); assert st == 200, s
ov = call("GET", "/api/admin/ghost/overview", headers=ADMIN)[1]
sets = {x["code"]: x["set"] for x in ov["teams"]}
check("10 teams got 10 different routes", len({sets[t["code"]] for t in teams}) == 10)
check("no routes left", ov["sets_free"] == 0, str(ov["sets_free"]))


def route_codes(t):
    s = ghost.SETS[sets[t["code"]]]
    return [codes[f"B{n}"] for n in s["route"]] + [codes["G"]], s


def post(t, what, body=None): return call("POST", f"/api/ghost/{what}", body, t["auth"])


def play_seals(t, sset, k):
    """Open both word seals of place k from the state the laptop gets."""
    x = sset["seals"][k]
    c = call("GET", "/api/ghost/state", headers=t["auth"])[1]["clue"]
    a = open_light(x["light_kind"], c)
    r = post(t, "seal", {"word": a.lower()})[1]
    b = open_word(x["word_kind"], r["state"]["clue"]["text"], a)
    r = post(t, "seal", {"word": b})[1]
    return r["result"] == "seal" and r["state"]["clue"]["seal"] == 3 and r["state"]["clue"]["won"] == [a, b]


# --- Team A: hidden answers, sealed codes, wrong scans, decoys, jam
A = teams[0]; rc, sA = route_codes(A)
st, s = call("GET", "/api/ghost/state", headers=A["auth"])
blob = json.dumps(s)
check("state starts on seal 1 of place 1 of 4", s["phase"] == "hunt" and s["clue"]["n"] == 1 and s["clue"]["seal"] == 1 and s["total"] == 4)
check("state hides place names and codes",
      not any(p["name"] in blob for p in places["beacons"]) and not any(c in blob for c in codes.values()))
check("state hides the message and the seal words",
      not any(w in blob for w in sA["words"] if len(w) > 3) and not any(x[y] in blob for x in sA["seals"] for y in ("light", "word")))
replies = [post(A, "scan", {"code": c})[1] for c in (rc[0], codes["D1"], "ZZZZ")]
check("codes sent before the seals are open: same answer, free",
      len({r["message"] for r in replies}) == 1 and all(r["result"] == "sealed" for r in replies) and replies[-1]["state"]["penalties"] == 0, str(replies[0]))
check("empty word refused", post(A, "seal", {"word": " "})[0] == 422)
st, r = post(A, "seal", {"word": "WRONG"})
check("wrong word costs 3", r["result"] == "garbled" and r["state"]["penalties"] == 3 and r["state"]["clue"]["seal"] == 1, str(r))
check("team A opens both word seals", play_seals(A, sA, 0))
check("no word fits the last seal", post(A, "seal", {"word": "X"})[0] == 409)
st, r = post(A, "scan", {"code": rc[1]})
check("later beacon on own route = weak, -10", r["result"] == "weak" and r["state"]["penalties"] == 13, str(r))
st, r = post(A, "scan", {"code": codes["D1"]})
check("decoy = static, -15", r["result"] == "decoy" and r["state"]["penalties"] == 28, str(r))
st, r = post(A, "scan", {"code": codes["G"]})
check("ghost room early = no penalty", r["result"] == "weak" and r["state"]["penalties"] == 28, str(r))
not_mine = next(codes[f"B{n}"] for n in range(1, 21) if codes[f"B{n}"] not in rc)
st, r = post(A, "scan", {"code": not_mine})
check("third miss jams the signal", "jammed" in r["message"] and r["state"]["jam_seconds"] > 40, str(r))
check("scanning while jammed is refused", post(A, "scan", {"code": rc[0]})[0] == 429)
st, s = call("GET", "/api/ghost/state", headers=A["auth"])
check("score never below 0", s["score"] == 0, str(s["score"]))

# --- Team B: full run with hints, repeat, final
B = teams[1]; rc, sB = route_codes(B)
x = sB["seals"][0]
st, s = post(B, "hint")
check("seal 1 hint gives the light's word", x["light"] in s["clue"]["hints"][0]["text"] and s["clue"]["hints_left"] == 0, str(s))
check("no 2nd hint on seal 1", post(B, "hint")[0] == 409)
post(B, "seal", {"word": x["light"]})
post(B, "hint"); st, s = post(B, "hint")
check("seal 2 hints: method, then the word", [h["text"] for h in s["clue"]["hints"]][1] == x["word"] and s["clue"]["hints_left"] == 0)
post(B, "seal", {"word": x["word"]})
for i in range(3): st, s = post(B, "hint")
check("seal 3 hints: method, plain riddle, exact spot",
      st == 200 and len(s["clue"]["hints"]) == 3 and places["beacons"][sB["route"][0] - 1]["name"] in s["clue"]["hints"][2]["text"], str(s.get("clue")))
check("no 4th hint", post(B, "hint")[0] == 409)
st, r = post(B, "scan", {"code": rc[0].lower()})
check("beacon 1 found with every hint = 5 (lower case works)", r["result"] == "found" and r["points"] == 5, str(r))
check("beacon 1 gives its words", r["fragments"] == sB["given"][0] and r["state"]["step"] == 1)
check("team B opens the seals of place 2", play_seals(B, sB, 1))
st, r = post(B, "scan", {"code": rc[0]})
check("re-scan of a found beacon = repeat, no penalty", r["result"] == "repeat" and r["state"]["penalties"] == 0, str(r))
for k in range(1, 3):
    if k > 1: check(f"team B opens the seals of place {k + 1}", play_seals(B, sB, k))
    st, r = post(B, "scan", {"code": rc[k]})
    check(f"beacon {k + 1} found", r["result"] == "found" and r["points"] == 60, str(r))
check("after 3 beacons: find the ghost room", r["state"]["phase"] == "ghost" and r["state"]["clue"]["is_ghost"])
check("the Ghost Room is sealed too", post(B, "scan", {"code": codes["G"]})[1]["result"] == "sealed")
check("team B opens the seals of the Ghost Room", play_seals(B, sB, 3))
st, r = post(B, "scan", {"code": codes["G"]})
check("ghost room reached, 60", r["result"] == "ghost" and r["points"] == 60 and r["state"]["phase"] == "final" and r["state"]["step"] == 4, str(r))
check("fragments are all 8 message words", sorted(r["state"]["fragments"]) == sorted(sB["words"]))
st, r = post(B, "final", {"words": list(reversed(sB["words"]))})
check("wrong order rejected", st == 200 and r["correct"] is False)
st, s = post(B, "hint")
check("final hint 1 reveals first and last word",
      st == 200 and {x["pos"] for x in s["final"]["revealed"]} == {1, 8}, str(s.get("final")))
st, r = post(B, "final", {"words": sB["words"]})
check("right order finishes", r["correct"] and r["state"]["finished"], str(r))
exp = 5 + 3 * 60 + (80 - 10 - 10) + r["state"]["bonus"]
check("score adds up", r["state"]["score"] == exp, f"{r['state']['score']} != {exp}")
check("speed bonus is 80 when quick, best possible 400", r["state"]["bonus"] == 80 and r["state"]["max_score"] == 400)
dash = call("GET", "/api/dashboard")[1]
row = next(x for x in dash["teams"] if x["code"] == B["code"])
r8 = next(x for x in row["rounds"] if x["round"] == 8)
check("TV shows 4/4 SIG and completed", (r8["done"], r8["total"], r8["unit"], r8["status"]) == (4, 4, "SIG", "completed"), str(r8))
check("TV score matches", r8["score"] == exp)
check("scans after finishing do nothing", post(B, "scan", {"code": rc[0]})[1]["result"] == "done")

# --- Team C: unknown codes jam
C = teams[2]
play_seals(C, route_codes(C)[1], 0)
for i in range(5):
    st, r = call("POST", "/api/ghost/scan", {"code": f"ZZ{i}Q"}, C["auth"])
check("5 unknown codes jam", "jammed" in r["message"], str(r))

# --- admin test account skips through
st, lg = call("POST", "/api/login", {"username": "admin", "password": "admin"})
AD = {"Authorization": "Bearer " + lg["token"]}
call("PUT", "/api/admin/rounds/8", {"status": "closed"}, ADMIN)
st, s = call("POST", "/api/ghost/admin/set/4", headers=AD)
check("admin picks a route even when closed", st == 200 and s["set_no"] == 4)
st, r = call("POST", "/api/ghost/seal", {"word": ""}, AD)
check("admin opens a seal with nothing typed", r["result"] == "seal")
for i in range(5):
    st, r = call("POST", "/api/ghost/admin/skip", headers=AD)
    if r["state"]["finished"]:
        break
check("admin skip reaches the end in 5 skips", r["state"]["finished"], str(r)[:200])
st, r = call("POST", "/api/ghost/scan", {"code": rc[0]}, teams[3]["auth"])
check("closed round refuses team scans", st == 409)

# --- organiser endpoints
st, h = call("GET", "/api/admin/ghost/stickers?base=https://abc-def.trycloudflare.com", headers=ADMIN, raw=True)
check("sticker sheet has 25 QR codes", st == 200 and h.count("<svg") == 25, str(st))
check("sticker sheet lists every code", all(c in h for c in codes.values()))
st, h = call("GET", "/api/admin/ghost/stickers?base=javascript:alert(1)", headers=ADMIN)
check("bad base address refused", st == 422)
st, h = call("GET", "/api/admin/ghost/stickers?base=https://x.y", raw=True)
check("sticker sheet needs organiser key", st == 403)
req = urllib.request.Request(BASE + "/api/admin/ghost/stickers.pdf?base=https://abc-def.trycloudflare.com", headers=ADMIN)
with urllib.request.urlopen(req, timeout=30) as resp:
    pdf = resp.read(); ctype = resp.headers.get("Content-Type", "")
check("sticker PDF is a 2-page A4 PDF", pdf.startswith(b"%PDF") and b"/Count 2" in pdf and b"595.28 841.89" in pdf and "pdf" in ctype)
check("sticker PDF lists every code", all(c.encode() in pdf for c in codes.values()))
st, b2 = call("GET", "/api/admin/ghost/stickers.pdf?base=https://x.y")
check("sticker PDF needs organiser key", st == 403)
for path, n_pages, has_codes in (("place-stickers", 1, False), ("qr-list", 5, True)):
    url = f"/api/admin/ghost/{path}.pdf?base="
    req = urllib.request.Request(BASE + url + "http://192.168.0.153:8081", headers=ADMIN)
    with urllib.request.urlopen(req) as resp:
        pdf = resp.read()
    check(f"{path} PDF has {n_pages} page(s)", pdf.startswith(b"%PDF") and b"/Count %d " % n_pages in pdf)
    check(f"{path} PDF {'lists' if has_codes else 'never prints'} the codes",
          all((c.encode() in pdf) == has_codes for c in codes.values()))
    check(f"{path} PDF needs organiser key", call("GET", url + "https://x.y")[0] == 403)
    check(f"{path} PDF refuses a bad address", call("GET", url + "javascript:alert(1)", headers=ADMIN)[0] == 422)
st, k = call("GET", "/api/admin/ghost/key", headers=ADMIN)
check("answer key has 10 routes", st == 200 and len(k["sets"]) == 10)
st, h = call("GET", "/api/admin/ghost-console", raw=True)
check("console page served", st == 200 and "Ghost Signal" in h)
st, o = call("GET", "/api/admin/overview", headers=ADMIN)
check("admin overview lists round 8", any(r["number"] == 8 for r in o["rounds"]))
st, r = call("POST", "/api/admin/reset", {"scope": "round", "round": 8, "confirm": "RESET"}, ADMIN)
check("round 8 reset works", st == 200)
st, s = call("GET", "/api/ghost/state", headers=B["auth"])
check("after reset team is back at intro", not s["started"])

print()
print("ALL PASS" if not fails else f"{len(fails)} FAILED: {fails}")
sys.exit(1 if fails else 0)
