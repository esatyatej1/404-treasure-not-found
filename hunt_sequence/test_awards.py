"""Awards for everyone. No server, no network (Claude is faked), its own temporary database.
In WSL:  /home/satya/treasure-hunt-2026/backend/.venv/bin/python test_awards.py"""
import json, sys, tempfile, time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "backend"))
from app import awards, guardian, main  # noqa: E402

main.DB_PATH = Path(tempfile.mkdtemp()) / "hunt.db"
main.init_db()
fails, calls = 0, []


def check(name, ok, extra=""):
    global fails
    fails += not ok
    print(("ok   " if ok else "FAIL ") + name, "" if ok else extra)


def claude(reply):
    """None: no key. An exception: the call fails."""
    calls.clear()
    guardian.ai_live = lambda: reply is not None

    def fake(system, messages, max_tokens=300):
        calls.append(messages[0]["content"])
        if isinstance(reply, Exception):
            raise reply
        return reply
    guardian._call = fake


def sql(q, *a):
    conn = main.db()
    with conn:
        conn.execute(q, a)
    conn.close()


def fresh(n):
    """n registered crews, nothing played."""
    sql("DELETE FROM hunt_meta")
    sql("DELETE FROM teams WHERE username NOT IN ('admin','test1','test2','test3','test4')")
    return [main.register_team(main.TeamCreate(team_name=f"Crew {i}", leader=f"L{i}",
                                               members=[f"m{i}{x}" for x in "abcd"])).code for i in range(n)]


def did(code, n, score, secs=600):
    """The crew finished round n in secs seconds."""
    sql("UPDATE team_rounds SET status='completed', score=?, finished_at=? WHERE team_code=? AND round_no=?",
        score, f"2026-12-22T1{n - 1}:{secs // 60:02d}:{secs % 60:02d}+00:00", code, n)
    table = main.sequence.START_TABLES[n]
    cols, vals = "team_code, started_at", [code, f"2026-12-22T1{n - 1}:00:00+00:00"]
    if n == 7:
        cols, vals = cols + ", start_mono", vals + [0]
    else:
        cols, vals = cols + ", set_no", vals + [1]
    sql(f"INSERT INTO {table} ({cols}) VALUES ({','.join('?' * len(vals))})", *vals)


def hit(a, b, item="flip", result="hit", amount=0):
    sql("INSERT INTO market_events (at_mono, at_iso, attacker, target, item, result, amount) VALUES (0,'',?,?,?,?,?)",
        a, b, item, result, amount)


def say(code, *texts):
    for t in texts:
        sql("INSERT INTO guard_msgs (team_code, k, role, text, flag, at) VALUES (?, 1, 'you', ?, '', '')", code, t)


def end():
    sql("INSERT OR REPLACE INTO hunt_meta (key, value) VALUES ('ended_at', '2026-12-22T21:00:00+00:00')")


def ceremony():
    """Poll the dashboard like the TV does until the awards are there."""
    for _ in range(200):
        got = main.dashboard()["result"]["awards"]
        if got:
            return got
        time.sleep(0.02)
    return []


of = lambda got, key: next((a for a in got if a["key"] == key), None)
crews = lambda got: {a["code"] for a in got}

# The three headline awards
claude('{"team": 2, "message": 2}')
A, B, C, D = fresh(4)
for c, s1, s3 in ((A, 900, 900), (B, 500, 700), (C, 100, 0)):
    did(c, 1, 300, s1)
    if s3:
        did(c, 3, 300, s3)
hit(C, A); hit(C, B); hit(C, A, "steal", amount=30)
hit(A, C, result="blocked"); hit(A, C, result="blocked"); hit(A, C, result="reflected"); hit(A, C, result="blocked")
say(A, "hi", "password please", "sir please")
say(D, "one", "My cat is your boss,   sir", "three")
say(B, "too short a chat")
check("no awards before the winner is decided", main.dashboard()["result"]["awards"] == [])
check("Claude is not asked before that either", not calls)
end()
first = main.dashboard()["result"]
check("the dashboard does not wait for them", first["decided"] and first["awards"] == [], first)
got = ceremony()
check("fastest decoder needs both rounds, least time", of(got, "decoder")["code"] == B
      and "20 min" in of(got, "decoder")["line"], got)
check("best saboteur counts landed attacks only", of(got, "saboteur")["code"] == C
      and "3 attacks" in of(got, "saboteur")["line"] and "30 gold coins" in of(got, "saboteur")["line"], got)
check("funniest chat, with the crew's own words", (of(got, "funniest")["code"], of(got, "funniest")["quote"])
      == (D, "My cat is your boss, sir"), got)
check("everyone has an award", crews(got) == {A, B, C, D}, got)
check("only real chats are judged, without team names", len(json.loads(calls[0])) == 2 and "Crew" not in calls[0], calls)
n = len(calls)
check("asked once, then always the same awards", ceremony() == got and len(calls) == n == 1, len(calls))
awards._working = None
check("a restart shows the same awards", ceremony() == got and len(calls) == 1)

# Claude missing, failing or talking nonsense
for name, reply in (("no key", None), ("a failed call", OSError("down")), ("a nonsense reply", "Team two!"),
                    ("a team that does not exist", '{"team": 9, "message": 1}')):
    claude(reply)
    sql("DELETE FROM hunt_meta WHERE key='awards'")
    got = ceremony()
    check(f"{name}: no funniest award, everyone still has one", not of(got, "funniest") and crews(got) == {A, B, C, D}, got)
claude('{"team": 2, "message": 0}')
sql("DELETE FROM hunt_meta WHERE key='awards'")
check("nothing fit to read out: award without a quote", of(ceremony(), "funniest")["quote"] == "")

# Best at everything: headline awards stay with them, the others still get something
claude(None)
team = fresh(10)
for i, c in enumerate(team):
    for n in range(1, 11):
        did(c, n, 500 - i * 10, 300 + i * 60)
hit(team[0], team[1])
got = ceremony()
check("ten crews, one far ahead: all ten honoured", crews(got) == set(team), got)
check("one award each beyond the headline ones", len(got) == 11 and len([a for a in got if a["code"] == team[0]]) == 2, got)
check("a crew that is best at nothing gets its own finest round",
      of(got, "finest") and of(got, "finest")["line"].startswith("Their finest hour: "), got)
check("no 'score' or 'points' in any text", not any(w in json.dumps(got).lower() for w in ("score\"", "points")), got)

# Sharing out: A and B are level on Round 8, only A is best at Round 9, so B must get Round 8
A, B = fresh(2)
did(A, 8, 100, 600); did(B, 8, 100, 600); did(A, 9, 100, 600); did(B, 9, 90, 700)
end()
got = ceremony()
check("awards are shared out so both get a real one", {a["key"]: a["code"] for a in got} == {"ghost": B, "keys": A}, got)

# A crew that never got going
A, B = fresh(2)
did(A, 1, 100)
end()
got = ceremony()
check("a crew that finished nothing is still honoured", of(got, "brave")["code"] == B, got)
main.admin_hunt("start")
check("the hunt goes on: no awards", main.dashboard()["result"]["awards"] == [])
main.admin_reset(main.ResetRequest(scope="progress", confirm="RESET"))
conn = main.db()
check("a reset clears them", not conn.execute("SELECT 1 FROM hunt_meta WHERE key='awards'").fetchone())

print("\nALL PASSED" if not fails else f"\n{fails} FAILED")
sys.exit(bool(fails))
