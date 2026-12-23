"""The final call: first finisher starts a countdown. Run in WSL from a THROWAWAY backend
copy (never the real hunt.db), with a short countdown:
  FINAL_CALL_SECONDS=6 uvicorn app.main:app --port 8056
  python3 test_final_call.py http://127.0.0.1:8056"""
import json, sys, time, urllib.request

BASE = sys.argv[1].rstrip("/")
ADMIN = {"X-Admin-Key": "Admin@123#"}
fails = 0


def call(method, path, body=None, headers=None):
    req = urllib.request.Request(BASE + path, method=method, headers={"Content-Type": "application/json", **(headers or {})},
                                 data=None if body is None else json.dumps(body).encode())
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.loads(r.read() or b"null")


def check(name, ok, extra=""):
    global fails
    fails += not ok
    print(("ok   " if ok else "FAIL ") + name, "" if ok else extra)


def team(name):
    r = call("POST", "/api/teams", {"team_name": name, "leader": name + " L", "members": [name + c for c in "abcd"]})
    lg = call("POST", "/api/login", {"username": r["username"], "password": r["password"]})
    return r["code"], {"Authorization": "Bearer " + lg["token"]}


def finish(code, rounds, score=100):
    for n in rounds:
        call("PUT", f"/api/admin/teams/{code}/rounds/{n}", {"status": "completed", "score": score}, ADMIN)


def fresh():
    call("POST", "/api/admin/reset", {"scope": "progress", "confirm": "RESET"}, ADMIN)
    call("POST", "/api/admin/hunt/start", {}, ADMIN)


board = lambda: call("GET", "/api/dashboard")
fc = lambda: board()["final_call"]
overview = lambda: call("GET", "/api/admin/overview", headers=ADMIN)
places = lambda: {p["code"]: p["place"] for p in board()["result"]["places"]}
LAST = len(board()["rounds"])
ALL, BEFORE = range(1, LAST + 1), range(1, LAST)

(A, a), (B, b), (C, c) = team("Alpha"), team("Bravo"), team("Charlie")

fresh()
finish(A, BEFORE)
check("no countdown before anyone finishes", fc() is None)
finish(A, [LAST])
f = fc()
check("first finisher starts it", bool(f) and f["running"] and f["code"] == A and f["team"] == "Alpha", f)
TOTAL = f["total"]
check("test runs with a short countdown", TOTAL <= 15, TOTAL)
time.sleep(1.2)
check("teams are told", call("GET", "/api/rivals", headers=b)["final_call"]["running"])
check("organisers are told", overview()["final_call"]["running"])
finish(B, range(1, LAST - 1), 900)
check("two rounds short does not stop it", bool(fc()))
time.sleep(TOTAL + 1.5)     # nobody asks meanwhile: the server must end it alone
o = overview()
check("nobody came: the hunt ended by itself", o["hunt"]["ended"] and all(r["status"] == "closed" for r in o["rounds"]), o["hunt"])
check("the finisher wins, although another team has more gold", places() == {A: 1, B: 2, C: 3}, places())
f = fc()
check("screens are told time is up", bool(f) and not f["running"], f)
call("POST", "/api/admin/hunt/start", {}, ADMIN)
time.sleep(1.5)
check("starting again does not start another countdown", fc() is None and not board()["result"]["decided"])

fresh()
finish(A, ALL)
check("runs again after a reset", bool(fc()))
finish(B, BEFORE, 900)
check("a team at the last round stops it, without pressing Start", fc() is None)
time.sleep(TOTAL + 1.5)
check("then the hunt goes on", not overview()["hunt"]["ended"] and not board()["result"]["decided"])
call("PUT", f"/api/admin/teams/{B}/termination", {"terminated": True}, ADMIN)
f = fc()
check("that team thrown out: a full new countdown", bool(f) and f["seconds"] >= TOTAL - 1, f)
call("PUT", f"/api/admin/teams/{B}/termination", {"terminated": False}, ADMIN)
check("brought back: stopped again", fc() is None)

fresh()
finish(A, ALL)
first = fc()["seconds"]
call("POST", "/api/admin/pause", {}, ADMIN)
time.sleep(TOTAL + 1.5)
f = fc()
check("a pause stops the countdown", bool(f) and f["running"] and f["seconds"] >= first - 2, (first, f))
call("POST", "/api/admin/resume", {}, ADMIN)
check("cancel works", call("POST", "/api/admin/final-call/cancel", {}, ADMIN)["cancelled"] and fc() is None)
time.sleep(TOTAL + 4)
check("cancelled: the hunt goes on and it stays off", not overview()["hunt"]["ended"] and fc() is None)
check("cancelling twice is harmless", not call("POST", "/api/admin/final-call/cancel", {}, ADMIN)["cancelled"])

fresh()
finish(A, ALL)
fc()
call("PUT", f"/api/admin/teams/{A}/termination", {"terminated": True}, ADMIN)
check("finisher thrown out: countdown gone", fc() is None)

fresh()
finish(A, ALL)
fc()
call("POST", "/api/admin/hunt/end", {}, ADMIN)
check("organisers end first: no countdown shown", fc() is None and places()[A] == 1)
call("POST", "/api/admin/hunt/start", {}, ADMIN)
f = fc()
check("reopened: a full countdown", bool(f) and f["seconds"] >= TOTAL - 1, f)

print("\nALL PASSED" if not fails else f"\n{fails} FAILED")
sys.exit(bool(fails))
