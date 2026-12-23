"""Who wins the hunt. Run in WSL from a THROWAWAY backend copy (never the real hunt.db):
  python3 test_winner.py http://127.0.0.1:8055"""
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
    return call("POST", "/api/teams", {"team_name": name, "leader": name + " L", "members": [name + c for c in "abcd"]})["code"]


def finish(code, rounds, score):
    for n in rounds:
        call("PUT", f"/api/admin/teams/{code}/rounds/{n}", {"status": "completed", "score": score}, ADMIN)


result = lambda: call("GET", "/api/dashboard")["result"]
places = lambda: {p["code"]: p["place"] for p in result()["places"]}
LAST = len(call("GET", "/api/dashboard")["rounds"])
ALL = range(1, LAST + 1)

lg = call("POST", "/api/login", {"username": "test1", "password": "Admin@123#"})
T = lg["team"]["code"]
call("POST", "/api/whisper/start", {}, {"Authorization": "Bearer " + lg["token"]})
check("no winner while a test team is still playing", not result()["decided"])
finish(T, ALL, 50)
check("rehearsal: a lone test team can win", places() == {T: 1}, result())

A, B, C = team("Alpha"), team("Bravo"), team("Charlie")
call("POST", "/api/admin/hunt/start", {}, ADMIN)
check("test teams stop counting once real teams exist", not result()["decided"] and result()["waiting"] == 3, result())
finish(A, ALL, 100)
r = result()
check("first to finish has not won yet: others may pass them", not r["decided"] and r["waiting"] == 2, r)
finish(B, ALL, 120)
finish(C, range(1, LAST), 200)
check("still waiting for the last team", not result()["decided"])
finish(C, [LAST], 10)
r1 = result()
crossed = {t["code"]: t["finish_place"] for t in call("GET", "/api/dashboard")["teams"]}
check("each team keeps the place it crossed the line in, whoever wins", [crossed[c] for c in (A, B, C)] == [1, 2, 3], crossed)
check("everyone finished: most gold wins, not the fastest", r1["decided"] and places() == {C: 1, B: 2, A: 3}, r1)
call("POST", "/api/admin/hunt/end", {}, ADMIN)
check("ending the hunt afterwards does not re-run the reveal", result()["id"] == r1["id"], result())
finish(B, [1], call("GET", "/api/dashboard")["teams"][0]["total_score"] - 120 * (LAST - 1))
check("level on points: they share first place", places() == {C: 1, B: 1, A: 3}, places())

call("POST", "/api/admin/reset", {"scope": "progress", "confirm": "RESET"}, ADMIN)
call("POST", "/api/admin/hunt/start", {}, ADMIN)
check("a reset clears the winner", not result()["decided"])
finish(A, [1, 2], 90)
finish(B, [1], 100)
call("POST", "/api/admin/hunt/end", {}, ADMIN)
check("ended early, nobody finished: most gold wins", places() == {A: 1, B: 2, C: 3}, result())
call("POST", "/api/admin/hunt/start", {}, ADMIN)
check("starting again takes the winner back", not result()["decided"])
call("POST", "/api/admin/reset", {"scope": "progress", "confirm": "RESET"}, ADMIN)
call("POST", "/api/admin/hunt/end", {}, ADMIN)
check("nobody scored: no winner", not result()["decided"])

# Finishers rank above teams that did not finish, whatever their gold.
call("POST", "/api/admin/reset", {"scope": "progress", "confirm": "RESET"}, ADMIN)
call("POST", "/api/admin/hunt/start", {}, ADMIN)
finish(A, ALL, 50)
finish(B, range(1, LAST - 1), 200)
crossed = {t["code"]: t["finish_place"] for t in call("GET", "/api/dashboard")["teams"]}
check("no finishing place before the last round is done", (crossed[A], crossed[B]) == (1, None), crossed)
finish(C, range(1, LAST - 1), 150)
board = {t["code"]: t["rank"] for t in call("GET", "/api/dashboard")["teams"] if t["code"] in (A, B, C)}
check("the live board puts a finisher above richer unfinished teams", board[A] < board[B] < board[C], board)
call("POST", "/api/admin/hunt/end", {}, ADMIN)
check("ended early: the only finisher wins with less gold", places() == {A: 1, B: 2, C: 3}, result())

# Level on gold: the finisher with less game time wins, whoever finished first by the clock.
call("POST", "/api/admin/reset", {"scope": "progress", "confirm": "RESET"}, ADMIN)
def crew(name):
    r = call("POST", "/api/teams", {"team_name": name, "leader": name + " L", "members": [name + c for c in "abcd"]})
    lg = call("POST", "/api/login", {"username": r["username"], "password": r["password"]})
    return r["code"], {"Authorization": "Bearer " + lg["token"]}
(S, s_auth), (F, f_auth) = crew("Slow"), crew("Fast")
call("POST", "/api/admin/hunt/start", {}, ADMIN)
call("POST", "/api/whisper/start", {}, s_auth)
time.sleep(4)
call("POST", "/api/whisper/start", {}, f_auth)
finish(S, ALL, 100)
time.sleep(1)
finish(F, ALL, 100)
call("POST", "/api/admin/hunt/end", {}, ADMIN)
check("level on gold: least game time wins", (places()[F], places()[S]) == (1, 2), result())

print("\nALL PASSED" if not fails else f"\n{fails} FAILED")
sys.exit(bool(fails))
