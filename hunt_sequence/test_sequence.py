"""Rounds open one after another, and the total game clock.
Run in WSL from a THROWAWAY backend copy (never the real hunt.db):
  python3 test_sequence.py http://127.0.0.1:8055"""
import json, sys, time, urllib.error, urllib.request

BASE = sys.argv[1].rstrip("/")
ADMIN = {"X-Admin-Key": "Admin@123#"}
fails = 0


def call(method, path, body=None, headers=None):
    req = urllib.request.Request(BASE + path, method=method, headers={"Content-Type": "application/json", **(headers or {})},
                                 data=None if body is None else json.dumps(body).encode())
    try:
        with urllib.request.urlopen(req, timeout=20) as r:
            return r.status, json.loads(r.read() or b"null")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"null")


def check(name, ok, extra=""):
    global fails
    fails += not ok
    print(("ok   " if ok else "FAIL ") + name, "" if ok else extra)


def team(name):
    t = call("POST", "/api/teams", {"team_name": name, "leader": name + " L", "members": [name + c for c in "abcd"]})[1]
    lg = call("POST", "/api/login", {"username": t["username"], "password": t["password"]})[1]
    return t["code"], {"Authorization": "Bearer " + lg["token"]}


def login(user):
    lg = call("POST", "/api/login", {"username": user, "password": "admin" if user == "admin" else "Admin@123#"})[1]
    return lg["team"]["code"], {"Authorization": "Bearer " + lg["token"]}


def dash(code):
    d = call("GET", "/api/dashboard")[1]
    return d, next(t for t in d["teams"] if t["code"] == code)


def acc(code):
    return [r["access"] for r in dash(code)[1]["rounds"]]


def finish(code, n, score=100):
    call("PUT", f"/api/admin/teams/{code}/rounds/{n}", {"status": "completed", "score": score}, ADMIN)


SLUG = {1: "whisper", 2: "spot", 3: "vault", 4: "maze", 5: "rapid", 6: "shadow", 7: "market", 8: "ghost", 9: "keys", 10: "guard"}
start = lambda n, h: call("POST", f"/api/{SLUG[n]}/start", {}, h)

A, ha = team("Alpha")
B, hb = team("Bravo")
check("nothing opens before the hunt starts", acc(A) == ["waiting"] + ["sealed"] * 9, acc(A))
check("round 1 refuses to start", start(1, ha)[0] == 409)
check("teams cannot start the hunt", call("POST", "/api/admin/hunt/start", {}, ha)[0] == 403)
check("no clock yet", dash(A)[0]["hunt"]["started"] is False and dash(A)[1]["clock"]["started"] is False)

check("organiser starts the hunt", call("POST", "/api/admin/hunt/start", {}, ADMIN)[1]["running"] is True)
check("only round 1 is open", acc(A) == ["open"] + ["sealed"] * 9, acc(A))
for n in range(2, 11):
    st = start(n, ha)[0]
    check(f"round {n} is sealed on the server", st == 409, st)
check("round 1 starts", start(1, ha)[0] == 200)
check("round 1 is being played", acc(A)[0] == "playing")
time.sleep(2.2)
c = dash(A)[1]["clock"]
check("team clock runs", c["running"] and 2 <= c["seconds"] <= 8, c)
check("the other team's clock has not started", dash(B)[1]["clock"]["started"] is False)
d = dash(A)[0]
check("round 1 is named on the TV, round 3 is not", d["rounds"][0]["revealed"] and not d["rounds"][2]["revealed"])

finish(A, 1)
check("round 2 opens for that team only", acc(A)[:3] == ["done", "open", "sealed"] and acc(B)[:2] == ["open", "sealed"])
check("round time is noted", dash(A)[1]["rounds"][0]["seconds"] >= 2, dash(A)[1]["rounds"][0])
check("round 2 starts", start(2, ha)[0] == 200)
check("round 3 still sealed", start(3, ha)[0] == 409)

call("PUT", f"/api/admin/teams/{A}/rounds/2/skip", {"skip": True}, ADMIN)
check("a stuck team can be moved on", acc(A)[1:4] == ["skipped", "open", "sealed"], acc(A))
call("PUT", f"/api/admin/teams/{A}/rounds/2/skip", {"skip": False}, ADMIN)
check("and brought back", acc(A)[1:4] == ["playing", "sealed", "sealed"], acc(A))
finish(A, 2)
call("PUT", "/api/admin/rounds/3", {"status": "closed"}, ADMIN)
check("a closed round is passed over", acc(A)[2:5] == ["closed", "open", "sealed"], acc(A))
call("PUT", "/api/admin/rounds/4", {"status": "upcoming"}, ADMIN)
check("a round the organisers hold back waits", acc(A)[3] == "waiting" and start(4, ha)[0] == 409, acc(A))
call("POST", "/api/admin/hunt/start", {}, ADMIN)

for n in range(3, 10):
    # Round 9 is open too, but only starts once four phones have scanned in.
    check(f"round {n} starts in turn", acc(A)[n - 1] == "open" and start(n, ha)[0] == (409 if n == 9 else 200))
    finish(A, n)
finish(A, 10)
time.sleep(0.2)
c1 = dash(A)[1]["clock"]
time.sleep(2.2)
c2 = dash(A)[1]["clock"]
check("the clock stops when the last round is done", not c1["running"] and c1["seconds"] == c2["seconds"], (c1, c2))

start(1, hb)
time.sleep(1.2)
call("POST", "/api/admin/hunt/end", {}, ADMIN)
e1 = dash(B)[1]["clock"]
time.sleep(1.5)
d, e2 = dash(B)[0], dash(B)[1]["clock"]
check("ending the hunt stops every clock", not e1["running"] and e1["seconds"] == e2["seconds"] >= 1 and d["hunt"]["ended"], (e1, e2))
check("no round can be played after the end", start(2, hb)[0] == 409)

T, ht = login("test1")
call("POST", "/api/admin/reset", {"scope": "progress", "confirm": "RESET"}, ADMIN)
for n in range(1, 11):
    call("PUT", f"/api/admin/rounds/{n}", {"status": "upcoming"}, ADMIN)
check("test1 plays in order without waiting for organisers", acc(T) == ["open"] + ["sealed"] * 9, acc(T))
check("test1 cannot jump ahead", start(5, ht)[0] == 409)
AD, had = login("admin")
check("admin can open any round", acc(AD) == ["open"] * 10 and start(5, had)[0] == 200)
check("a reset clears the clocks", dash(A)[0]["hunt"]["started"] is False and dash(A)[1]["clock"]["started"] is False)

print("\nALL PASSED" if not fails else f"\n{fails} FAILED")
sys.exit(bool(fails))
