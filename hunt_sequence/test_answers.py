"""The organisers' answer book, and the set each team is playing.
Run in WSL from a THROWAWAY backend copy (never the real hunt.db):
  python3 test_answers.py http://127.0.0.1:8062"""
import json, sys, urllib.error, urllib.request

BASE = sys.argv[1].rstrip("/")
fails = 0


def call(method, path, body=None, h=None):
    req = urllib.request.Request(BASE + path, method=method, headers={"Content-Type": "application/json", **(h or {})},
                                 data=None if body is None else json.dumps(body).encode())
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.loads(r.read() or b"null")
    except urllib.error.HTTPError as e:
        return e.code, json.loads(e.read() or b"null")


def check(name, ok, extra=""):
    global fails
    fails += not ok
    print(("ok   " if ok else "FAIL ") + name, "" if ok else extra)


def login(u, p):
    return {"Authorization": "Bearer " + call("POST", "/api/login", {"username": u, "password": p})[1]["token"]}


adm, t1 = login("admin", "admin"), login("test1", "Admin@123#")
for path in ("/api/admin/answers", "/api/admin/playing"):
    check(f"{path} is closed to teams and strangers", call("GET", path)[0] == 403 and call("GET", path, h=t1)[0] == 403)

book = {r["number"]: r for r in call("GET", "/api/admin/answers", h=adm)[1]["rounds"]}
check("rounds 1 to 10 are all there", list(book) == list(range(1, 11)))
steps = {1: 5, 2: 3, 3: 9, 4: 3, 5: 20, 6: 12, 8: 5, 9: 5, 10: 5}
for n, count in steps.items():
    s = book[n]["sets"]
    check(f"round {n}: 10 sets of {count} answers", len(s) == 10 and all(len(i) == count for i in s.values()), book[n]["error"])
    check(f"round {n}: nothing blank", all(i["answer"] and i["detail"] and "  ·  " in i["label"] for x in s.values() for i in x))

me = lambda: next(t for t in call("GET", "/api/admin/playing", h=adm)[1]["teams"] if t["username"] == "test1")
tv = lambda n: next(r for t in call("GET", "/api/dashboard")[1]["teams"] if t["code"] == me()["code"]
                    for r in t["rounds"] if r["round"] == n)
CODE = me()["code"]
skip = lambda n: call("PUT", f"/api/admin/teams/{CODE}/rounds/{n}/skip", {"skip": True}, adm)
check("nothing started: no set yet", me()["now"] is None and tv(1)["set"] is None)


def play(slug, n):
    st = call("POST", f"/api/{slug}/start", h=t1)
    s = next(r["set"] for r in me()["rounds"] if r["round"] == n)
    check(f"round {n}: set shown to organisers and on the TV", me()["now"] == n and s and tv(n)["set"] == s, (st, me()))
    return book[n]["sets"][str(s)]


# The answers in the book are the ones the game accepts.
for item in play("whisper", 1):
    check(f"round 1 accepts {item['answer']}", call("POST", "/api/whisper/answer", {"answer": item["answer"]}, t1)[1].get("correct"))
skip(2)
for item in play("vault", 3):
    if "Symbol" not in item["label"]:
        r = call("POST", "/api/vault/answer", {"answer": item["answer"]}, t1)
        check(f"round 3 accepts {item['answer']}", r[1].get("correct"), r)
    else:
        import re
        st = call("GET", "/api/vault/state", h=t1)[1]
        syms = re.search(r'"symbols": (\[[^\]]*\])', json.dumps(st))
        syms = json.loads(syms.group(1))
        r = call("POST", "/api/vault/answer", {"answer": ",".join(str(syms.index(x)) for x in item["answer"].split())}, t1)
        check("round 3 accepts the symbols", r[1].get("correct"), r)

ARROW = {"↑": "N", "→": "E", "↓": "S", "←": "W"}


def moves(detail):
    out = []
    for line in detail.split("\n")[1:]:
        for w in line.split(":", 1)[1].split():
            out += ["WAIT"] * int(w[5:] or 1) if w.startswith("wait×") else ["WAIT"] if w == "wait" else [ARROW[w]]
    return out


key = play("maze", 4)
for d in moves(key[0]["detail"]):
    last = call("POST", "/api/maze/move", {"dir": d}, t1)[1]
check("maze 1: the printed route from the start works", last["event"] == "level", last)
for d in moves(key[1]["detail"])[:4]:
    call("POST", "/api/maze/move", {"dir": d}, t1)
for d in ("N", "S", "E", "W", "WAIT"):          # wander off the route
    call("POST", "/api/maze/move", {"dir": d}, t1)
for d in moves(me()["live"]["4"]["detail"]):
    last = call("POST", "/api/maze/move", {"dir": d}, t1)[1]
check("maze 2: the live route works from where they stand", last["event"] == "level", last)
for n in (4, 5, 6):
    skip(n)
call("PUT", f"/api/admin/teams/{CODE}/rounds/4", {"status": "completed"}, adm)
r = call("POST", "/api/market/start", h=t1)
r = call("POST", "/api/market/job", {"tier": "small"}, t1)
job = me()["live"].get("7")
check("round 7: the live job and its answer show", bool(job and job["answer"]), (r, me()))
print("job:", job)
print("\nFAILED" if fails else "\nALL GOOD", fails)
sys.exit(bool(fails))
