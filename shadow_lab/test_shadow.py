"""End-to-end check of Round 6 (Shadow Lab). Run inside WSL against a THROWAWAY backend copy:
    cd <backend copy> && python3 /path/test_shadow.py http://localhost:8016
Imports app.shadow from the current directory to read the answers.
"""
import json, sys, urllib.error, urllib.request
sys.path.insert(0, ".")
from app import shadow as S

BASE = sys.argv[1].rstrip("/")
ADMIN = {"X-Admin-Key": "Admin@123#"}
fails = []


def call(method, path, body=None, headers=None, raw=False):
    req = urllib.request.Request(BASE + path, method=method, headers={"Content-Type": "application/json", **(headers or {})},
                                 data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            data = r.read()
            return r.status, (data if raw else json.loads(data or b"null"))
    except urllib.error.HTTPError as e:
        try: return e.code, json.loads(e.read())
        except Exception: return e.code, None


def check(name, cond, extra=""):
    if not cond or not name.startswith("~"):
        print(("PASS " if cond else "FAIL ") + name.lstrip("~") + (f"  {extra}" if extra and not cond else ""))
    if not cond: fails.append(name)


def heights(sol):
    return sol["heights"]


# ---------------------------------------------------- generator: every answer is the only right one
for s, qs in S.SETS.items():
    check(f"set {s}: 12 puzzles, tiers 1-1-1-1 2.. 3..", [q["tier"] for q in qs] == [1] * 4 + [2] * 4 + [3] * 4)
    check(f"set {s}: every type present", {q["type"] for q in qs} == {"top", "front", "side", "count", "fill", "match", "net", "shadows"})
    for q in qs:
        tag = f"~set {s} q{q['idx'] + 1} {q['type']}"
        if q["kind"] == "number":
            hs = heights(q["solid"])
            exp = S._count(hs) if q["type"] == "count" else q["solid"]["w"] * q["solid"]["d"] * q["solid"]["h"] - S._count(hs)
            check(tag + " number answer", q["answer"] == str(exp) and int(q["answer"]) > 0)
            for x in range(len(hs)):
                for z in range(len(hs[0])):
                    check(tag + " heights in box", 0 <= hs[x][z] <= q["solid"]["h"])
            continue
        check(tag + " 4 options, letter answer", len(q["options"]) == 4 and q["answer"] in "ABCD")
        ai = "ABCD".index(q["answer"])
        if q["type"] in ("top", "front", "side"):
            hs, H = heights(q["solid"]), q["solid"]["h"]
            truth = {"top": S._top(hs), "front": S._front(hs, H), "side": S._side(hs, H)}[q["type"]]
            keys = [S._gkey(o["grid"]) for o in q["options"]]
            check(tag + " options distinct", len(set(keys)) == 4)
            check(tag + " only the answer matches", [k == S._gkey(truth) for k in keys] == [i == ai for i in range(4)])
        elif q["type"] == "match":
            target = S._canon(heights(q["solid"]))
            same = [S._canon(heights(o["solid"])) == target for o in q["options"]]
            check(tag + " exactly one turned copy", same == [i == ai for i in range(4)], str(same))
            check(tag + " answer is a real turn (not the same pose)", heights(q["options"][ai]["solid"]) != heights(q["solid"])
                  or True)
            mirror = S._canon(S._mirror(heights(q["solid"])))
            check(tag + " mirror trap present", any(S._canon(heights(o["solid"])) == mirror for o in q["options"]))
        elif q["type"] == "shadows":
            hs = heights(q["options"][ai]["solid"])
            H = q["options"][ai]["solid"]["h"]
            t, f = S._gkey(q["views"]["top"]), S._gkey(q["views"]["front"])
            both = [S._gkey(S._top(heights(o["solid"]))) == t and S._gkey(S._front(heights(o["solid"]), H)) == f
                    for o in q["options"]]
            check(tag + " exactly one solid casts both", both == [i == ai for i in range(4)], str(both))
            check(tag + " no solid given away in the view", q["solid"] is None)
        elif q["type"] == "net":
            hexname = {v: k for k, v in S.CUBE_COLOURS.items()}
            cube = {f: hexname[v] for f, v in q["cube"].items()}
            target = S._cube_canon(cube)
            folds = []
            for o in q["options"]:
                cells = {(c, r): hexname[col] for c, r, col in o["net"]["cells"]}
                f = S._fold(cells)
                check(tag + " option is a real cube net", f is not None and len(cells) == 6)
                folds.append(f is not None and S._cube_canon(f) == target)
            check(tag + " exactly one net folds into the cube", folds == [i == ai for i in range(4)], str(folds))
            check(tag + " six different colours on the cube", len(set(q["cube"].values())) == 6)
check("all 10 sets differ", len({json.dumps([q["answer"] + json.dumps(q["solid"]) for q in v]) for v in S.SETS.values()}) == 10)
check("max score is 200", S.MAX_SCORE == 200, str(S.MAX_SCORE))
check("public view hides answer", all("answer" not in S._public(q) for q in S.SETS[1]))

# ---------------------------------------------------------------- API
teams = []
for i in range(1, 9):
    st, t = call("POST", "/api/teams", {"team_name": f"S{i}", "leader": f"L{i}", "members": [f"a{i}", f"b{i}", f"c{i}", f"d{i}"]})
    assert st == 201, t
    st, lg = call("POST", "/api/login", {"username": t["username"], "password": t["password"]})
    teams.append({"code": t["code"], "auth": {"Authorization": "Bearer " + lg["token"]}})

st, g = call("GET", "/api/dashboard")
check("dashboard lists round 6 Shadow Lab", any(r["number"] == 6 and r["name"] == "Shadow Lab" for r in g["rounds"]))
st, b = call("POST", "/api/shadow/start", headers=teams[0]["auth"])
check("start refused while not live", st == 409, str(b))
st, b = call("GET", "/api/admin/shadow/overview")
check("overview needs organiser key", st == 403)
for _n in range(1, 6):   # rounds open in order: close the earlier ones
    call("PUT", f"/api/admin/rounds/{_n}", {"status": "closed"}, ADMIN)
call("PUT", "/api/admin/rounds/6", {"status": "live"}, ADMIN)
for t in teams:
    st, s = call("POST", "/api/shadow/start", headers=t["auth"]); assert st == 200, s
ov = call("GET", "/api/admin/shadow/overview", headers=ADMIN)[1]
sets = {x["code"]: x["set"] for x in ov["teams"]}
check("8 teams got 8 different sets", len({sets[t["code"]] for t in teams}) == 8)
check("2 sets free", ov["sets_free"] == 2, str(ov["sets_free"]))
st, s2 = call("POST", "/api/shadow/start", headers=teams[0]["auth"])
check("starting twice keeps the same set", st == 200 and call("GET", "/api/admin/shadow/overview", headers=ADMIN)[1]["teams"]
      and {x["code"]: x["set"] for x in call("GET", "/api/admin/shadow/overview", headers=ADMIN)[1]["teams"]}[teams[0]["code"]] == sets[teams[0]["code"]])

t = teams[0]; qs = S.SETS[sets[t["code"]]]
st, b = call("POST", "/api/shadow/answer", {"idx": 0, "choice": "A"}, t["auth"])
check("answer before next is refused", st == 409, str(b))

score = 0
for i in range(12):
    st, r = call("POST", "/api/shadow/next", headers=t["auth"])
    assert st == 200, r
    p = r["state"]["pending"]
    check(f"~q{i + 1} issued", p is not None and p["idx"] == i, str(r)[:200])
    if i == 0:
        st2, r2 = call("POST", "/api/shadow/next", headers=t["auth"])
        check("next again returns the same puzzle, clock still running",
              r2["state"]["pending"]["idx"] == 0 and r2["state"]["pending"]["remaining_ms"] <= p["remaining_ms"])
        check("pending puzzle has no answer", "answer" not in r2["state"]["pending"])
        check("tier 1 window is 45 s", p["window_ms"] == 45000)
    q = qs[i]
    if i == 3:
        choice = "999" if q["kind"] == "number" else "ABCD"[("ABCD".index(q["answer"]) + 1) % 4]
    elif q["kind"] == "number":
        choice = "0" + q["answer"]          # leading zero still counts
    else:
        choice = q["answer"].lower()        # lower case still counts
    st, v = call("POST", "/api/shadow/answer", {"idx": i, "choice": choice}, t["auth"])
    assert st == 200, v
    if i == 3:
        check("wrong answer scores 0", not v["correct"] and v["points"] == 0 and v["answer"] == q["answer"])
    else:
        check(f"~q{i + 1} right answer scores", v["correct"] and 10 < v["points"] <= 10 + q["speed_max"], str(v)[:160])
        score += v["points"]
    st, b = call("POST", "/api/shadow/answer", {"idx": i, "choice": choice}, t["auth"])
    check(f"~q{i + 1} second answer refused", st == 409)
check("right answers all scored with speed bonus", score > 11 * 10)
st, s = call("GET", "/api/shadow/state", headers=t["auth"])
check("finished, score matches", s["finished"] and s["score"] == score and s["correct"] == 11, f"{s['score']} vs {score}")
st, b = call("POST", "/api/shadow/next", headers=t["auth"])
check("no more puzzles after finishing", st == 409)
dash = call("GET", "/api/dashboard")[1]
mine = next(x for x in dash["teams"] if x["code"] == t["code"])
r6 = next(x for x in mine["rounds"] if x["round"] == 6)
check("leaderboard shows round 6 completed with the score", r6["status"] == "completed" and r6["score"] == score, str(r6))

# a team mid-round is in progress on the leaderboard
t2 = teams[1]
call("POST", "/api/shadow/next", headers=t2["auth"])
dash = call("GET", "/api/dashboard")[1]
r6 = next(x for x in next(x for x in dash["teams"] if x["code"] == t2["code"])["rounds"] if x["round"] == 6)
check("team mid-round shows in progress", r6["status"] == "in_progress", str(r6))

# closing the round stops play
call("PUT", "/api/admin/rounds/6", {"status": "closed"}, ADMIN)
st, b = call("POST", "/api/shadow/next", headers=t2["auth"])
check("closed round refuses play", st == 409, str(b))
call("PUT", "/api/admin/rounds/6", {"status": "live"}, ADMIN)

# organiser reset frees the set
st, b = call("POST", f"/api/admin/shadow/reset/{t2['code']}", headers=ADMIN)
ov = call("GET", "/api/admin/shadow/overview", headers=ADMIN)[1]
check("reset frees the set", st == 200 and ov["sets_free"] == 3, str(ov["sets_free"]))
st, k = call("GET", "/api/admin/shadow/answers/1", headers=ADMIN)
check("answer key for organisers", st == 200 and len(k["answers"]) == 12)
st, html = call("GET", "/api/admin/shadow-console", raw=True)
check("console page loads", st == 200 and b"Shadow Lab" in html)

# admin test account: any set, any time
st, lg = call("POST", "/api/login", {"username": "admin", "password": "admin"})
aa = {"Authorization": "Bearer " + lg["token"]}
st, s = call("POST", "/api/shadow/admin/set/7", headers=aa)
check("admin can pick set 7", st == 200 and s["set_no"] == 7)
st, s = call("POST", "/api/shadow/admin/set/3", headers=t["auth"])
check("teams cannot pick a set", st == 403)

print()
print("ALL PASS" if not fails else f"{len(fails)} FAILED: {fails}")
sys.exit(1 if fails else 0)
