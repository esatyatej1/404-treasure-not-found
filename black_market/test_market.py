"""End-to-end check of Round 7 (Black Market). Run inside WSL against a THROWAWAY backend copy:
    cd <backend copy> && python3 /path/test_market.py http://localhost:8017
Reads and pokes ./data/hunt.db of that copy (answers, coins, clocks).
"""
import json, sqlite3, sys, time, urllib.error, urllib.request

BASE = sys.argv[1].rstrip("/")
ADMIN = {"X-Admin-Key": "Admin@123#"}
DB = "data/hunt.db"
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


def sql(q, *a):
    with sqlite3.connect(DB) as c:
        r = c.execute(q, a).fetchall()
        c.commit()
        return r


def answer_of(code):
    return json.loads(sql("SELECT job FROM market_teams WHERE team_code=?", code)[0][0])["answer"]


def login(user, pw):
    st, lg = call("POST", "/api/login", {"username": user, "password": pw}); assert st == 200, lg
    return {"code": lg["team"]["code"], "auth": {"Authorization": "Bearer " + lg["token"]}, "name": lg["team"]["team_name"]}


teams = []
for i in range(1, 5):
    st, t = call("POST", "/api/teams", {"team_name": f"M{i}", "leader": f"L{i}", "members": [f"a{i}", f"b{i}", f"c{i}", f"d{i}"]})
    assert st == 201, t
    teams.append(login(t["username"], t["password"]))
A, B, C, D = teams   # D never enters the market

st, b = call("POST", "/api/market/start", headers=A["auth"])
check("start refused while not live", st == 409, str(b))
for _n in range(1, 7):   # rounds open in order: close the earlier ones
    call("PUT", f"/api/admin/rounds/{_n}", {"status": "closed"}, ADMIN)
call("PUT", "/api/admin/rounds/7", {"status": "live"}, ADMIN)
for t in (A, B, C):
    st, s = call("POST", "/api/market/start", headers=t["auth"]); assert st == 200, s
check("starts with 3 coins, 10 min", s["coins"] == 3 and 590_000 < s["remaining_ms"] <= 600_000, str(s["coins"]))
check("shop has 7 items, 3 tiers", len(s["shop"]) == 7 and len(s["tiers"]) == 3)
shop = {i["id"]: i for i in s["shop"]}
check("effect lengths", {k: v["secs"] for k, v in shop.items()} == {"freeze": 30, "flip": 45, "reverse": 20,
      "blackout": 20, "steal": 0, "shield": 90, "mirror": 60}, str(shop))
check("two steals to start with", shop["steal"]["left"] == 2 and shop["flip"]["left"] is None, str(shop["steal"]))
check("every other team is a rival, in the market or not", {x["code"] for x in s["targets"]} == {A["code"], B["code"], D["code"]}, str(s["targets"]))

# --- jobs
st, s = call("POST", "/api/market/job", {"tier": "big"}, A["auth"])
check("job handed out without answer", st == 200 and s["job"] and "answer" not in s["job"], str(s))
st, v = call("POST", "/api/market/answer", {"choice": answer_of(A["code"])}, A["auth"])
check("right answer pays 35 pts + 8 coins", v["correct"] and v["state"]["points"] == 35 and v["state"]["coins"] == 11, str(v))
call("POST", "/api/market/job", {"tier": "small"}, A["auth"])
st, v = call("POST", "/api/market/answer", {"choice": "NOPE"}, A["auth"])
check("wrong answer costs 2 coins", not v["correct"] and v["state"]["coins"] == 9, str(v.get("state", {}).get("coins")))
call("POST", "/api/market/job", {"tier": "small"}, B["auth"])
sql("UPDATE market_teams SET job_issued=job_issued-30 WHERE team_code=?", B["code"])
st, s = call("GET", "/api/market/state", headers=B["auth"])
check("job times out on its own", s["job"] is None and s["last_result"]["timeout"] and s["coins"] == 1, str(s["last_result"]))

# --- attacks
st, r = call("POST", "/api/market/buy", {"item": "freeze", "target": B["code"]}, C["auth"])
check("too few coins refused", st == 409, str(r))
st, r = call("POST", "/api/market/buy", {"item": "freeze", "target": B["code"]}, A["auth"])
check("freeze hits", st == 200 and r["result"] == "hit", str(r))
st, s = call("GET", "/api/market/state", headers=B["auth"])
check("victim sees freeze", 28_000 < s["effects"].get("freeze", 0) <= 30_000, str(s["effects"]))
st, r = call("POST", "/api/market/job", {"tier": "small"}, B["auth"])
check("frozen team can't take a job", st == 409, str(r))
sql("UPDATE market_teams SET coins=30 WHERE team_code=?", C["code"])
st, r = call("POST", "/api/market/buy", {"item": "flip", "target": B["code"]}, C["auth"])
check("victim immune right after a hit", st == 409 and "immune" in r["detail"], str(r))
sql("UPDATE market_fx SET immune_until=0, freeze_until=0")
st, r = call("POST", "/api/market/buy", {"item": "flip", "target": B["code"]}, A["auth"])
check("same attacker cooldown", st == 409 and "moment ago" in r["detail"], str(r))
st, r = call("POST", "/api/market/buy", {"item": "steal", "target": A["code"]}, C["auth"])
check("steal moves 30 points", r["result"] == "hit" and r["state"]["points"] == 30, str(r))
rows = dict(sql("SELECT team_code, score FROM team_rounds WHERE round_no=7"))
check("round scores follow the steal", rows[A["code"]] == 5 and rows[C["code"]] == 30, str(rows))

# --- defence
sql("UPDATE market_fx SET immune_until=0"); sql("UPDATE market_teams SET coins=30")
st, r = call("POST", "/api/market/buy", {"item": "shield"}, B["auth"])
check("shield armed", r["result"] == "armed", str(r))
st, r = call("POST", "/api/market/buy", {"item": "shield"}, B["auth"])
check("no double shield", st == 409, str(r))
st, r = call("POST", "/api/market/buy", {"item": "reverse", "target": B["code"]}, C["auth"])
check("shield blocks", r["result"] == "blocked", str(r))
st, s = call("GET", "/api/market/state", headers=B["auth"])
check("shield used up, no reverse", "shield" not in s["effects"] and "reverse" not in s["effects"], str(s["effects"]))
sql("UPDATE market_fx SET immune_until=0")
sql("UPDATE market_events SET at_mono=at_mono-50")   # past both cooldowns
call("POST", "/api/market/buy", {"item": "mirror"}, B["auth"])
st, r = call("POST", "/api/market/buy", {"item": "blackout", "target": B["code"]}, A["auth"])
check("mirror reflects", r["result"] == "reflected" and r["state"]["effects"].get("blackout", 0) > 0, str(r))

# --- a team that is NOT in Round 7 (playing another round) still gets hit
call("PUT", f"/api/admin/teams/{D['code']}/rounds/1", {"status": "in_progress", "score": 100}, ADMIN)
sql("UPDATE market_fx SET immune_until=0")
sql("UPDATE market_events SET at_mono=at_mono-50")
st, r = call("POST", "/api/market/buy", {"item": "freeze", "target": D["code"]}, C["auth"])
check("can freeze a team outside Round 7", st == 200 and r["result"] == "hit", str(r))
st, fx = call("GET", "/api/market/fx", headers=D["auth"])
check("victim's fx shows freeze + the attack", fx["effects"].get("freeze", 0) > 0 and fx["events"][0]["item"] == "freeze", str(fx))
tg = [x for x in r["state"]["targets"] if x["code"] == D["code"]][0]
check("rival shows the round they are in", tg["round"] == 1 and tg["points"] == 100, str(tg))
sql("UPDATE market_fx SET immune_until=0")
st, r = call("POST", "/api/market/buy", {"item": "steal", "target": D["code"]}, B["auth"])
d_total = next(t for t in call("GET", "/api/dashboard")[1]["teams"] if t["code"] == D["code"])["total_score"]
check("steal comes out of the victim's hunt total", r["result"] == "hit" and d_total == 70, f"{r} total={d_total}")
st, s = call("GET", "/api/market/state", headers=D["auth"])
check("victim still not started in Round 7", not s["started"])

# --- only two steals per team, reverse lands, unlimited others
def clear():
    sql("UPDATE market_fx SET immune_until=0, freeze_until=0")
    sql("UPDATE market_events SET at_mono=at_mono-50")
    sql("UPDATE market_teams SET coins=30")
clear()
st, r = call("POST", "/api/market/buy", {"item": "steal", "target": D["code"]}, B["auth"])
check("second steal allowed, none left", st == 200 and r["result"] == "hit" and
      [i["left"] for i in r["state"]["shop"] if i["id"] == "steal"] == [0], str(r))
clear()
st, r = call("POST", "/api/market/buy", {"item": "steal", "target": D["code"]}, B["auth"])
check("third steal refused, coins kept", st == 409 and "both" in r["detail"] and
      sql("SELECT coins FROM market_teams WHERE team_code=?", B["code"])[0][0] == 30, str(r))
st, r = call("POST", "/api/market/buy", {"item": "reverse", "target": D["code"]}, B["auth"])
st, fx = call("GET", "/api/market/fx", headers=D["auth"])
check("reverse lands for 20 s", 18_000 < fx["effects"].get("reverse", 0) <= 20_000, str(fx))

# --- wait before hitting the same rival again: 45 s after a freeze, 25 s after anything else
def hit(item, ago):
    clear()
    sql("DELETE FROM market_events WHERE attacker=? AND target=?", B["code"], D["code"])
    assert call("POST", "/api/market/buy", {"item": item, "target": D["code"]}, B["auth"])[0] == 200
    sql("UPDATE market_fx SET immune_until=0, freeze_until=0")
    sql("UPDATE market_events SET at_mono=at_mono-? WHERE attacker=? AND target=?", ago, B["code"], D["code"])
    return call("POST", "/api/market/buy", {"item": "freeze", "target": D["code"]}, B["auth"])[0]
check("no second freeze after 40 s", hit("freeze", 40) == 409)
check("second freeze allowed after 46 s", hit("freeze", 46) == 200)
check("other attacks still wait 25 s", hit("flip", 20) == 409 and hit("flip", 26) == 200)

# --- TV feed + progress
sql("UPDATE market_events SET at_mono=(SELECT MAX(at_mono) FROM market_events)")   # the clock shifts above aged them past the 2 min ticker
d = call("GET", "/api/dashboard")[1]
check("TV feed has the attacks", len(d["market_feed"]) >= 4, str(d["market_feed"]))
r7 = [x for x in next(t for t in d["teams"] if t["code"] == A["code"])["rounds"] if x["round"] == 7][0]
check("progress unit MIN of 10", r7["unit"] == "MIN" and r7["total"] == 10, str(r7))

# --- testers kept apart
T1 = login("test1", "Admin@123#")
call("POST", "/api/market/start", headers=T1["auth"])
st, s = call("GET", "/api/market/state", headers=T1["auth"])
check("test team sees no real teams", all(x["code"] not in {A["code"], B["code"], C["code"]} for x in s["targets"]))
st, r = call("POST", "/api/market/buy", {"item": "flip", "target": A["code"]}, T1["auth"])
check("test team can't attack real team", st == 409, str(r))
ADM = login("admin", "admin")
call("POST", "/api/market/start", headers=ADM["auth"])
call("POST", "/api/market/job", {"tier": "medium"}, ADM["auth"])
st, v = call("POST", "/api/market/answer", {"choice": ""}, ADM["auth"])
check("admin skip counts as right", v["correct"], str(v))
st, s = call("POST", "/api/market/admin/coins", headers=ADM["auth"])
check("admin coin boost", s["coins"] >= 28, str(s["coins"]))

# --- time up
sql("UPDATE market_teams SET start_mono=start_mono-700 WHERE team_code=?", A["code"])
st, s = call("GET", "/api/market/state", headers=A["auth"])
check("market closes after 10 min", s["finished"] and s["remaining_ms"] == 0)
st, r = call("POST", "/api/market/job", {"tier": "small"}, A["auth"])
check("no jobs after close", st == 409)
st, s = call("GET", "/api/market/state", headers=C["auth"])
check("closed team can still be hit", A["code"] in {x["code"] for x in s["targets"]})
tr = sql("SELECT status FROM team_rounds WHERE team_code=? AND round_no=7", A["code"])[0][0]
check("round marked completed", tr == "completed", tr)

st, o = call("GET", "/api/admin/market/overview", headers=ADMIN)
check("organiser overview", st == 200 and len(o["feed"]) >= 4)
st, r = call("POST", "/api/admin/reset", {"scope": "round", "round": 7, "confirm": "RESET"}, ADMIN)
check("round 7 reset", st == 200 and sql("SELECT COUNT(*) FROM market_teams")[0][0] == 0
      and sql("SELECT COUNT(*) FROM market_fx")[0][0] == 0, str(r))

print("\nALL PASS" if not fails else f"\n{len(fails)} FAILED: {fails}")
sys.exit(1 if fails else 0)
