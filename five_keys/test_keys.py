"""Round 9 Five Keys: end-to-end API test. Run inside WSL against a THROWAWAY
backend copy (never the real hunt.db):

    python3 test_keys.py http://127.0.0.1:8019 /tmp/k9test/backend

Flow: the team logs in on one laptop, four phones open their QR links (no
login) and each sees only its own card; answers go in on the laptop.
"""
import json
import sqlite3
import sys
import urllib.parse
import urllib.request

BASE, BACKEND = sys.argv[1], sys.argv[2]
sys.path.insert(0, BACKEND)
from app import keys as K  # noqa: E402


def raw(method, path, token=None, body=None):
    req = urllib.request.Request(BASE + path, method=method,
                                 data=None if body is None else json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json",
                                          **({"Authorization": f"Bearer {token}"} if token else {})})
    try:
        with urllib.request.urlopen(req) as r:
            return r.status, r.read(), r.headers.get("Content-Type", "")
    except urllib.error.HTTPError as e:
        return e.code, e.read(), ""


def call(method, path, token=None, body=None, ok=(200,)):
    code, data, _ = raw(method, path, token, body)
    data = json.loads(data or b"null")
    assert code in ok, (method, path, code, data)
    return data


def login(user):
    return call("POST", "/api/login", body={"username": user, "password": "admin" if user == "admin" else "Admin@123#"})["token"]


laptop, admin = login("test1"), login("admin")
team = call("GET", "/api/me", laptop)["code"]
call("POST", f"/api/admin/keys/reset/{team}", admin)
for n in range(1, 9):   # rounds open in order: close the earlier ones
    call("PUT", f"/api/admin/rounds/{n}", admin, {"status": "closed"})

s = call("GET", "/api/keys/state", laptop)
assert not s["started"] and not s["all_joined"] and len(s["seats"]) == 4
keys = [x["key"] for x in s["seats"]]
assert len(set(keys)) == 4

# QR image for phone 1 carries the phone link.
code, png, ctype = raw("GET", "/api/keys/qr/0.png?" + urllib.parse.urlencode(
    {"token": laptop, "base": "https://treasurehunt.xarvis.online"}))
assert code == 200 and ctype == "image/png" and png[:4] == b"\x89PNG", (code, ctype)
assert raw("GET", "/api/keys/qr/0.png?token=bad&base=https://x.y")[0] == 401
call("GET", "/api/keys/phone/NOPE1234", ok=(404,))

for key in keys[:3]:
    p = call("GET", f"/api/keys/phone/{key}")
    assert p["card"] is None and not p["started"]
call("POST", "/api/keys/start", laptop, ok=(409,))      # only 3 of 4 phones joined
call("GET", f"/api/keys/phone/{keys[3]}")
s = call("POST", "/api/keys/start", laptop)
assert s["started"] and s["stage"] == 1 and s["all_joined"]
assert len(s["cards"]) == 1 and s["cards"][0]["card"] == K.INPUT_CARD   # laptop: input only

db = sqlite3.connect(f"{BACKEND}/data/hunt.db")
set_no = db.execute("SELECT set_no FROM keys_teams WHERE team_code=?", (team,)).fetchone()[0]
stages = K.SETS[set_no]["stages"]

for k in range(1, 6):
    seen = set()
    for seat, key in enumerate(keys):
        p = call("GET", f"/api/keys/phone/{key}")
        assert p["stage"] == k and p["card"]["card"] == K.card_for(seat, k), (k, seat, p["card"]["card"])
        assert "answer" not in json.dumps(p)
        seen.add(p["card"]["card"])
    assert seen == {0, 1, 2, 3}
    if k == 2:
        r = call("POST", "/api/keys/answer", laptop, {"answer": "999"})
        assert not r["correct"]
        assert call("POST", "/api/keys/hint", laptop)["hint"]
    ans = stages[k]["answer"] if k != 2 else ",".join(stages[k]["answer"])
    r = call("POST", "/api/keys/answer", laptop, {"answer": ans})
    assert r["correct"], (k, r)
    print(f"stage {k}: ok, +{r['points']}")

p = call("GET", f"/api/keys/phone/{keys[0]}")
assert p["finished"] and p["card"] is None and p["keys"] == 5
s = call("GET", "/api/keys/state", laptop)
assert s["finished"] and s["keys"] == 5
assert s["score"] == 60 * 4 + (60 - 15 - 5) + s["bonus"]
print("score", s["score"], "bonus", s["bonus"])

old = keys[1]
s = call("POST", "/api/keys/seat/1/renew", laptop)
assert s["seats"][1]["key"] != old and not s["seats"][1]["joined"]
call("GET", f"/api/keys/phone/{old}", ok=(404,))

dash = call("GET", "/api/dashboard")
r9 = next(x for x in next(t for t in dash["teams"] if t["code"] == team)["rounds"] if x["round"] == 9)
assert r9["status"] == "completed" and r9["done"] == 5 and r9["unit"] == "KEY", r9
con = call("GET", "/api/admin/console/9", admin)
assert con["slug"] == "keys" and con["sets_total"] == 10
assert len(call("GET", "/api/admin/console/9/answers/1", admin)["items"]) == 5
call("POST", f"/api/admin/keys/reset/{team}", admin)
assert not call("GET", "/api/keys/state", laptop)["started"]
print("ALL OK")
