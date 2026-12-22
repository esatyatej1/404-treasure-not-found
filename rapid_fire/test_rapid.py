"""End-to-end check of Round 5 (Rapid Fire Gauntlet). Run inside WSL against a THROWAWAY backend copy:
    cd <backend copy> && python3 /path/test_rapid.py http://localhost:8015
Imports app.rapid from the current directory to read the answers.
"""
import json, sys, time, urllib.error, urllib.request
sys.path.insert(0, ".")
from app import rapid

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
    print(("PASS " if cond else "FAIL ") + name + (f"  {extra}" if extra and not cond else ""))
    if not cond: fails.append(name)


# ---- generator sanity
for s, qs in rapid.SETS.items():
    check(f"set {s} has 20 questions", len(qs) == 20)
    check(f"set {s} no type twice in a row", all(qs[i]["type"] != qs[i + 1]["type"] for i in range(19)))
    for q in qs:
        if q["type"] != "odd":
            ok = len(q["options"]) == 4 and q["answer"] in q["options"] and len(set(q["options"])) == 4
            if not ok: check(f"set {s} q{q['idx']} {q['type']} 4 distinct options incl. answer", False, str(q["options"]))
        else:
            if q["data"]["chars"].count(q["data"]["chars"][int(q["answer"])]) != 1:
                check(f"set {s} q{q['idx']} odd cell unique", False)
check("all 10 sets differ", len({json.dumps([q["show"] + q["answer"] for q in v]) for v in rapid.SETS.values()}) == 10)
check("public view hides answer", all("answer" not in rapid._public(q) for q in rapid.SETS[1]))

teams = []
for i in range(1, 9):
    st, t = call("POST", "/api/teams", {"team_name": f"R{i}", "leader": f"L{i}", "members": [f"a{i}", f"b{i}", f"c{i}", f"d{i}"]})
    assert st == 201, t
    st, lg = call("POST", "/api/login", {"username": t["username"], "password": t["password"]})
    teams.append({"code": t["code"], "auth": {"Authorization": "Bearer " + lg["token"]}, "token": lg["token"]})

st, b = call("POST", "/api/rapid/start", headers=teams[0]["auth"])
check("start refused while not live", st == 409, str(b))
for _n in range(1, 5):   # rounds open in order: close the earlier ones
    call("PUT", f"/api/admin/rounds/{_n}", {"status": "closed"}, ADMIN)
call("PUT", "/api/admin/rounds/5", {"status": "live"}, ADMIN)
for t in teams:
    st, s = call("POST", "/api/rapid/start", headers=t["auth"]); assert st == 200, s
ov = call("GET", "/api/admin/rapid/overview", headers=ADMIN)[1]
sets = {x["code"]: x["set"] for x in ov["teams"]}
check("8 teams got 8 different sets", len({sets[t["code"]] for t in teams}) == 8)
check("2 sets free", ov["sets_free"] == 2, str(ov["sets_free"]))

t = teams[0]; qs = rapid.SETS[sets[t["code"]]]
st, b = call("POST", "/api/rapid/answer", {"idx": 0, "choice": "X"}, t["auth"])
check("answer before next is refused", st == 409, str(b))

# play: right answers, one wrong, one timed out
right = wrong = 0
for i in range(20):
    st, r = call("POST", "/api/rapid/next", headers=t["auth"])
    assert st == 200, r
    p = r["state"]["pending"]
    check(f"q{i} issued", p is not None and p["idx"] == i, str(r)[:200])
    if i == 0:
        st2, r2 = call("POST", "/api/rapid/next", headers=t["auth"])
        check("next again returns same question, clock still running",
              r2["state"]["pending"]["idx"] == 0 and r2["state"]["pending"]["remaining_ms"] <= p["remaining_ms"])
        check("pending has no answer", "answer" not in json.dumps(r2["state"]["pending"]).replace('"answer_ms"', ''))
    q = qs[i]
    if q["type"] == "stroop":
        d = p["data"]
        check(f"q{i} colour trap: word and ink differ, trap answer offered",
              rapid.COLOURS[d["word"].title()] != d["ink"] and d["word"].title() in p["options"])
    if i == 3:
        time.sleep((q["window_ms"] + rapid.GRACE_MS) / 1000 + 0.3)
        st, r = call("POST", "/api/rapid/answer", {"idx": i, "choice": q["answer"]}, t["auth"])
        check("late right answer scores 0", st == 200 and r["late"] and r["points"] == 0, str(r)[:200])
        continue
    if i == 5:
        st, r = call("POST", "/api/rapid/answer", {"idx": i, "choice": "nope"}, t["auth"])
        check("wrong answer scores 0", st == 200 and not r["correct"] and r["points"] == 0)
        continue
    st, r = call("POST", "/api/rapid/answer", {"idx": i, "choice": q["answer"].lower()}, t["auth"])
    check(f"q{i} right answer scores", st == 200 and r["correct"] and 10 < r["points"] <= 20, str(r)[:200])
    st, r = call("POST", "/api/rapid/answer", {"idx": i, "choice": q["answer"]}, t["auth"])
    if st != 409: check(f"q{i} second answer refused", False, str(st))

st, s = call("GET", "/api/rapid/state", headers=t["auth"])
check("finished after 20", s["finished"] and s["correct"] == 18, f"{s['finished']} {s['correct']}")
check("score in range", 180 < s["score"] <= 360, str(s["score"]))
d = call("GET", "/api/dashboard")[1]
mine = next(x for x in d["teams"] if x["code"] == t["code"])
r5 = next(x for x in mine["rounds"] if x["round"] == 5)
check("dashboard shows round 5 completed with score", r5["status"] == "completed" and r5["score"] == s["score"], str(r5))
st, _ = call("POST", "/api/rapid/next", headers=t["auth"])
check("next after finish refused", st == 409)

# reload-style miss: a question left open past its window is scored as missed on the next call
t2 = teams[1]
call("POST", "/api/rapid/next", headers=t2["auth"])
time.sleep((rapid.SETS[sets[t2["code"]]][0]["window_ms"] + rapid.GRACE_MS) / 1000 + 0.3)
st, r = call("POST", "/api/rapid/next", headers=t2["auth"])
check("expired question counted as missed", r["missed"] and r["missed"]["points"] == 0 and r["state"]["pending"]["idx"] == 1, str(r)[:200])

# reset
call("POST", f"/api/admin/rapid/reset/{t2['code']}", headers=ADMIN)
st, s = call("GET", "/api/rapid/state", headers=t2["auth"])
check("reset clears the team", not s["started"])
call("PUT", "/api/admin/rounds/5", {"status": "closed"}, ADMIN)
st, b = call("POST", "/api/rapid/next", headers=teams[2]["auth"])
check("closed round refuses next", st == 409)

print("\nALL PASS" if not fails else f"\n{len(fails)} FAILED: {fails}")
sys.exit(1 if fails else 0)
