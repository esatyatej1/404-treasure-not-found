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


def decrypt(kind, text, set_no, k, key):
    if kind == "caesar": return unshift(text, ghost._caesar_shift(set_no, k))
    if kind == "atbash_shift": return ghost._atbash(unshift(text, k + 1))
    if kind == "vigenere": return unvig(text, key)
    if kind == "rail": return unrail(text)
    if kind == "polybius":
        return " ".join("".join(ghost.POLY[(int(p[0]) - 1) * 5 + int(p[1]) - 1] for p in w.split()) for w in text.split(" / "))
    if kind == "numbers": return " ".join("".join(AL[26 - int(x)] for x in w.split("-")) for w in text.split(" / "))
    if kind == "morse_swap":
        sw = str.maketrans(".-", "-.")
        return " ".join("".join(MORSE_BACK[x.translate(sw)] for x in w.split()) for w in text.split(" / "))
    if kind == "rot13_rev": return " ".join(ghost._shift(w[::-1], 13) for w in text.split())


places = json.load(open("data/ghost/locations.json"))
codes = json.load(open("data/ghost/codes.json"))
riddles = [b["riddle"] for b in places["beacons"]]
bad = 0
for n, s in ghost.SETS.items():
    for k in range(ghost.N_STEPS + 1):
        riddle = riddles[s["route"][k] - 1] if k < ghost.N_STEPS else places["ghost_room"]["riddle"]
        key = "GHOST" if k == 0 else s["words"][s["order"][k - 1]]
        enc = ghost.encrypt(s["ciphers"][k], riddle, n, k, key)[0]
        want = ghost.plain(riddle).replace("J", "I") if s["ciphers"][k] == "polybius" else ghost.plain(riddle)
        got = decrypt(s["ciphers"][k], enc, n, k, key)
        if s["ciphers"][k] == "rail":
            want = want.replace(" ", "")
        if got != want:
            bad += 1
            print("   cannot undo", n, k, s["ciphers"][k], got, "!=", want)
check("every riddle of every route decrypts back (90 riddles)", bad == 0)
check("each route meets all 8 ciphers", all(len(set(s["ciphers"][:8])) == 8 for s in ghost.SETS.values()))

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
    return [codes[f"B{n}"] for n in s["route"]], s


# --- Team A: hidden answers, wrong scans, decoys, jam
A = teams[0]; rc, sA = route_codes(A)
st, s = call("GET", "/api/ghost/state", headers=A["auth"])
blob = json.dumps(s)
check("state shows riddle 1 encrypted", s["phase"] == "hunt" and s["clue"]["n"] == 1 and s["clue"]["text"])
check("state hides place names and codes",
      not any(p["name"] in blob for p in places["beacons"]) and not any(c in blob for c in codes.values()))
check("state hides the message", not any(w in blob for w in sA["words"] if len(w) > 3))
other = next(c for c in rc[1:] if c != rc[0])
st, r = call("POST", "/api/ghost/scan", {"code": other}, A["auth"])
check("later beacon on own route = weak, -3", r["result"] == "weak" and r["state"]["penalties"] == 3, str(r))
st, r = call("POST", "/api/ghost/scan", {"code": codes["D1"]}, A["auth"])
check("decoy = static, -15", r["result"] == "decoy" and r["state"]["penalties"] == 18, str(r))
st, r = call("POST", "/api/ghost/scan", {"code": codes["G"]}, A["auth"])
check("ghost room early = no penalty", r["result"] == "weak" and r["state"]["penalties"] == 18, str(r))
not_mine = next(codes[f"B{n}"] for n in range(1, 21) if codes[f"B{n}"] not in rc)
st, r = call("POST", "/api/ghost/scan", {"code": not_mine}, A["auth"])
check("third wrong scan jams the signal", "jammed" in r["message"] and r["state"]["jam_seconds"] > 40, str(r))
st, r = call("POST", "/api/ghost/scan", {"code": rc[0]}, A["auth"])
check("scanning while jammed is refused", st == 429, str(r))
st, s = call("GET", "/api/ghost/state", headers=A["auth"])
check("score never below 0", s["score"] == 0, str(s["score"]))

# --- Team B: full run with hints, repeat, final
B = teams[1]; rc, sB = route_codes(B)
for i in range(3):
    st, s = call("POST", "/api/ghost/hint", headers=B["auth"])
check("3 hints served: method, plain riddle, exact spot",
      st == 200 and len(s["clue"]["hints"]) == 3 and places["beacons"][sB["route"][0] - 1]["name"] in s["clue"]["hints"][2], str(s.get("clue")))
st, b = call("POST", "/api/ghost/hint", headers=B["auth"])
check("no 4th hint", st == 409)
st, r = call("POST", "/api/ghost/scan", {"code": rc[0].lower()}, B["auth"])
check("beacon 1 found (lower-case typed code works)", r["result"] == "found" and r["points"] == 5, str(r))
check("fragment is the right word", r["fragment"] == sB["words"][sB["order"][0]])
st, s = call("GET", "/api/ghost/state", headers=B["auth"])
check("riddle 2 uses the newest fragment as Vigenere key when it is Vigenere",
      sB["ciphers"][1] != "vigenere" or "newest fragment" in s["clue"]["cipher"])
st, r = call("POST", "/api/ghost/scan", {"code": rc[0]}, B["auth"])
check("re-scan of a found beacon = repeat, no penalty", r["result"] == "repeat" and r["state"]["penalties"] == 0, str(r))
for k in range(1, 8):
    st, r = call("POST", "/api/ghost/scan", {"code": rc[k]}, B["auth"])
    check(f"beacon {k + 1} found", r["result"] == "found" and r["points"] == 30, str(r))
check("after 8 beacons: find the ghost room", r["state"]["phase"] == "ghost" and r["state"]["clue"]["is_ghost"])
st, r = call("POST", "/api/ghost/scan", {"code": codes["G"]}, B["auth"])
check("ghost room reached", r["result"] == "ghost" and r["state"]["phase"] == "final", str(r))
check("fragments are all 8 message words", sorted(r["state"]["fragments"]) == sorted(sB["words"]))
st, r = call("POST", "/api/ghost/final", {"words": list(reversed(sB["words"]))}, B["auth"])
check("wrong order rejected", st == 200 and r["correct"] is False)
st, s = call("POST", "/api/ghost/hint", headers=B["auth"])
check("final hint 1 reveals first and last word",
      st == 200 and {x["pos"] for x in s["final"]["revealed"]} == {1, 8}, str(s.get("final")))
st, r = call("POST", "/api/ghost/final", {"words": sB["words"]}, B["auth"])
check("right order finishes", r["correct"] and r["state"]["finished"], str(r))
exp = 5 + 7 * 30 + (80 - 10 - 10) + r["state"]["bonus"]
check("score adds up", r["state"]["score"] == exp, f"{r['state']['score']} != {exp}")
check("speed bonus is 80 when quick", r["state"]["bonus"] == 80)
dash = call("GET", "/api/dashboard")[1]
row = next(x for x in dash["teams"] if x["code"] == B["code"])
r8 = next(x for x in row["rounds"] if x["round"] == 8)
check("TV shows 9/9 SIG and completed", (r8["done"], r8["total"], r8["unit"], r8["status"]) == (9, 9, "SIG", "completed"), str(r8))
check("TV score matches", r8["score"] == exp)
st, r = call("POST", "/api/ghost/scan", {"code": rc[0]}, B["auth"])
check("scans after finishing do nothing", r["result"] == "done")

# --- Team C: unknown codes jam
C = teams[2]
for i in range(5):
    st, r = call("POST", "/api/ghost/scan", {"code": f"ZZ{i}Q"}, C["auth"])
check("5 unknown codes jam", "jammed" in r["message"], str(r))

# --- admin test account skips through
st, lg = call("POST", "/api/login", {"username": "admin", "password": "admin"})
AD = {"Authorization": "Bearer " + lg["token"]}
call("PUT", "/api/admin/rounds/8", {"status": "closed"}, ADMIN)
st, s = call("POST", "/api/ghost/admin/set/4", headers=AD)
check("admin picks a route even when closed", st == 200 and s["set_no"] == 4)
for i in range(10):
    st, r = call("POST", "/api/ghost/admin/skip", headers=AD)
    if r["state"]["finished"]:
        break
check("admin skip reaches the end in 10 skips", r["state"]["finished"], str(r)[:200])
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
