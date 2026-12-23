"""Organisers terminate a team, in any round (PUT /api/admin/teams/{code}/termination).
Run in WSL against a THROWAWAY backend copy (never the real hunt.db):
  python3 test_terminate.py http://127.0.0.1:8068"""
import json, sys, time, urllib.error, urllib.request

BASE = sys.argv[1].rstrip("/")
ADMIN = {"X-Admin-Key": "Admin@123#"}
SLUG = {1: "whisper", 2: "spot", 3: "vault", 4: "maze", 5: "rapid", 6: "shadow", 7: "market", 8: "ghost", 9: "keys", 10: "guard"}
fails = 0


def call(method, path, body=None, headers=None):
    req = urllib.request.Request(BASE + path, method=method, headers={"Content-Type": "application/json", **(headers or {})},
                                 data=None if body is None else json.dumps(body).encode())
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            raw, st = r.read(), r.status
    except urllib.error.HTTPError as e:
        raw, st = e.read(), e.code
    try:
        return st, json.loads(raw or b"null")
    except ValueError:
        return st, raw


def check(name, ok, extra=""):
    global fails
    fails += not ok
    print(("ok   " if ok else "FAIL ") + name, "" if ok else extra)


def login(user, password="Admin@123#"):
    lg = call("POST", "/api/login", {"username": user, "password": password})[1]
    return lg["team"]["code"], {"Authorization": "Bearer " + lg["token"]}


def register(name):
    t = call("POST", "/api/teams", {"team_name": name, "leader": name + " L", "members": [name + c for c in "abcd"]})[1]
    return *login(t["username"], t["password"]), t


def out(code, on=True, reason="", h=ADMIN):
    return call("PUT", f"/api/admin/teams/{code}/termination", {"terminated": on, "reason": reason}, h)


def finish(code, rounds, score):
    for n in rounds:
        call("PUT", f"/api/admin/teams/{code}/rounds/{n}", {"status": "completed", "score": score}, ADMIN)


board = lambda: call("GET", "/api/dashboard")[1]
on_board = lambda: {t["code"] for t in board()["teams"]}
playing = lambda code: next(t for t in call("GET", "/api/admin/playing", headers=ADMIN)[1]["teams"] if t["code"] == code)

# ---------------------------------------------------------- in every round, with a test team
code, h = login("test1")
for n in range(1, 11):
    call("POST", "/api/admin/testers/jump", {"round": n, "users": ["test1"]}, ADMIN)
    start = f"/api/{SLUG[n]}/start" + ("?force=true" if n == 9 else "")
    if n % 2:           # odd rounds: in the middle of it; even rounds: about to start it
        check(f"round {n} starts", call("POST", start, {}, h)[0] == 200)
    before = playing(code)["rounds"]
    check(f"round {n}: terminated", out(code)[0] == 200)
    check("  cannot look", call("GET", f"/api/{SLUG[n]}/state", headers=h)[0] == 403)
    check("  cannot play", call("POST", start, {}, h)[0] == 403)
    out(code, False)
    check("  back where it was", playing(code)["rounds"] == before and call("GET", f"/api/{SLUG[n]}/state", headers=h)[0] == 200)

call("POST", "/api/admin/testers/jump", {"round": 9, "users": ["test1"]}, ADMIN)
seat = call("GET", "/api/keys/state", headers=h)[1]["seats"][0]["key"]
check("a Round 9 phone works", call("GET", f"/api/keys/phone/{seat}")[0] == 200)
out(code)
check("  and stops with its team", call("GET", f"/api/keys/phone/{seat}")[0] == 403)
tok = h["Authorization"].split()[1]
for path in ("whisper/audio/1?", "spot/image/x?", "keys/qr/0.png?base=http://a.b&"):
    check(f"  /api/{path} refused", call("GET", f"/api/{path}token={tok}")[0] == 403, call("GET", f"/api/{path}token={tok}"))
call("POST", "/api/admin/testers/jump", {"round": 1, "users": ["test1"]}, ADMIN)
check("jumping a test team brings it back", not playing(code)["terminated"])

# ---------------------------------------------------------- who may do it
A, ha, ra = register("Alpha")
B, hb, _ = register("Bravo")
C, hc, _ = register("Charlie")
check("a team cannot terminate", out(B, h=ha)[0] == 403 and B in on_board())
check("unknown team", out("NOPE99")[0] == 404)
admin, had = login("admin", "admin")
check("the admin account is refused", out(admin)[0] == 409)
check("the admin login can do it", out(B, h=had)[0] == 200)
out(B, False)

# ---------------------------------------------------------- what everyone sees
call("POST", "/api/admin/hunt/start", {}, ADMIN)
check("not terminated at first", call("GET", "/api/me/termination", headers=ha)[1]["terminated"] is False)
for hh, c in ((ha, A), (hb, B)):
    finish(c, range(1, 7), 10)
    call("POST", "/api/market/start", {}, hh)
targets = lambda: {t["code"] for t in call("GET", "/api/market/state", headers=ha)[1]["targets"]}
check("a rival can be targeted", B in targets())
st, r = out(B, reason="  Used   ChatGPT ")
check("terminated with a reason", st == 200 and r["terminated"] and r["reason"] == "Used ChatGPT", r)
check("the team is told, with the reason", call("GET", "/api/me/termination", headers=hb)[1]["reason"] == "Used ChatGPT")
check("it stays logged in, to see that", call("GET", "/api/me", headers=hb)[0] == 200)
check("  and no longer gets rival news", call("GET", "/api/rivals", headers=hb)[0] == 403)
check("off the TV board, others stay", on_board() >= {A, C} and B not in on_board())
check("no longer a target", B not in targets())
check("the organisers still see it", playing(B)["terminated"] and playing(B)["reason"] == "Used ChatGPT")
check("again only changes the reason", out(B, reason="Removed a QR code")[1]["reason"] == "Removed a QR code")

# ---------------------------------------------------------- the winner
finish(A, range(1, 11), 50)
finish(B, range(1, 11), 500)
check("still waiting for Charlie only", board()["result"]["waiting"] == 1, board()["result"])
out(C)
res = board()["result"]
check("nobody waits for a terminated team, and it cannot win", res["decided"] and [p["code"] for p in res["places"]] == [A], res)
out(B, False)
check("brought back: it counts again", [p["code"] for p in board()["result"]["places"]] == [B, A], board()["result"])
out(A), out(B)
check("every real team out: no winner, not even a test team", not board()["result"]["decided"], board()["result"])

# ---------------------------------------------------------- resets
call("POST", "/api/admin/reset", {"scope": "round", "round": 1, "confirm": "RESET"}, ADMIN)
check("resetting one round keeps it out", playing(A)["terminated"])
call("POST", "/api/admin/reset", {"scope": "progress", "confirm": "RESET"}, ADMIN)
check("resetting all progress brings everyone back", {A, B, C} <= on_board())
out(A)
check("factory reset works with a terminated team",
      call("POST", "/api/admin/reset", {"scope": "everything", "confirm": "RESET"}, ADMIN)[0] == 200)
print("\nALL OK" if not fails else f"\n{fails} FAILED")
sys.exit(bool(fails))
