"""The final call: the first team to finish the last round starts a countdown.

If no other team reaches the last round (every earlier round behind it) before the
countdown runs out, the hunt ends by itself and the finisher wins. If one does, the
countdown stops and the hunt goes on as usual: see sequence.result.

It runs on the game clock, so a pause stops it. Organisers can cancel it; it then
stays off until that finisher is reset or thrown out.
"""
from __future__ import annotations

import json
import os
import sqlite3
import threading
from contextlib import closing
from datetime import datetime
from typing import Callable

from . import gameclock, sequence, termination

SECONDS = int(os.environ.get("FINAL_CALL_SECONDS", 10 * 60))
ENDED_SHOWN_S = 120         # "time is up" stays on the teams' screens this long
KEY = "final_call"


def _load(conn: sqlite3.Connection) -> dict | None:
    """{state: running | cancelled | ended, code, at}, or None."""
    row = conn.execute("SELECT value FROM hunt_meta WHERE key = ?", (KEY,)).fetchone()
    return json.loads(row["value"]) if row else None


def _save(conn: sqlite3.Connection, call: dict | None) -> None:
    if call is None:
        conn.execute("DELETE FROM hunt_meta WHERE key = ?", (KEY,))
    else:
        conn.execute("INSERT OR REPLACE INTO hunt_meta (key, value) VALUES (?, ?)", (KEY, json.dumps(call)))


def _age(call: dict) -> float:
    return (gameclock.now() - datetime.fromisoformat(call["at"])).total_seconds()


def _ended(conn: sqlite3.Connection) -> bool:
    return conn.execute("SELECT 1 FROM hunt_meta WHERE key = 'ended_at'").fetchone() is not None


def _reached_last(acc: dict[int, str]) -> bool:
    """Finishing the round before is enough: a team need not have pressed Start."""
    last = max(acc)
    return acc[last] in ("open", "playing", "done") or all(a in sequence.PASSED for n, a in acc.items() if n != last)


def _crew(conn: sqlite3.Connection) -> dict[str, dict[int, str]]:
    """Team code -> access, for the teams that can win."""
    out = termination.codes(conn)
    teams = []
    for r in conn.execute("SELECT code FROM teams ORDER BY created_at").fetchall():
        if r["code"] not in out:
            acc = sequence.access(conn, r["code"])
            teams.append({"code": r["code"], "acc": acc, "clock": sequence.team_clock(conn, r["code"], acc)})
    return {t["code"]: t["acc"] for t in sequence.crew_that_counts(conn, teams)}


def _idle(conn: sqlite3.Connection) -> bool:
    """Nothing to do: no countdown noted, and nobody has finished the last round."""
    return _load(conn) is None and conn.execute(
        "SELECT 1 FROM team_rounds WHERE status = 'completed' AND round_no = (SELECT MAX(number) FROM rounds)"
    ).fetchone() is None


def _step(conn: sqlite3.Connection) -> None:
    call = _load(conn)
    if _ended(conn):
        if call and call["state"] == "running":
            _save(conn, None)       # the organisers ended the hunt first
        return
    crew = _crew(conn)
    done = {code for code, acc in crew.items() if sequence.finished(acc)}
    if call and call["code"] not in done:
        _save(conn, None)           # that team was reset or thrown out
        call = None
    if call and call["state"] != "running":
        return
    others = [acc for code, acc in crew.items() if code not in done]
    if len(done) != 1 or not others or any(_reached_last(acc) for acc in others):
        if call:
            _save(conn, None)
    elif call is None:
        _save(conn, {"state": "running", "code": next(iter(done)), "at": gameclock.now().isoformat()})
    elif _age(call) >= SECONDS:
        sequence.end(conn)
        _save(conn, {**call, "state": "ended", "at": gameclock.now().isoformat()})


def tick(db: Callable[[], sqlite3.Connection]) -> None:
    """Start, stop or finish the countdown, whichever is due."""
    if gameclock.is_paused():
        return
    with closing(db()) as conn:
        if _idle(conn):
            return
        with conn:
            conn.execute("BEGIN IMMEDIATE")
            _step(conn)


def cancel(conn: sqlite3.Connection) -> bool:
    call = _load(conn)
    if not call or call["state"] != "running" or _ended(conn):
        return False
    _save(conn, {**call, "state": "cancelled"})
    return True


def status(conn: sqlite3.Connection) -> dict | None:
    """What the screens show: a running countdown, or that it has just run out."""
    call = _load(conn)
    if not call or call["state"] == "cancelled":
        return None
    age, ended = _age(call), _ended(conn)
    if ended != (call["state"] == "ended") or (ended and age > ENDED_SHOWN_S):
        return None
    row = conn.execute("SELECT name FROM teams WHERE code = ?", (call["code"],)).fetchone()
    return {"running": not ended, "seconds": 0 if ended else max(0, int(SECONDS - age + 0.999)), "total": SECONDS,
            "code": call["code"], "team": row["name"] if row else ""}


class Watcher:
    """Ticks every second, so the hunt ends on time even if no screen is asking."""

    def __init__(self, db: Callable[[], sqlite3.Connection]) -> None:
        self._db, self._stop = db, threading.Event()

    def start(self) -> None:
        threading.Thread(target=self._run, name="final-call", daemon=True).start()

    def stop(self) -> None:
        self._stop.set()

    def _run(self) -> None:
        while not self._stop.wait(1):
            try:
                tick(self._db)
            except Exception as e:          # a busy database: the next second tries again
                print(f"final call: {e!r}")
