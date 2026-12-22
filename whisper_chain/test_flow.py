"""End-to-end check of Round 1 against a running backend.

Use a THROWAWAY backend (own copy of the DB), because this registers 8 teams:
    python whisper_chain/test_flow.py http://localhost:8010
"""
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

BASE = sys.argv[1].rstrip("/") if len(sys.argv) > 1 else "http://localhost:8010"
ADMIN = {"X-Admin-Key": "Admin@123#"}
SETS = {s["set"]: s for s in json.loads((Path(__file__).parent / "out" / "sets.json").read_text())["sets"]}
fails = []


def call(method, path, body=None, headers=None, raw=False):
    req = urllib.request.Request(BASE + path, method=method, headers={"Content-Type": "application/json", **(headers or {})},
                                 data=json.dumps(body).encode() if body is not None else None)
    try:
        with urllib.request.urlopen(req, timeout=15) as r:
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


# 1. register + log in 8 teams
teams = []
for i in range(1, 9):
    st, t, _ = call("POST", "/api/teams", {"team_name": f"Team {i}", "leader": f"L{i}", "members": [f"M{i}a", f"M{i}b", f"M{i}c", f"M{i}d"]})
    assert st == 201, t
    st, lg, _ = call("POST", "/api/login", {"username": t["username"], "password": t["password"]})
    teams.append({"code": t["code"], "auth": {"Authorization": "Bearer " + lg["token"]}, "token": lg["token"]})

# 2. cannot start before the round is live
st, body, _ = call("POST", "/api/whisper/start", headers=teams[0]["auth"])
check("start refused while round is not live", st == 409, str(body))

# 3. open round, everyone starts: all 8 sets distinct
st, _, _ = call("PUT", "/api/admin/rounds/1", {"status": "live"}, ADMIN)
check("organiser can open round 1", st == 200)
for t in teams:
    st, s, _ = call("POST", "/api/whisper/start", headers=t["auth"])
    assert st == 200, s
    t["state"] = s
sets_seen = []
for t in teams:
    st, ov, _ = call("GET", "/api/admin/whisper/overview", headers=ADMIN)
ov_sets = {x["code"]: x["set"] for x in ov["teams"]}
sets_seen = [ov_sets[t["code"]] for t in teams]
check("8 teams got 8 different sets", len(set(sets_seen)) == 8, str(sets_seen))
check("2 sets still free", ov["sets_free"] == 2, str(ov["sets_free"]))
for t in teams:
    t["set"] = ov_sets[t["code"]]
    t["answers"] = [c["answer"] for c in SETS[t["set"]]["clues"]]
all_answers = [a for t in teams for a in t["answers"]]
check("no answer is shared between any two teams", len(set(all_answers)) == len(all_answers))
st, s2, _ = call("POST", "/api/whisper/start", headers=teams[0]["auth"])
ov2 = call("GET", "/api/admin/whisper/overview", headers=ADMIN)[1]
check("starting twice keeps the same set", next(x for x in ov2["teams"] if x["code"] == teams[0]["code"])["set"] == teams[0]["set"])

# 4. audio: clue 1 open, clue 2 locked, token-in-URL works, answers never in state
t0 = teams[0]
st, data, h = call("GET", f"/api/whisper/audio/1?token={t0['token']}", raw=True)
check("clue 1 audio plays (audio/mpeg, >5KB)", st == 200 and h.get("Content-Type", "").startswith("audio/mpeg") and len(data) > 5000, f"{st} {h.get('Content-Type')}")
st, _, _ = call("GET", f"/api/whisper/audio/2?token={t0['token']}", raw=True)
check("clue 2 audio is locked", st == 403)
st, _, _ = call("GET", "/api/whisper/audio/1?token=nope", raw=True)
check("audio needs a valid login", st == 401)
check("state never contains the answer", t0["answers"][0] not in json.dumps(call("GET", "/api/whisper/state", headers=t0["auth"])[1]))

# 5. answer another team's word -> wrong; 5 wrong -> lock
other = teams[1]["answers"][0]
for n in range(5):
    st, r, _ = call("POST", "/api/whisper/answer", {"answer": other}, t0["auth"])
check("another team's answer is rejected", st == 200 and r["correct"] is False)
check("5 wrong in a row locks answering", r["state"]["lock_seconds"] > 0, str(r["state"]["lock_seconds"]))
st, r, _ = call("POST", "/api/whisper/answer", {"answer": t0["answers"][0]}, t0["auth"])
check("locked team gets 429", st == 429, str(r))

# 6. team 2: two hints then solve -> 70 points
t1 = teams[1]
call("POST", "/api/whisper/hint", headers=t1["auth"])
st, s, _ = call("POST", "/api/whisper/hint", headers=t1["auth"])
check("two hints revealed", len(s["hints"]) == 2 and s["hints_left"] == 0)
st, r, _ = call("POST", "/api/whisper/hint", headers=t1["auth"])
check("third hint refused", st == 409)
st, r, _ = call("POST", "/api/whisper/answer", {"answer": "  " + t1["answers"][0].upper() + " "}, t1["auth"])
check("answer ignores case and spaces", r["correct"] is True)
check("2 hints cost 30 points (70)", r["points"] == 70, str(r["points"]))
st, data, _ = call("GET", f"/api/whisper/audio/2?token={t1['token']}", raw=True)
check("next clue audio opens after solving", st == 200)
st, _, _ = call("GET", f"/api/whisper/audio/3?token={t1['token']}", raw=True)
check("clue after next is still locked", st == 403)

# 7. team 3 solves the whole chain
t2 = teams[2]
for i, a in enumerate(t2["answers"], start=1):
    st, r, _ = call("POST", "/api/whisper/answer", {"answer": a}, t2["auth"])
    assert r["correct"], (i, r)
fin = r["state"]
check("full chain finishes", fin["finished"] and fin["solved"] == 5)
check("score = 500 + speed bonus", fin["score"] == 500 + fin["bonus"] and fin["bonus"] > 90, str(fin["score"]))
st, dash, _ = call("GET", "/api/dashboard")
row = next(x for x in dash["teams"] if x["code"] == t2["code"])
r1 = row["rounds"][0]
check("leaderboard shows round 1 completed with score", r1["status"] == "completed" and r1["score"] == fin["score"], str(r1))
row0 = next(x for x in dash["teams"] if x["code"] == t0["code"])
check("in-progress team shows in_progress", row0["rounds"][0]["status"] == "in_progress")
st, _, _ = call("POST", "/api/whisper/answer", {"answer": "x"}, t2["auth"])
check("finished team cannot answer again", st == 409)

# 8. reset frees the set
st, _, _ = call("POST", f"/api/admin/whisper/reset/{t2['code']}", headers=ADMIN)
ov = call("GET", "/api/admin/whisper/overview", headers=ADMIN)[1]
check("reset returns the set to the pool", ov["sets_free"] == 3, str(ov["sets_free"]))
check("admin endpoints need the key", call("GET", "/api/admin/whisper/overview")[0] == 403)
check("console page loads", call("GET", "/api/admin/whisper-console", raw=True)[0] == 200)

print("\nALL PASSED" if not fails else f"\n{len(fails)} FAILED: {fails}")
sys.exit(1 if fails else 0)
