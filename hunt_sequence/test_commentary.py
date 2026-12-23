"""TV commentator. No server and no network (Claude is faked):
  python3 test_commentary.py"""
import copy, sys, threading, time
from datetime import datetime, timedelta, timezone
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "backend"))
from app import commentary, guardian  # noqa: E402

fails = 0
START = datetime.now(timezone.utc)
tick = 0
calls = []


def check(name, ok, extra=""):
    global fails
    fails += not ok
    print(("ok   " if ok else "FAIL ") + name, "" if ok else extra)


def team(code, name, rank=1, gold=0, is_test=False):
    return {"code": code, "team_name": name, "is_test": is_test, "rank": rank, "total_score": gold,
            "finished": False, "completed": 0,
            "rounds": [{"round": n, "status": "pending", "score": 0, "finished_at": None} for n in (1, 2)]}


def snap(teams, market=(), guard=()):
    global tick
    tick += 1
    return copy.deepcopy({"updated_at": (START + timedelta(seconds=tick)).isoformat(), "teams": teams,
                          "rounds": [{"number": 1, "name": "Whisper Chain"}, {"number": 2, "name": "Maze"}],
                          "market_feed": list(market), "guard_feed": list(guard)})


def attack(i, item="flip", result="hit", amount=0, attacker="Tigers", target="Lions"):
    return {"id": i, "attacker_name": attacker, "target_name": target, "item": item, "result": result,
            "amount": amount}


def settle(payload):
    """Send a snapshot, wait for the worker to empty the queue, return the lines oldest first."""
    commentary.update(payload)
    end = time.time() + 3
    while time.time() < end and commentary._worker is not None:
        time.sleep(0.01)
    return [x["text"] for x in reversed(commentary.update(payload))]


def fresh(teams=None, live=False, reply=None):
    """A clean commentator that has already taken its baseline."""
    commentary.reset()
    calls.clear()
    guardian.ai_live = lambda: live

    def fake(system, messages, max_tokens=300):
        calls.append(messages[0]["content"])
        if isinstance(reply, Exception):
            raise reply
        return reply

    guardian._call = fake
    teams = teams or [team("A", "Tigers"), team("B", "Lions")]
    commentary.update(snap(teams))
    return teams


def scripted(kind, **facts):
    return [s.format(**facts) for s in commentary.SCRIPTS[kind]]


commentary.MIN_GAP_S = 0

# Baseline
commentary.reset()
guardian.ai_live = lambda: False
busy = [team("A", "Tigers", 1, 100), team("B", "Lions", 2, 50)]
busy[0]["rounds"][0].update(status="completed", score=100, finished_at="t1")
first = snap(busy, [attack(1)], [{"team": "Lions", "guard": 1, "name": "Bhallu", "msgs": 3, "at": "t0"}])
check("baseline is silent", settle(first) == [])
again = dict(first, updated_at=snap(busy)["updated_at"])
check("nothing old is told later", settle(again) == [])

# Each event type
t = fresh()
t[0]["finished"] = True
t[0]["rounds"][1].update(status="completed", score=20, finished_at="t2")
got = settle(snap(t))
check("finish told once, not as a round too", len(got) == 1 and got[0] in scripted("finish", team="Tigers", gold_coins=0), got)

t = fresh()
t[1].update(rank=1, total_score=70)
t[0].update(rank=2, total_score=10)
got = settle(snap([t[1], t[0]]))
check("new sole leader", len(got) == 1 and "Lions" in got[0] and "70" in got[0], got)
check("same leader not repeated", settle(snap([t[1], t[0]])) == got)

t = fresh()
t[0].update(total_score=10)
t[1].update(total_score=10)
check("shared first place is not a leader", settle(snap(t)) == [])

t = fresh()
vault = {"team": "Tigers", "guard": 2, "name": "Bhallu", "msgs": 4, "at": "v1"}
got = settle(snap(t, guard=[vault]))
check("vault break", len(got) == 1 and got[0] in scripted("vault", team="Tigers", guard="Bhallu"), got)

t = fresh()
t[0]["rounds"][0].update(status="completed", score=30, finished_at="r1")
got = settle(snap(t))
check("round completed", len(got) == 1 and got[0] in scripted("round", team="Tigers", round_name="Whisper Chain"), got)

for item, result, amount, kind in (("flip", "hit", 0, "hit"), ("steal", "hit", 30, "steal_hit"),
                                   ("flip", "blocked", 0, "blocked"), ("steal", "blocked", 0, "blocked"),
                                   ("flip", "reflected", 0, "reflected"),
                                   ("steal", "reflected", 30, "steal_reflected")):
    t = fresh()
    got = settle(snap(t, [attack(1, item, result, amount)]))
    want = scripted(kind, team="Tigers", target="Lions", item=item.title(), amount=amount)
    check(f"attack {item} {result}", len(got) == 1 and got[0] in want, got)
check("blocked attack is not told as a hit",
      not set(scripted("blocked", team="a", target="b", item="c"))
      & set(scripted("hit", team="a", target="b", item="c")))

t = fresh()
s = snap(t, [attack(1)], [vault])
got = settle(s)
check("priority: vault before attack", len(got) == 2 and "Bhallu" in got[0], got)
check("no repeats", settle(snap(t, [attack(1)], [vault])) == got)
ids = [x["id"] for x in commentary.update(s)]
check("ids strictly increasing, newest first", ids == sorted(set(ids), reverse=True), ids)
check("line shape", set(commentary.update(s)[0]) == {"id", "text", "age_ms"})

# Test team
t = fresh([team("A", "Tigers"), team("Z", "Admins", is_test=True)])
t[1].update(total_score=500, finished=True)
t[1]["rounds"][0].update(status="completed", score=500, finished_at="x")
got = settle(snap([t[1], t[0]], [attack(1, attacker="Admins")],
                  [{"team": "Admins", "guard": 1, "name": "Bhallu", "msgs": 1, "at": "a"}]))
check("test team skipped", got == [], got)

# Stale snapshot
t = fresh()
old = snap(t, [attack(9)])
settle(snap(t))
check("stale snapshot ignored", settle(old) == [])

# Claude
good = "Arey! Tigers took 30 gold coins from Lions, mass!"
t = fresh(live=True, reply=f'"{good}"')
got = settle(snap(t, [attack(1, "steal", "hit", 30)]))
check("good AI line used", got == [good], got)
check("facts sent as JSON", '"team": "Tigers"' in calls[0], calls)

for label, reply in (("wrong number", "Tigers took 99 gold coins!"), ("missing team", "Someone took 30 gold coins!"),
                     ("multi-line", "Tigers attack!\nWow!"), ("points", "Tigers got 30 points!"),
                     ("link", "Tigers see http://x.in"), ("too long", "Tigers " + "a" * 200),
                     ("exception", RuntimeError("down"))):
    t = fresh(live=True, reply=reply)
    got = settle(snap(t, [attack(1, "steal", "hit", 30)]))
    check(f"AI {label} falls back",
          len(got) == 1 and got[0] in scripted("steal_hit", team="Tigers", target="Lions", amount=30), got)

t = fresh([team("A", "T" * 60), team("B", "L" * 60)])
got = settle(snap(t, [attack(1, "steal", "reflected", 30, "T" * 60, "L" * 60)]))
check("long names stay within 160", len(got) == 1 and len(got[0]) <= 160 and "T" * 41 not in got[0], got)

# Slow Claude
release = threading.Event()
t = fresh(live=True, reply="")
guardian._call = lambda *a, **k: (release.wait(5), "Tigers!")[1]
began = time.time()
commentary.update(snap(t, [attack(1)]))
commentary.update(snap(t, [attack(1)]))
check("update returns while Claude is slow", time.time() - began < 0.5)
release.set()

# Bad input
commentary.reset()
logging_off = commentary.log.disabled
commentary.log.disabled = True
check("bad payload does not raise", commentary.update({}) == [])
commentary.log.disabled = logging_off

print("FAILED" if fails else "ALL OK", fails)
sys.exit(1 if fails else 0)
