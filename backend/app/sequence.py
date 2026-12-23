"""The hunt as one game: rounds open one after another, and a game clock.

A team can only enter a round once every round before it is behind them:
finished, closed by the organisers, or skipped for that team by an organiser.
The admin account can open anything. test1 / test2 / test3 / test4 follow the sequence like a
real team, but don't have to wait for the organisers to open a round.

A team's game time runs from the moment it starts its first round until it
finishes its last one (or the organisers end the hunt).
"""
from __future__ import annotations

import sqlite3
from datetime import datetime, timezone

from . import gameclock

# Tables that note when a team started each round.
START_TABLES = {
    1: "whisper_teams", 2: "spot_teams", 3: "vault_teams", 4: "maze_teams", 5: "rapid_teams",
    6: "shadow_teams", 7: "market_teams", 8: "ghost_teams", 9: "keys_teams", 10: "guard_teams",
}
PASSED = ("done", "closed", "skipped")
TESTERS = ("test1", "test2", "test3", "test4")


def init_tables(conn: sqlite3.Connection) -> None:
    conn.execute("CREATE TABLE IF NOT EXISTS hunt_meta (key TEXT PRIMARY KEY, value TEXT)")
    conn.execute(
        """CREATE TABLE IF NOT EXISTS round_skips (
            team_code TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
            round_no  INTEGER NOT NULL,
            PRIMARY KEY (team_code, round_no))"""
    )


# ---------------------------------------------------------------- sequence
def access(conn: sqlite3.Connection, code: str) -> dict[int, str]:
    """Round number -> done | playing | open | waiting (next, but the organisers
    have not opened it) | sealed (earlier rounds first) | closed | skipped."""
    row = conn.execute("SELECT username FROM teams WHERE code = ?", (code,)).fetchone()
    user = ((row["username"] if row else "") or "").lower()
    own = {r["round_no"]: r["status"] for r in conn.execute(
        "SELECT round_no, status FROM team_rounds WHERE team_code = ?", (code,))}
    skips = {r["round_no"] for r in conn.execute(
        "SELECT round_no FROM round_skips WHERE team_code = ?", (code,))}
    out: dict[int, str] = {}
    blocked = False
    for r in conn.execute("SELECT number, status FROM rounds ORDER BY number").fetchall():
        n, mine = r["number"], own.get(r["number"], "pending")
        if mine == "completed":
            a = "done"
        elif user == "admin":
            a = "playing" if mine == "in_progress" else "open"
        elif r["status"] == "closed":
            a = "closed"
        elif n in skips:
            a = "skipped"
        elif mine == "in_progress":
            a = "playing"
        elif blocked:
            a = "sealed"
        elif r["status"] == "live" or user in TESTERS:
            a = "open"
        else:
            a = "waiting"
        out[n] = a
        blocked = blocked or a not in PASSED
    return out


def round_status(conn: sqlite3.Connection, number: int, code: str | None = None) -> str:
    """upcoming | live | closed: for everyone, or as one team sees it."""
    row = conn.execute("SELECT status FROM rounds WHERE number = ?", (number,)).fetchone()
    base = row["status"] if row else "upcoming"
    if not code:
        return base
    a = access(conn, code).get(number, "sealed")
    if a == "done":
        return "closed" if base == "closed" else "live"
    return {"playing": "live", "open": "live", "closed": "closed", "skipped": "closed"}.get(a, "upcoming")


# -------------------------------------------------------------- game clock
def _time(iso: str | None) -> datetime | None:
    if not iso:
        return None
    t = datetime.fromisoformat(iso)
    return t if t.tzinfo else t.replace(tzinfo=timezone.utc)


def _secs(a: datetime, b: datetime) -> int:
    return max(0, int((b - a).total_seconds()))


def _meta(conn: sqlite3.Connection, key: str) -> datetime | None:
    row = conn.execute("SELECT value FROM hunt_meta WHERE key = ?", (key,)).fetchone()
    return _time(row["value"]) if row else None


def hunt(conn: sqlite3.Connection) -> dict:
    """The whole event's clock, from "Start the hunt" to "End the hunt"."""
    started, ended = _meta(conn, "started_at"), _meta(conn, "ended_at")
    return {
        "started": started is not None,
        "ended": ended is not None,
        "running": started is not None and ended is None,
        "seconds": _secs(started, ended or gameclock.now()) if started else 0,
    }


def team_clock(conn: sqlite3.Connection, code: str, acc: dict[int, str]) -> dict:
    """This team's total game time, and the time it took over each finished round."""
    starts: dict[int, datetime] = {}
    for n, table in START_TABLES.items():
        row = conn.execute(f"SELECT started_at FROM {table} WHERE team_code = ?", (code,)).fetchone()
        if row and row["started_at"]:
            starts[n] = _time(row["started_at"])
    ends = {r["round_no"]: _time(r["finished_at"]) for r in conn.execute(
        "SELECT round_no, finished_at FROM team_rounds "
        "WHERE team_code = ? AND status = 'completed' AND finished_at IS NOT NULL", (code,))}
    per_round = {n: _secs(starts[n], ends[n]) for n in starts if n in ends}
    if not starts:
        return {"started": False, "running": False, "seconds": 0, "rounds": per_round}
    begin = min(starts.values())
    ended = _meta(conn, "ended_at")
    if ends and all(a == "done" for a in acc.values()):
        stop = max(ends.values())       # finished the hunt
    elif ended:
        stop = ended                    # out of time
    elif ends and all(a in PASSED for a in acc.values()):
        stop = max(ends.values())       # nothing left to play
    else:
        stop = None
    return {"started": True, "running": stop is None,
            "seconds": _secs(begin, stop or gameclock.now()), "rounds": per_round}


# ------------------------------------------------------------------ winner
def finished(acc: dict[int, str]) -> bool:
    """The team has played the last round (Round 10 once it exists) and has none left."""
    return bool(acc) and acc[max(acc)] == "done" and all(a in PASSED for a in acc.values())


def standing(t: dict) -> tuple:
    """Sort key for a dashboard team, best first; equal keys share a place.

    Teams that finished the hunt come before teams that did not. Then most gold.
    Level finishers: least game time. Level unfinished teams: most rounds
    completed (their clocks are still running, so time says nothing yet)."""
    if t["finished"]:
        return (0, -t["total_score"], t["clock"]["seconds"] if t["clock"]["started"] else float("inf"))
    return (1, -t["total_score"], -t["completed"])


def crew_that_counts(conn: sqlite3.Connection, teams: list[dict]) -> list[dict]:
    """The real teams, in the order given. While no real team is registered, the
    test teams that are playing count, for rehearsals."""
    users = {r["code"]: (r["username"] or "").lower() for r in conn.execute("SELECT code, username FROM teams")}
    # Asked of the registered teams, not of [teams]: with every real team terminated, a test team must not win.
    if any(u != "admin" and u not in TESTERS for u in users.values()):
        return [t for t in teams if users.get(t["code"]) not in ("admin", *TESTERS)]
    return [t for t in teams if users.get(t["code"]) in TESTERS and t["clock"]["started"]]


def finish_places(conn: sqlite3.Connection, teams: list[dict]) -> dict[str, int]:
    """Who crossed the line 1st, 2nd ... by the clock, for teams that finished the hunt.

    This is not who is winning (see [standing]): it is told to the team itself, and
    no later finisher can change it. A test team never pushes a real one down."""
    at = {t["code"]: max(_time(r["finished_at"]) for r in t["rounds"] if r["finished_at"])
          for t in teams if t["finished"] and any(r["finished_at"] for r in t["rounds"])}
    crew = [at[t["code"]] for t in crew_that_counts(conn, teams) if t["code"] in at]
    return {code: 1 + sum(other < mine for other in crew) for code, mine in at.items()}


def result(conn: sqlite3.Connection, teams: list[dict]) -> dict:
    """Who won: the best [standing]. Level teams share the place.

    It is only decided once nobody can overtake any more: every registered team
    has finished the last round, or the hunt ended: by the organisers, or by the
    final call (finalcall.py) when nobody followed the first finisher in time.
    [teams] are the dashboard's teams, already ranked."""
    crew = crew_that_counts(conn, teams)
    ended = _meta(conn, "ended_at") is not None
    decided = bool(crew) and (ended or all(t["finished"] for t in crew)) and any(t["total_score"] > 0 for t in crew)
    if not decided:
        return {"decided": False, "waiting": sum(not t["finished"] for t in crew), "id": "", "places": []}
    places, prev = [], None
    for i, t in enumerate(crew, start=1):
        key = standing(t)
        places.append({"code": t["code"], "place": i if key != prev else places[-1]["place"]})
        prev = key
    marks = ",".join("?" * len(crew))
    last = conn.execute(f"SELECT MAX(finished_at) FROM team_rounds WHERE team_code IN ({marks})",
                        [t["code"] for t in crew]).fetchone()[0]
    winners = "-".join(p["code"] for p in places if p["place"] == 1)
    return {"decided": True, "waiting": 0, "id": f"{winners}@{last or ''}", "places": places}


# --------------------------------------------------------------- organiser
def mark_started(conn: sqlite3.Connection) -> None:
    conn.execute("INSERT OR IGNORE INTO hunt_meta (key, value) VALUES ('started_at', ?)",
                 (gameclock.now().isoformat(),))
    conn.execute("DELETE FROM hunt_meta WHERE key = 'ended_at'")


def start(conn: sqlite3.Connection) -> None:
    """Open every round; the sequence decides which one each team may enter."""
    conn.execute("UPDATE rounds SET status = 'live'")
    mark_started(conn)


def end(conn: sqlite3.Connection) -> None:
    conn.execute("UPDATE rounds SET status = 'closed'")
    conn.execute("INSERT OR IGNORE INTO hunt_meta (key, value) VALUES ('ended_at', ?)",
                 (gameclock.now().isoformat(),))


def set_skip(conn: sqlite3.Connection, code: str, number: int, skip: bool) -> None:
    if skip:
        conn.execute("INSERT OR IGNORE INTO round_skips (team_code, round_no) VALUES (?, ?)", (code, number))
    else:
        conn.execute("DELETE FROM round_skips WHERE team_code = ? AND round_no = ?", (code, number))


def clear(conn: sqlite3.Connection, number: int | None = None) -> None:
    """After a reset: one round's skips, or all skips and the hunt clock."""
    if number is not None:
        conn.execute("DELETE FROM round_skips WHERE round_no = ?", (number,))
        return
    conn.execute("DELETE FROM round_skips")
    conn.execute("DELETE FROM hunt_meta WHERE key IN ('started_at', 'ended_at', 'awards', 'final_call')")
