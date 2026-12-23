"""Round finishes of other teams (GET /api/rivals).
Run in WSL against a THROWAWAY backend copy (never the real hunt.db):
  python3 test_rivals.py http://127.0.0.1:8067"""
import json, sys, time, urllib.error, urllib.request

BASE = sys.argv[1].rstrip("/")
ADMIN = {"X-Admin-Key": "Admin@123#"}
fails = 0


def send(method, path, body=None, headers=None):
    req = urllib.request.Request(BASE + path, method=method, headers={"Content-Type": "application/json", **(headers or {})},
                                 data=None if body is None else json.dumps(body).encode())
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            return r.status, json.loads(r.read() or b"null"), r.headers
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"null"), e.headers


def call(*a, **k):
    return send(*a, **k)[:2]


def check(name, ok, extra=""):
    global fails
    fails += not ok
    print(("ok   " if ok else "FAIL ") + name, "" if ok else extra)


def login(user, password):
    return {"Authorization": "Bearer " + call("POST", "/api/login", {"username": user, "password": password})[1]["token"]}


def team(name):
    t = call("POST", "/api/teams", {"team_name": name, "leader": name + " L", "members": [name + c for c in "abcd"]})[1]
    return t["code"], login(t["username"], t["password"])


def news(h):
    time.sleep(1.2)     # the shared snapshot lasts a second
    return call("GET", "/api/rivals", None, h)[1]


def finish(code, n):
    call("PUT", f"/api/admin/teams/{code}/rounds/{n}", {"status": "completed", "score": 10}, ADMIN)
    time.sleep(0.05)


def of(d, n):
    return [(f["code"], f["place"]) for f in d["finishes"] if f["round"] == n]


check("401 without a login", call("GET", "/api/rivals")[0] == 401)
check("401 with a bad token", call("GET", "/api/rivals", None, {"Authorization": "Bearer nope"})[0] == 401)

(A, ha), (B, hb) = team("Alpha"), team("Bravo")
ht = login("test1", "Admin@123#")
T = call("GET", "/api/rivals", None, ht)[1]["my_code"]
call("POST", "/api/admin/hunt/start", {}, ADMIN)

st, d, hd = send("GET", "/api/rivals", None, ha)
check("a team can read it, never cached", st == 200 and hd["Cache-Control"] == "no-store", (st, hd["Cache-Control"]))
check("no finishes yet", d["finishes"] == [] and d["my_code"] == A and d["my_round"] is None, d)

finish(T, 1)
finish(B, 1)
finish(A, 1)
d = news(ha)
check("places follow finishing order", of(d, 1) == [(B, 1), (A, 2)], d["finishes"])
check("testers are left out of finishes", all(f["code"] != T for f in d["finishes"]), d["finishes"])
check("oldest first", [f["at"] for f in d["finishes"]] == sorted(f["at"] for f in d["finishes"]), d["finishes"])
check("top level has no extra keys", set(d) == {"my_code", "my_round", "ranks", "finishes", "final_call"}, list(d))
check("a finish has no extra keys", all(set(f) == {"code", "name", "round", "place", "at", "reached_final", "hunt_done"}
                                         for f in d["finishes"]), d["finishes"])
dash = call("GET", "/api/dashboard")[1]
check("dashboard still has commentary", "commentary" in dash)
check("ranks match the dashboard", d["ranks"] == {t["code"]: t["rank"] for t in dash["teams"]}, d["ranks"])

call("PUT", f"/api/admin/teams/{A}/rounds/2", {"status": "in_progress"}, ADMIN)
check("my_round is the round being played", news(ha)["my_round"] == 2)

for n in range(2, 10):
    finish(A, n)
d = news(hb)
flags = {f["round"]: (f["reached_final"], f["hunt_done"]) for f in d["finishes"] if f["code"] == A}
check("round 9 reaches the final", flags[9] == (True, False), flags)
check("earlier rounds do not", all(flags[n] == (False, False) for n in range(1, 9)), flags)

finish(A, 10)
d = news(hb)
flags = {f["round"]: (f["reached_final"], f["hunt_done"]) for f in d["finishes"] if f["code"] == A}
check("round 10 ends the hunt", flags[10] == (False, True), flags)

call("POST", "/api/admin/reset", {"scope": "progress", "confirm": "RESET"}, ADMIN)
check("a reset removes the finishes", news(ha)["finishes"] == [])

print("ALL PASSED" if not fails else f"{fails} FAILED")
sys.exit(bool(fails))
