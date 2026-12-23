"""Organisers: start test1 to test4 at any round (POST /api/admin/testers/jump).

Every round before the chosen one is filled in as if the team had played it: a
random set, random gold and believable times. The rows are the ones the round
itself would have written, so an earlier round opens as finished, Round 10 gets
its keys from Round 9 and the meters on the TV are full. The chosen round and
everything after it are wiped, ready to play.
"""
from __future__ import annotations

import random
import sqlite3
from datetime import timedelta

from . import gameclock, ghost, keys, market, maze, rapid, sequence, shadow, spot, vault, whisper


def _insert(conn: sqlite3.Connection, table: str, **row) -> None:
    conn.execute(f"INSERT INTO {table} ({', '.join(row)}) VALUES ({', '.join('?' * len(row))})", list(row.values()))


def _part(full: int) -> int:
    """Between half and all of a prize."""
    return random.randint(full // 2, full)


def _steps(conn, code: str, start: str, end: str, sets, teams: str, steps: str, prizes: dict[int, int], bonus: int) -> int:
    """Rounds 1, 2, 3 and 9 have the same shape: numbered steps, each with points, plus a speed bonus."""
    won = {k: _part(p) for k, p in prizes.items()}
    extra = random.randint(0, bonus)
    _insert(conn, teams, team_code=code, set_no=random.choice(list(sets)), started_at=start, finished_at=end,
            solved=len(prizes), bonus=extra)
    for k, points in won.items():
        _insert(conn, steps, team_code=code, k=k, points=points, solved_at=end)
    return sum(won.values()) + extra


def _whisper(conn, code, start, end) -> int:
    return _steps(conn, code, start, end, whisper._sets(), "whisper_teams", "whisper_clues",
                  {k: whisper.CLUE_POINTS for k in range(1, 6)}, whisper.BONUS_MAX)


def _spot(conn, code, start, end) -> int:
    sets = spot._sets()
    gold = _steps(conn, code, start, end, sets, "spot_teams", "spot_plates", spot.PLATE_POINTS, spot.BONUS_MAX)
    set_no = conn.execute("SELECT set_no FROM spot_teams WHERE team_code = ?", (code,)).fetchone()[0]
    for d in sets[set_no]["plate1"]["diffs"]:
        _insert(conn, "spot_found", team_code=code, idx=d["idx"])
    return gold


def _vault(conn, code, start, end) -> int:
    return _steps(conn, code, start, end, vault.SETS, "vault_teams", "vault_steps", vault.STEP_POINTS, vault.BONUS_MAX)


def _maze(conn, code, start, end) -> int:
    set_no, total = random.choice(list(maze.SETS)), random.randint(0, maze.BONUS_MAX)
    _insert(conn, "maze_teams", team_code=code, set_no=set_no, started_at=start, finished_at=end,
            level=maze.N_LEVELS, bonus=total)
    for k, lv in maze.SETS[set_no].items():
        over = random.randint(0, 12)
        points = lv["base"] - maze.OVER_PAR_PENALTY * over
        _insert(conn, "maze_levels", team_code=code, lvl=k, moves=lv["par"] + over, points=points, solved_at=end)
        total += points
    return total


def _quiz(conn, code, start, end, sets, teams: str, answers: str, base: int, speed) -> int:
    """Rounds 5 and 6: timed questions, most of them right."""
    set_no, total = random.choice(list(sets)), 0
    qs = sets[set_no]
    _insert(conn, teams, team_code=code, set_no=set_no, started_at=start, finished_at=end, cur=len(qs))
    right = set(random.sample(range(len(qs)), random.randint(len(qs) // 2, len(qs) - 1)))
    for i, q in enumerate(qs):
        points = base + random.randint(0, speed(q)) if i in right else 0
        _insert(conn, answers, team_code=code, idx=i, choice=q["answer"] if i in right else None, correct=int(i in right),
                ms=random.randint(q["window_ms"] // 4, q["window_ms"]), points=points)
        total += points
    return total


def _rapid(conn, code, start, end) -> int:
    return _quiz(conn, code, start, end, rapid.SETS, "rapid_teams", "rapid_answers", rapid.BASE_POINTS,
                 lambda q: rapid.SPEED_POINTS)


def _shadow(conn, code, start, end) -> int:
    return _quiz(conn, code, start, end, shadow.SETS, "shadow_teams", "shadow_answers", shadow.BASE_POINTS,
                 lambda q: q["speed_max"])


def _market(conn, code, start, end) -> int:
    jobs = random.choices([t["points"] for t in market.TIERS.values()], k=random.randint(8, 18))
    _insert(conn, "market_teams", team_code=code, started_at=start, finished_at=end,
            start_mono=market._clock() - market.DURATION_S, coins=random.randint(0, 20), points=sum(jobs),
            solved=len(jobs), wrong=random.randint(0, 4))
    return sum(jobs)


def _ghost(conn, code, start, end) -> int:
    final, bonus = _part(ghost.FINAL_POINTS), random.randint(0, ghost.BONUS_MAX)
    _insert(conn, "ghost_teams", team_code=code, set_no=random.choice(list(ghost.SETS)), started_at=start,
            finished_at=end, step=ghost.N_STEPS, at_ghost=1, final_points=final, bonus=bonus)
    total = final + bonus
    for k in range(ghost.N_PLACES):
        points = _part(ghost.PLACE_POINTS)
        _insert(conn, "ghost_steps", team_code=code, k=k, points=points, found_at=end, seal=ghost.N_SEALS - 1)
        total += points
    return total


def _keys(conn, code, start, end) -> int:
    return _steps(conn, code, start, end, keys.SETS, "keys_teams", "keys_stages",
                  {k: keys.STAGE_POINTS for k in range(1, keys.N_STAGES + 1)}, keys.BONUS_MAX)


# Nobody is ever sent past the last round, so it needs no entry.
FILL = {1: _whisper, 2: _spot, 3: _vault, 4: _maze, 5: _rapid, 6: _shadow, 7: _market, 8: _ghost, 9: _keys}


def _wipe(conn: sqlite3.Connection, code: str, round_tables: dict[int, tuple]) -> None:
    for tables in round_tables.values():
        for table in tables:
            if table == "market_events":
                conn.execute("DELETE FROM market_events WHERE attacker = ? OR target = ?", (code, code))
            else:
                conn.execute(f"DELETE FROM {table} WHERE team_code = ?", (code,))
    conn.execute("DELETE FROM round_skips WHERE team_code = ?", (code,))
    conn.execute("UPDATE team_rounds SET status = 'pending', score = 0, finished_at = NULL WHERE team_code = ?", (code,))


def jump(conn: sqlite3.Connection, code: str, target: int, round_tables: dict[int, tuple]) -> dict:
    """Put one test team at the start of round [target]."""
    row = conn.execute("SELECT username, name FROM teams WHERE code = ?", (code,)).fetchone()
    if row is None or (row["username"] or "").lower() not in sequence.TESTERS:
        raise ValueError("Only test1 to test4 can be moved")      # never a real team
    _wipe(conn, code, round_tables)
    spans = {n: market.DURATION_S if n == 7 else random.randint(240, 840) for n in range(1, target)}
    at = gameclock.now() - timedelta(seconds=sum(spans.values()))
    rounds = []
    for n, secs in spans.items():
        start, at = at, at + timedelta(seconds=secs)
        gold = FILL[n](conn, code, start.isoformat(), at.isoformat())
        conn.execute("UPDATE team_rounds SET status = 'completed', score = ?, finished_at = ? "
                     "WHERE team_code = ? AND round_no = ?", (gold, at.isoformat(), code, n))
        rounds.append({"round": n, "score": gold, "finished_at": at.isoformat()})
    return {"code": code, "username": row["username"], "team_name": row["name"], "rounds": rounds,
            "gold": sum(r["score"] for r in rounds)}
