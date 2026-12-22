"""End-to-end check of Round 2 (Hidden Clue Images) against a running backend.

Use a THROWAWAY backend (own copy of the DB), because this registers 8 teams:
    python spot_hunt/test_spot.py http://localhost:8011
"""
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

BASE = sys.argv[1].rstrip("/") if len(sys.argv) > 1 else "http://localhost:8011"
ADMIN = {"X-Admin-Key": "Admin@123#"}
SETS = {s["set"]: s for s in json.loads((Path(__file__).parent / "out" / "sets.json").read_text())["sets"]}
fails = []


def call(method, path, body=None, headers=None, raw=False):
    req = urllib.request.Request(BASE + path, method=method, headers={"Content-Type": "application/json", **(headers or {})},
                                 data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            data = r.read()
            return r.status, (data if raw else json.loads(data or b"null")), {k.title(): v for k, v in r.headers.items()}
    except urllib.error.HTTPError as e:
        data = e.read()
        try:
            return e.code, json.loads(data), {}
        except Exception:
            return e.code, data, {}


def check(name, cond, extra=""):
    print(("PASS " if cond else "FAIL ") + name + (f"  {extra}" if extra and not cond else ""))
    if not cond:
        fails.append(name)


teams = []
for i in range(1, 9):
    st, t, _ = call("POST", "/api/teams", {"team_name": f"Team {i}", "leader": f"L{i}", "members": [f"M{i}a", f"M{i}b", f"M{i}c", f"M{i}d"]})
    assert st == 201, t
    st, lg, _ = call("POST", "/api/login", {"username": t["username"], "password": t["password"]})
    teams.append({"code": t["code"], "auth": {"Authorization": "Bearer " + lg["token"]}, "token": lg["token"]})

st, body, _ = call("POST", "/api/spot/start", headers=teams[0]["auth"])
check("start refused while round is not live", st == 409, str(body))
check("round 2 is named Hidden Clue Images", call("GET", "/api/dashboard")[1]["rounds"][1]["name"] == "Hidden Clue Images")

for _n in range(1, 2):   # rounds open in order: close the earlier ones
    call("PUT", f"/api/admin/rounds/{_n}", {"status": "closed"}, ADMIN)
check("organiser can open round 2", call("PUT", "/api/admin/rounds/2", {"status": "live"}, ADMIN)[0] == 200)
for t in teams:
    st, s, _ = call("POST", "/api/spot/start", headers=t["auth"])
    assert st == 200, s
ov = call("GET", "/api/admin/spot/overview", headers=ADMIN)[1]
sets_of = {x["code"]: x["set"] for x in ov["teams"]}
seen = [sets_of[t["code"]] for t in teams]
check("8 teams got 8 different sets", len(set(seen)) == 8, str(seen))
check("2 sets still free", ov["sets_free"] == 2)
for t in teams:
    t["set"] = SETS[sets_of[t["code"]]]
words = [t["set"]["plate1"]["word"] for t in teams] + [t["set"]["plate2"]["answer"] for t in teams] + \
        [t["set"]["plate3"]["code"] for t in teams]
check("no answer is shared between any two teams", len(set(words)) == len(words))

t0 = teams[0]
p1 = t0["set"]["plate1"]
st0 = call("GET", "/api/spot/state", headers=t0["auth"])[1]
blob = json.dumps(st0)
check("state hides the word, diffs and cipher", p1["word"] not in blob and t0["set"]["plate2"]["answer"] not in blob
      and '"diffs"' not in blob and t0["set"]["plate3"]["code"] not in blob)
check("plate 1 shows empty slots", st0["slots"] == [None] * 6 and st0["found"] == [])

# images / unlock order
for name, want in (("p1a", 200), ("p1b", 200), ("p2", 403), ("p3", 403)):
    st, data, h = call("GET", f"/api/spot/image/{name}?token={t0['token']}", raw=True)
    check(f"image {name} -> {want}", st == want, str(st))
    if want == 200:
        check(f"image {name} is a png", h.get("Content-Type", "").startswith("image/png") and len(data) > 20000)
check("images need a login", call("GET", "/api/spot/image/p1a?token=nope", raw=True)[0] == 401)

# taps: empty space -> miss, real difference -> hit (needs tolerance), repeat -> known
def far_point(p):
    for x in (0.03, 0.97, 0.5):
        for y in (0.04, 0.96, 0.5):
            if all(((x - d["cx"]) * p["w"]) ** 2 + ((y - d["cy"]) * p["h"]) ** 2 > (d["r"] + 80) ** 2 for d in p["diffs"]):
                return x, y
    raise SystemExit("no empty corner")


fx, fy = far_point(p1)
st, r, _ = call("POST", "/api/spot/tap", {"x": fx, "y": fy}, t0["auth"])
check("tap on empty space is a miss", r["result"] == "miss")
d0 = p1["diffs"][0]
st, r, _ = call("POST", "/api/spot/tap", {"x": d0["cx"], "y": d0["cy"]}, t0["auth"])
check("tap on a difference is a hit", r["result"] == "hit" and len(r["state"]["found"]) == 1)
check("hit never leaks other differences", len(json.dumps(r["state"]).split('"cx"')) == 2)
st, r, _ = call("POST", "/api/spot/tap", {"x": d0["cx"], "y": d0["cy"]}, t0["auth"])
check("tapping a found one again is 'known'", r["result"] == "known")
st, r, _ = call("POST", "/api/spot/tap", {"x": 1.5, "y": 0.2}, t0["auth"])
check("tap outside 0..1 is rejected", st == 422)

# 10 misses in a row lock tapping
for _ in range(10):
    st, r, _ = call("POST", "/api/spot/tap", {"x": fx, "y": fy}, t0["auth"])
check("10 empty taps lock tapping", r["state"]["lock_seconds"] > 0, str(r["state"]["lock_seconds"]))
st, r, _ = call("POST", "/api/spot/tap", {"x": d0["cx"], "y": d0["cy"]}, t0["auth"])
check("locked team gets 429 on taps", st == 429)

# team 2: find everything, wrong word, hint, solve -> exact points
t1 = teams[1]
q1 = t1["set"]["plate1"]
for d in q1["diffs"]:
    call("POST", "/api/spot/tap", {"x": d["cx"], "y": d["cy"]}, t1["auth"])
s = call("GET", "/api/spot/state", headers=t1["auth"])[1]
check("all 8 differences found", len(s["found"]) == 8)
check("letters fill the slots left to right", "".join(s["slots"]) == q1["word"], str(s["slots"]))
check("decoys carry no letter", sum(1 for f in s["found"] if f["letter"] is None) == 2)
st, r, _ = call("POST", "/api/spot/answer", {"answer": "WRONGS"}, t1["auth"])
check("wrong word rejected", r["correct"] is False)
s = call("POST", "/api/spot/hint", headers=t1["auth"])[1]
check("hint 1 gives quarter counts", len(s["hints"]) == 1 and "top-left" in s["hints"][0])
st, r, _ = call("POST", "/api/spot/answer", {"answer": " " + q1["word"].lower() + " "}, t1["auth"])
check("plate 1 solved (case-insensitive)", r["correct"] is True and r["state"]["plate"] == 2)
check("plate 1 points = 120 - 10 hint - 2 wrong", r["points"] == 108, str(r["points"]))
for name, want in (("p2", 200), ("p3", 403)):
    check(f"after plate 1: {name} -> {want}", call("GET", f"/api/spot/image/{name}?token={t1['token']}", raw=True)[0] == want)
st, r, _ = call("POST", "/api/spot/tap", {"x": 0.5, "y": 0.5}, t1["auth"])
check("no tapping once plate 1 is solved", st == 409)

# team 3 solves everything
t2 = teams[2]
q = t2["set"]
for d in q["plate1"]["diffs"]:
    call("POST", "/api/spot/tap", {"x": d["cx"], "y": d["cy"]}, t2["auth"])
r = call("POST", "/api/spot/answer", {"answer": q["plate1"]["word"]}, t2["auth"])[1]
check("plate 1 full marks (120)", r["points"] == 120, str(r["points"]))
st, r, _ = call("POST", "/api/spot/answer", {"answer": q["plate1"]["word"]}, t2["auth"])
check("plate-1 word is wrong for plate 2", r["correct"] is False)
r = call("POST", "/api/spot/answer", {"answer": q["plate2"]["answer"]}, t2["auth"])[1]
check("plate 2 solved (100 - 2 for the wrong try)", r["correct"] and r["points"] == 98, str(r))
check("plate 3 image opens", call("GET", f"/api/spot/image/p3?token={t2['token']}", raw=True)[0] == 200)
r = call("POST", "/api/spot/answer", {"answer": q["plate3"]["code"]}, t2["auth"])[1]
fin = r["state"]
check("round finishes", fin["finished"] and fin["plate"] == 4)
check("score = 318 + speed bonus", fin["score"] == 318 + fin["bonus"] and fin["bonus"] > 90, str(fin["score"]))
dash = call("GET", "/api/dashboard")[1]
row = next(x for x in dash["teams"] if x["code"] == t2["code"])
r2 = next(p for p in row["rounds"] if p["round"] == 2)
check("leaderboard: round 2 completed with score", r2["status"] == "completed" and r2["score"] == fin["score"], str(r2))
row0 = next(x for x in dash["teams"] if x["code"] == t0["code"])
check("in-progress team shows in_progress", next(p for p in row0["rounds"] if p["round"] == 2)["status"] == "in_progress")
check("finished team cannot answer again", call("POST", "/api/spot/answer", {"answer": "x"}, t2["auth"])[0] == 409)

# reset + admin
call("POST", f"/api/admin/spot/reset/{t2['code']}", headers=ADMIN)
ov = call("GET", "/api/admin/spot/overview", headers=ADMIN)[1]
check("reset returns the set to the pool", ov["sets_free"] == 3, str(ov["sets_free"]))
check("admin endpoints need the key", call("GET", "/api/admin/spot/overview")[0] == 403)
check("console page loads", call("GET", "/api/admin/spot-console", raw=True)[0] == 200)

# the test account picks any set
st, lg, _ = call("POST", "/api/login", {"username": "admin", "password": "admin"})
if st == 200:
    ah = {"Authorization": "Bearer " + lg["token"]}
    s = call("POST", "/api/spot/admin/set/4", headers=ah)[1]
    check("admin test account can pick set 4", s["set_no"] == 4 and s["started"])
    check("normal team cannot pick a set", call("POST", "/api/spot/admin/set/4", headers=t0["auth"])[0] == 403)

print("\nALL PASSED" if not fails else f"\n{len(fails)} FAILED: {fails}")
sys.exit(1 if fails else 0)
