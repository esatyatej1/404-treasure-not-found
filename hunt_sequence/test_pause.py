"""Pausing the game for everyone, and announcements.
Run in WSL from a THROWAWAY backend copy (never the real hunt.db):
  python3 test_pause.py http://127.0.0.1:8061
Also restart that server in the middle of a pause (and fake a reboot of the machine):
  python3 test_pause.py http://127.0.0.1:8061 /tmp/pausetest/backend /path/to/uvicorn"""
import concurrent.futures, json, sqlite3, subprocess, sys, time, urllib.error, urllib.request

BASE = sys.argv[1].rstrip("/")
BACKEND, UVICORN = (sys.argv[2], sys.argv[3]) if len(sys.argv) > 3 else (None, None)
ADMIN = {"X-Admin-Key": "Admin@123#"}
GRACE = 2500    # the clocks stand still this long after a resume, ms
KEYS = {"id", "paused", "kind", "title", "message", "paused_ms", "total_paused_ms"}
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


def team(name):
    t = call("POST", "/api/teams", {"team_name": name, "leader": name + " L", "members": [name + c for c in "abcd"]})[1]
    lg = call("POST", "/api/login", {"username": t["username"], "password": t["password"]})[1]
    return t, {"Authorization": "Bearer " + lg["token"]}


def cast():
    return call("GET", "/api/broadcast")[1]


def clocks(code):
    d = call("GET", "/api/dashboard")[1]
    return d["hunt"]["seconds"], next(t for t in d["teams"] if t["code"] == code)["clock"]["seconds"]


pause = lambda body=None, h=ADMIN: call("POST", "/api/admin/pause", body, h)
announce = lambda body, h=ADMIN: call("POST", "/api/admin/announce", body, h)
resume = lambda h=ADMIN: call("POST", "/api/admin/resume", None, h)
rapid = lambda h: call("GET", "/api/rapid/state", None, h)[1]["pending"]
market = lambda h: call("GET", "/api/market/state", None, h)[1]

(ta, ha), (tb, hb) = team("Alpha"), team("Bravo")
A, B = ta["code"], tb["code"]
hadm = {"Authorization": "Bearer " + call("POST", "/api/login", {"username": "admin", "password": "admin"})[1]["token"]}

# ---- contract, access, validation
st, b0, hd = send("GET", "/api/broadcast")
check("anyone can read the broadcast", st == 200 and set(b0) == KEYS, b0)
check("it is never cached", hd["Cache-Control"] == "no-store", hd["Cache-Control"])
check("the game starts unpaused", b0 == {"id": b0["id"], "paused": False, "kind": "", "title": "", "message": "",
                                         "paused_ms": 0, "total_paused_ms": 0}, b0)
for what in ("pause", "announce", "resume"):
    check(f"{what} is for organisers only", call("POST", f"/api/admin/{what}", {"message": "x"})[0] == 403
          and call("POST", f"/api/admin/{what}", {"message": "x"}, ha)[0] == 403)
for name, body in (("no message", {"title": "Hi"}), ("a blank message", {"message": " \n "}), ("501 characters", {"message": "x" * 501}),
                   ("a long title", {"title": "x" * 81, "message": "x"})):
    check(f"an announcement with {name} is refused", announce(body)[0] == 422)
check("a pause message over 500 is refused", pause({"message": "x" * 501})[0] == 422)
check("none of that paused the game", cast() == b0, cast())
check("resume while running changes nothing", resume() == (200, b0), resume())

# ---- the hunt is on: a Round 5 question for A, a Round 7 market for B
call("POST", "/api/admin/hunt/start", {}, ADMIN)
for code, upto in ((A, 5), (B, 7)):
    for n in range(1, upto):
        call("PUT", f"/api/admin/teams/{code}/rounds/{n}", {"status": "completed", "score": 10}, ADMIN)
check("round 5 starts", call("POST", "/api/rapid/start", {}, ha)[0] == 200)
check("round 7 starts", call("POST", "/api/market/start", {}, hb)[0] == 200)
check("a market job is out", call("POST", "/api/market/job", {"tier": "big"}, hb)[1]["job"] is not None)
check("a rapid question is out", call("POST", "/api/rapid/next", {}, ha)[0] == 200)
time.sleep(2)

st, p = pause()     # no body at all
check("pause answers with the contract", st == 200 and set(p) == KEYS and p["paused"] and p["kind"] == "pause"
      and p["title"] == p["message"] == "" and p["id"] == b0["id"] + 1, p)
q0, m0, c0 = rapid(ha), market(hb), clocks(A)
check("the clocks were running", c0[0] >= 1 and c0[1] >= 1 and q0["remaining_ms"] > 0, (c0, q0))

# ---- the gate
for path, body in (("rapid/answer", {"idx": 0, "choice": "x"}), ("rapid/next", {}), ("market/buy", {"item": "shield"}), ("nothing/here", {})):
    st, r, hd = send("POST", "/api/" + path, body, {**ha, "Origin": "http://phone.test"})
    check(f"teams get 423 on {path}", st == 423 and r == {"detail": "The game is paused by the organisers"}, (st, r))
    check("  with CORS headers", hd["Access-Control-Allow-Origin"] == "*", dict(hd))
check("without a login too", call("POST", "/api/rapid/next", {})[0] == 423)
check("a wrong organiser key does not help", call("POST", "/api/rapid/next", {}, {**ha, "X-Admin-Key": "nope\u00e9"})[0] == 423)
check("reading still works", call("GET", "/api/me", None, ha)[0] == 200)
st, lg = call("POST", "/api/login", {"username": ta["username"], "password": ta["password"]})
check("so does logging in", st == 200)
check("and logging out", urllib.request.urlopen(urllib.request.Request(BASE + "/api/logout", method="POST", headers={
    "Authorization": "Bearer " + lg["token"]})).status == 204)
st, tc = call("POST", "/api/teams", {"team_name": "Late", "leader": "L", "members": list("abcd")})
check("and registering", st == 201, tc)
check("the admin account can still play", call("POST", "/api/vault/start", {}, hadm)[0] == 200)
check("and so can the organiser key", call("POST", "/api/vault/start", {}, {**hadm, **ADMIN})[0] == 200
      and call("POST", "/api/vault/start", {}, ADMIN)[0] == 401)
check("organiser controls work", call("PUT", f"/api/admin/teams/{tc['code']}/rounds/1", {"status": "completed", "score": 1}, ADMIN)[0] == 200)

# ---- an announcement replaces it, on the same pause
time.sleep(1)
st, n1 = announce({"title": " Lunch ", "message": "\n Back at 2.\n\nBring your phones. \n"})
check("an announcement replaces the pause", st == 200 and set(n1) == KEYS and n1["id"] == p["id"] + 1 and n1["paused"]
      and n1["kind"] == "announcement" and n1["title"] == "Lunch", n1)
check("line breaks inside it stay", n1["message"] == "Back at 2.\n\nBring your phones.", n1["message"])
check("the pause was not restarted", n1["paused_ms"] >= 1000 and n1["paused_ms"] == n1["total_paused_ms"], n1)
_, n2 = pause({"message": "Hold on"})
check("a pause can replace it back", (n2["id"], n2["kind"], n2["title"], n2["message"]) == (n1["id"] + 1, "pause", "", "Hold on")
      and n2["paused_ms"] >= n1["paused_ms"], n2)
check("everyone sees the latest", {**cast(), "paused_ms": 0, "total_paused_ms": 0} == {**n2, "paused_ms": 0, "total_paused_ms": 0})
last, up = 0, True
for _ in range(20):
    ms = cast()["total_paused_ms"]
    up, last = up and ms >= last, ms
check("the paused time only goes up", up)

# ---- wait until the question's whole window would have run out
wait = max(0, q0["window_ms"] + 2500 - cast()["paused_ms"]) / 1000
print(f"     (waiting {wait:.0f} s, longer than the question's window)")
time.sleep(wait)
check("the question still has the same time left", rapid(ha)["remaining_ms"] == q0["remaining_ms"], (q0["remaining_ms"], rapid(ha)))
m1 = market(hb)
check("the market is frozen", m1["remaining_ms"] == m0["remaining_ms"] and m1["job"] == m0["job"], (m0, m1))
check("the hunt and team clocks are frozen", clocks(A) == c0, (c0, clocks(A)))


def restart(change=None):
    """Stop the server, optionally edit its database, start it again."""
    port = BASE.rsplit(":", 1)[1]
    subprocess.run(["fuser", "-k", f"{port}/tcp"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    time.sleep(1)
    if change:
        with sqlite3.connect(BACKEND + "/data/hunt.db") as c:
            for sql in change:
                c.execute(sql)
        c.close()
    subprocess.Popen([UVICORN, "app.main:app", "--port", port, "--log-level", "warning"], cwd=BACKEND, start_new_session=True)
    for _ in range(60):
        try:
            return call("GET", "/api/health")
        except OSError:
            time.sleep(0.5)
    sys.exit("the server did not come back")


if BACKEND:
    was = cast()
    restart()
    now = cast()
    check("a restart keeps the pause", {k: now[k] for k in ("id", "paused", "kind", "message")} ==
          {k: was[k] for k in ("id", "paused", "kind", "message")} and now["paused_ms"] >= was["paused_ms"] + 900, (was, now))
    check("and the frozen clocks", rapid(ha)["remaining_ms"] == q0["remaining_ms"] and clocks(A) == c0
          and market(hb)["remaining_ms"] == m0["remaining_ms"])
    # A reboot restarts the steady clock near 0. Same thing: move everything stored to a much later one.
    restart(["UPDATE game_clock SET boot='earlier', frozen_mono=frozen_mono+1e7, began_mono=began_mono+1e7",
             "UPDATE rapid_teams SET issued_at=issued_at+1e7",
             "UPDATE market_teams SET start_mono=start_mono+1e7, job_issued=job_issued+1e7"])
    check("so does a reboot during the pause", abs(rapid(ha)["remaining_ms"] - q0["remaining_ms"]) <= 1 and clocks(A) == c0
          and cast()["paused_ms"] >= now["paused_ms"], (q0, rapid(ha), cast()))

# ---- resume: on from where it stopped
before = cast()
st, r = resume()
t0 = time.time()
check("resume answers with the contract", st == 200 and set(r) == KEYS and r["id"] == before["id"] + 1 and not r["paused"]
      and (r["kind"], r["title"], r["message"], r["paused_ms"]) == ("", "", "", 0), r)
check("the pause is added to the total", before["total_paused_ms"] + GRACE <= r["total_paused_ms"] <= before["total_paused_ms"] + GRACE + 1500, (before, r))
check("resuming twice is harmless", resume() == (200, r))
check("the gate opens at once", call("POST", "/api/rapid/next", {}, ha)[0] == 200)
time.sleep(max(0, t0 + 1.5 - time.time()))
check("the clocks wait for every screen to come back", abs(rapid(ha)["remaining_ms"] - q0["remaining_ms"]) <= 1
      and abs(market(hb)["remaining_ms"] - m0["remaining_ms"]) <= 1, (q0, rapid(ha)))

# paused again within that grace: same instant, nothing counted twice
b1 = cast()
_, p2 = pause()
seen = [b1["total_paused_ms"], p2["total_paused_ms"], cast()["total_paused_ms"]]
time.sleep(2)
p3 = cast()
check("a pause within the grace never lowers the total", seen == sorted(seen) and p3["total_paused_ms"] >= seen[-1], (seen, p3))
check("  and counts no time twice", 700 <= p3["total_paused_ms"] - b1["total_paused_ms"] <= 1900 and p3["paused_ms"] >= 2000, (b1, p3))
check("  and the clocks have not moved", abs(rapid(ha)["remaining_ms"] - q0["remaining_ms"]) <= 1 and clocks(A) == c0, rapid(ha))
r = resume()[1]
t0 = time.time()
time.sleep(1)
check("resuming again adds no second grace", resume() == (200, r))
time.sleep(max(0, t0 + GRACE / 1000 + 0.05 - time.time()))
q1, m2, c1 = rapid(ha), market(hb), clocks(A)
check("then the question goes on, no jump", 0 < q0["remaining_ms"] - q1["remaining_ms"] < 1000, (q0["remaining_ms"], q1))
check("the market goes on, no jump", 0 < m0["remaining_ms"] - m2["remaining_ms"] < 1000 and m2["job"], m2)
check("the clocks go on, no jump", all(0 <= y - x <= 2 for x, y in zip(c0, c1)), (c0, c1))
time.sleep(2.2)
c2 = clocks(A)
check("and they are running", all(y - x >= 2 for x, y in zip(c1, c2)) and rapid(ha)["remaining_ms"] < q1["remaining_ms"] - 2000
      and market(hb)["remaining_ms"] < m2["remaining_ms"] - 2000, (c1, c2))
st, v = call("POST", "/api/rapid/answer", {"idx": q0["idx"], "choice": "zz"}, ha)
check("the answer is in time", st == 200 and v["late"] is False and v["ms"] < 10000, v)

if BACKEND:
    c3, total = clocks(A), cast()["total_paused_ms"]
    restart()
    c4 = clocks(A)
    check("a restart while running keeps the offsets", all(0 <= y - x <= 8 for x, y in zip(c3, c4))
          and cast()["total_paused_ms"] == total, (c3, c4))
    pause()
    m3, r = market(hb)["remaining_ms"], resume()[1]
    t0 = time.time()
    restart()
    lost, due = m3 - market(hb)["remaining_ms"], max(0, (time.time() - t0) * 1000 - GRACE)
    check("a restart within the grace keeps it", abs(lost - due) < 400 and cast()["total_paused_ms"] == r["total_paused_ms"], (lost, due))

# ---- pausing in the middle of a rush: nothing times out, nothing hangs
time.sleep(0.1)
call("POST", "/api/rapid/next", {}, ha)
with concurrent.futures.ThreadPoolExecutor(12) as ex:
    slow, bad = 0.0, []
    for i in range(20):
        busy = [ex.submit(call, "POST", "/api/rapid/next", {}, ha) for _ in range(3)] + \
               [ex.submit(call, "GET", "/api/market/state", None, hb) for _ in range(3)] + \
               [ex.submit(call, "GET", "/api/dashboard") for _ in range(2)]
        t = time.time()
        ok = (resume if i % 2 else pause)()[0]
        slow = max(slow, time.time() - t)
        bad += [x for x in [ok, *(f.result()[0] for f in busy)] if x not in (200, 423)]
        q = rapid(ha)
        bad += [] if q and q["idx"] == 1 else [("question lost", q)]
check("pausing under load", not bad and slow < 5, (bad, slow))

# ---- a reset keeps the pause and the offsets
_, x = announce({"message": "Resetting"})
check("reset works while paused", call("POST", "/api/admin/reset", {"scope": "everything", "confirm": "RESET"}, ADMIN)[0] == 200)
y = cast()
check("the pause survives a full reset", (y["id"], y["paused"], y["message"]) == (x["id"], True, "Resetting")
      and y["total_paused_ms"] >= x["total_paused_ms"], (x, y))
if BACKEND:
    restart()
    check("also after a restart", cast()["paused"] and cast()["total_paused_ms"] >= y["total_paused_ms"], cast())
check("and ends on resume", resume()[1]["paused"] is False)

print("\nALL PASSED" if not fails else f"\n{fails} FAILED")
sys.exit(bool(fails))
