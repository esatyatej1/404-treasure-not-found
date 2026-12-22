"""End-to-end check of Round 4 (Shifting Maze). Run inside WSL against a THROWAWAY backend copy:
    cd <backend copy> && python3 /path/test_maze.py http://localhost:8013
Imports app.maze from the current directory to read the solutions.
"""
import json, sys, urllib.error, urllib.request
sys.path.insert(0, ".")
from app import maze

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


# ---- generator sanity: every maze in every set solvable, spinners matter
for s, lvls in maze.SETS.items():
    for k, lv in lvls.items():
        sol = maze.solve(lv, *lv["start"], 0, False)
        check(f"set {s} maze {k} solvable at par", sol is not None and len(sol) == lv["par"])
check("all 10 sets differ", len({json.dumps(l[1]["tiles"]) for l in maze.SETS.values()}) == 10)

teams = []
for i in range(1, 9):
    st, t = call("POST", "/api/teams", {"team_name": f"M{i}", "leader": f"L{i}", "members": [f"a{i}", f"b{i}", f"c{i}", f"d{i}"]})
    assert st == 201, t
    st, lg = call("POST", "/api/login", {"username": t["username"], "password": t["password"]})
    teams.append({"code": t["code"], "auth": {"Authorization": "Bearer " + lg["token"]}})

st, b = call("POST", "/api/maze/start", headers=teams[0]["auth"])
check("start refused while not live", st == 409, str(b))
for _n in range(1, 4):   # rounds open in order: close the earlier ones
    call("PUT", f"/api/admin/rounds/{_n}", {"status": "closed"}, ADMIN)
call("PUT", "/api/admin/rounds/4", {"status": "live"}, ADMIN)
for t in teams:
    st, s = call("POST", "/api/maze/start", headers=t["auth"]); assert st == 200, s
ov = call("GET", "/api/admin/maze/overview", headers=ADMIN)[1]
sets = {x["code"]: x["set"] for x in ov["teams"]}
check("8 teams got 8 different sets", len({sets[t["code"]] for t in teams}) == 8)
check("2 sets free", ov["sets_free"] == 2, str(ov["sets_free"]))

t = teams[0]; lv = maze.SETS[sets[t["code"]]]
st, s = call("GET", "/api/maze/state", headers=t["auth"])
check("maze 1 current at start", s["level"] == 1 and s["board"]["pos"] == [0, 0] and s["board"]["size"] == 7)
check("state carries no solution", '"hint":' not in json.dumps(s) and "WAIT" not in json.dumps(s))

# a blocked move changes nothing
blocked = next(d for d in "NESW" if maze.can_move(lv[1], 0, 0, 0, d) is None)
st, r = call("POST", "/api/maze/move", {"dir": blocked}, t["auth"])
check("wall blocks a move", st == 200 and not r["ok"] and r["state"]["moves"] == 0 and r["state"]["board"]["clock"] == 0)
st, r = call("POST", "/api/maze/move", {"dir": "JUMP"}, t["auth"])
check("bad direction rejected", st == 422)

# maze 1: one WAIT over par, then the hint, then follow the solver
st, r = call("POST", "/api/maze/move", {"dir": "WAIT"}, t["auth"])
check("wait spends a move", r["ok"] and r["state"]["moves"] == 1 and r["state"]["board"]["clock"] == 1)
st, h = call("POST", "/api/maze/hint", headers=t["auth"])
check("hint gives up to 4 steps", st == 200 and 1 <= len(h["hint"]) <= 4 and h["state"]["hints_left"] == 2, str(h)[:200])
path = maze.solve(lv[1], 0, 0, 1, False)
check("hint matches the solver", h["hint"] == path[:4])
for d in path:
    st, r = call("POST", "/api/maze/move", {"dir": d}, t["auth"])
    if not r["ok"]:
        check("solver path accepted", False, d); break
check("maze 1 cleared", r["event"] == "level", str(r.get("message")))
moves = 1 + len(path)
exp = max(30, 100 - 3 * max(0, moves - lv[1]["par"]) - 15)
check("maze 1 points = base - over par - hint", r["points"] == exp, f"{r['points']} vs {exp}")
check("now in maze 2 at start", r["state"]["level"] == 2 and r["state"]["board"]["pos"] == [0, 0]
      and r["state"]["board"]["clock"] == 0 and r["state"]["board"]["key"] is not None)

# maze 2: the key must be picked up on the way
sol2 = maze.solve(lv[2], 0, 0, 0, False)
got_key = False
for d in sol2:
    st, r = call("POST", "/api/maze/move", {"dir": d}, t["auth"])
    if r["event"] == "key": got_key = True
check("key event fired in maze 2", got_key)
check("maze 2 cleared at par = full points", r["event"] == "level" and r["points"] == 150, str(r.get("points")))

# maze 3 at par
for d in maze.solve(lv[3], 0, 0, 0, False):
    st, r = call("POST", "/api/maze/move", {"dir": d}, t["auth"])
check("maze 3 finishes the round", r["event"] == "finished" and r["state"]["finished"])
s = r["state"]
check("score = level points + bonus", s["score"] == sum(l["points"] for l in s["levels"]) + s["bonus"] and s["bonus"] == 100,
      str(s["score"]))
check("leaderboard synced", any(x["code"] == t["code"] and any(rr["round"] == 4 and rr["status"] == "completed"
                                and rr["score"] == s["score"] for rr in x["rounds"])
                                for x in call("GET", "/api/dashboard")[1]["teams"]))
st, r = call("POST", "/api/maze/move", {"dir": "WAIT"}, t["auth"])
check("no moves after finishing", st == 409)

# hints run out
t2 = teams[1]
for _ in range(3): call("POST", "/api/maze/hint", headers=t2["auth"])
st, r = call("POST", "/api/maze/hint", headers=t2["auth"])
check("only 3 hints per maze", st == 409)

# closing the round blocks moves
call("PUT", "/api/admin/rounds/4", {"status": "closed"}, ADMIN)
st, r = call("POST", "/api/maze/move", {"dir": "WAIT"}, t2["auth"])
check("closed round blocks moves", st == 409)
call("PUT", "/api/admin/rounds/4", {"status": "live"}, ADMIN)

call("POST", "/api/admin/maze/reset/" + t2["code"], headers=ADMIN)
ov = call("GET", "/api/admin/maze/overview", headers=ADMIN)[1]
check("reset frees a set", ov["sets_free"] == 3, str(ov["sets_free"]))
st, s = call("GET", "/api/maze/state", headers=t2["auth"])
check("reset team back to not started", not s["started"])
with urllib.request.urlopen(BASE + "/api/admin/maze-console") as r:
    check("console served", r.status == 200)
print("\nFAILED: " + ", ".join(fails) if fails else "\nALL PASSED")
