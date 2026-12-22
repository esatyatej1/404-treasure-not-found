"""End-to-end check of Round 3 (Code Breaker). Run inside WSL against a THROWAWAY backend copy:
    cd <backend copy> && python3 /path/test_vault.py http://localhost:8012
Imports app.vault from the current directory to read the answers.
"""
import json, sys, urllib.error, urllib.request
sys.path.insert(0, ".")
from app import vault

BASE = sys.argv[1].rstrip("/")
ADMIN = {"X-Admin-Key": "Admin@123#"}
fails = []

def call(method, path, body=None, headers=None):
    req = urllib.request.Request(BASE + path, method=method, headers={"Content-Type": "application/json", **(headers or {})},
                                 data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
            return r.status, json.loads(r.read() or b"null")
    except urllib.error.HTTPError as e:
        try: return e.code, json.loads(e.read())
        except Exception: return e.code, None

def check(name, cond, extra=""):
    print(("PASS " if cond else "FAIL ") + name + (f"  {extra}" if extra and not cond else ""))
    if not cond: fails.append(name)

teams = []
for i in range(1, 9):
    st, t = call("POST", "/api/teams", {"team_name": f"T{i}", "leader": f"L{i}", "members": [f"a{i}", f"b{i}", f"c{i}", f"d{i}"]})
    assert st == 201, t
    st, lg = call("POST", "/api/login", {"username": t["username"], "password": t["password"]})
    teams.append({"code": t["code"], "auth": {"Authorization": "Bearer " + lg["token"]}})

st, b = call("POST", "/api/vault/start", headers=teams[0]["auth"])
check("start refused while not live", st == 409, str(b))
for _n in range(1, 3):   # rounds open in order: close the earlier ones
    call("PUT", f"/api/admin/rounds/{_n}", {"status": "closed"}, ADMIN)
call("PUT", "/api/admin/rounds/3", {"status": "live"}, ADMIN)
for t in teams:
    st, s = call("POST", "/api/vault/start", headers=t["auth"]); assert st == 200, s
ov = call("GET", "/api/admin/vault/overview", headers=ADMIN)[1]
sets = {x["code"]: x["set"] for x in ov["teams"]}
check("8 teams got 8 different sets", len({sets[t["code"]] for t in teams}) == 8)
check("2 sets free", ov["sets_free"] == 2, str(ov["sets_free"]))

t = teams[0]; steps = vault.SETS[sets[t["code"]]]["steps"]
st, s = call("GET", "/api/vault/state", headers=t["auth"])
check("state hides answers", "answer" not in json.dumps(s).lower().replace("answers", ""), "")
check("rung 1 is current", s["step"] == 1 and s["puzzle"]["kind"] == "cipher")
st, r = call("POST", "/api/vault/answer", {"answer": "WRONG"}, t["auth"])
check("wrong answer rejected", st == 200 and not r["correct"])
st, h = call("POST", "/api/vault/hint", headers=t["auth"])
check("hint served", st == 200 and len(h["hints"]) == 1 and h["next_hint_cost"] == 10)
total = 0
for k in range(1, 10):
    ans = steps[k]["answer"]
    st, r = call("POST", "/api/vault/answer", {"answer": ans.lower() if k < 6 else ans}, t["auth"])
    check(f"step {k} accepted", st == 200 and r["correct"], str(r))
    total += r.get("points", 0)
    if k == 1: check("points reduced by wrong+hint", r["points"] == 40 - 5 - 2, str(r["points"]))
st, s = call("GET", "/api/vault/state", headers=t["auth"])
check("finished", s["finished"] and s["step"] == 10)
check("score = points + bonus", s["score"] == total + s["bonus"], f"{s['score']} {total} {s['bonus']}")
check("leaderboard synced", any(x for x in call("GET", "/api/dashboard")[1]["teams"] if x["code"] == t["code"] and any(r["round"] == 3 and r["status"] == "completed" for r in x["rounds"])))
st, r = call("POST", "/api/vault/answer", {"answer": "X"}, t["auth"])
check("no answers after finishing", st == 409)
# lock-out after 5 wrong
t2 = teams[1]
for _ in range(5): call("POST", "/api/vault/answer", {"answer": "NOPE"}, t2["auth"])
st, r = call("POST", "/api/vault/answer", {"answer": "NOPE"}, t2["auth"])
check("locked after 5 wrong", st == 429, str(r))
call("POST", "/api/admin/vault/reset/" + t2["code"], headers=ADMIN)
ov = call("GET", "/api/admin/vault/overview", headers=ADMIN)[1]
check("reset frees a set", ov["sets_free"] == 3, str(ov["sets_free"]))
with urllib.request.urlopen(BASE + "/api/admin/vault-console") as r:
    check("console served", r.status == 200)
print("\nFAILED: " + ", ".join(fails) if fails else "\nALL PASSED")
