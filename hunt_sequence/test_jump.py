"""Organisers start the test teams at any round (POST /api/admin/testers/jump).
Run in WSL against a THROWAWAY backend copy (never the real hunt.db):
  python3 test_jump.py http://127.0.0.1:8068"""
import json, sys, urllib.error, urllib.request

BASE = sys.argv[1].rstrip("/")
ADMIN = {"X-Admin-Key": "Admin@123#"}
SLUG = {1: "whisper", 2: "spot", 3: "vault", 4: "maze", 5: "rapid", 6: "shadow", 7: "market", 8: "ghost", 9: "keys", 10: "guard"}
SCORE = {7: "points"}
fails = 0


def call(method, path, body=None, headers=None):
    req = urllib.request.Request(BASE + path, method=method, headers={"Content-Type": "application/json", **(headers or {})},
                                 data=None if body is None else json.dumps(body).encode())
    try:
        with urllib.request.urlopen(req, timeout=30) as r:
            return r.status, json.loads(r.read() or b"null")
    except urllib.error.HTTPError as e:
        raw = e.read()
        try:
            return e.code, json.loads(raw)
        except ValueError:
            return e.code, raw


def check(name, ok, extra=""):
    global fails
    fails += not ok
    print(("ok   " if ok else "FAIL ") + name, "" if ok else extra)


def login(user, password="Admin@123#"):
    lg = call("POST", "/api/login", {"username": user, "password": password})[1]
    return lg["team"]["code"], {"Authorization": "Bearer " + lg["token"]}


def team(code):
    return next(t for t in call("GET", "/api/dashboard")[1]["teams"] if t["code"] == code)


jump = lambda n, users, h=ADMIN: call("POST", "/api/admin/testers/jump", {"round": n, "users": users}, h)

t = call("POST", "/api/teams", {"team_name": "Real", "leader": "R L", "members": ["Ra", "Rb", "Rc", "Rd"]})[1]
real, hr = login(t["username"], t["password"])
call("PUT", f"/api/admin/teams/{real}/rounds/1", {"status": "completed", "score": 123}, ADMIN)
real_before = team(real)["rounds"]
code, h = login("test1")
other, h2 = login("test2")

check("a team cannot do it", jump(3, ["test1"], h)[0] == 403)
check("a real team cannot be moved", jump(3, [t["username"]])[0] == 422)
check("admin cannot be moved", jump(3, ["admin"])[0] == 422)
check("round 0 and 11 refused", [jump(n, ["test1"])[0] for n in (0, 11)] == [422, 422])
check("nobody chosen refused", jump(3, [])[0] == 422)

for n in range(1, 11):
    st, r = jump(n, ["test1"])
    check(f"jump to round {n}", st == 200, r)
    me = team(code)
    want = ["done"] * (n - 1) + ["open"] + ["sealed"] * (10 - n)
    check("  access", [x["access"] for x in me["rounds"]] == want, [x["access"] for x in me["rounds"]])
    check("  gold in every earlier round, none later", all((x["score"] > 0) == (x["round"] < n) for x in me["rounds"]))
    check("  meters full", all(x["done"] == x["total"] for x in me["rounds"][:n - 1]), me["rounds"])
    for k in range(1, n):
        st, s = call("GET", f"/api/{SLUG[k]}/state", headers=h)
        gold = me["rounds"][k - 1]["score"]
        check(f"  round {k} opens as finished with its gold",
              st == 200 and s["finished"] and s[SCORE.get(k, "score")] == gold and gold <= s.get("max_score", 10**6), (st, s))
        call("POST", f"/api/{SLUG[k]}/start", {}, h)      # must not restart it
    check("  still finished afterwards", [x["access"] for x in team(code)["rounds"]] == want)
    if n < 10:
        check("  the next round stays shut", call("POST", f"/api/{SLUG[n + 1]}/start", {}, h)[0] == 409)
    st, s = call("POST", f"/api/{SLUG[n]}/start" + ("?force=true" if n == 9 else ""), {}, h)
    check(f"  round {n} starts", st == 200 and s["started"] and not s["finished"], (st, s))
    check("  and is being played", team(code)["rounds"][n - 1]["access"] == "playing")

check("round 10 got its keys from round 9", call("GET", "/api/guard/state", headers=h)[1]["keys_total"] == 5)
golds = {sum(x["score"] for x in jump(5, ["test1"])[1]["teams"][0]["rounds"]) for _ in range(5)}
check("gold differs each time", len(golds) > 1, golds)
check("test2 was left alone", team(other)["rounds"][0]["access"] == "open" and team(other)["total_score"] == 0)
st, r = jump(4, ["test1", "test2", "test3", "test4"])
check("all four at once", st == 200 and len(r["teams"]) == 4, r)
check("back to round 1 is a clean start", jump(1, ["test1"])[0] == 200 and team(code)["total_score"] == 0)
call("PUT", "/api/admin/rounds/6", {"status": "closed"}, ADMIN)
check("a closed round is refused", jump(6, ["test1"])[0] == 409)
check("and nothing changed", team(code)["rounds"][0]["access"] == "open")
check("the real team is untouched", team(real)["rounds"][0] == real_before[0] and team(real)["total_score"] == 123)
print("\nALL OK" if not fails else f"\n{fails} FAILED")
sys.exit(bool(fails))
