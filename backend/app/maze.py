"""Round 4 - Shifting Maze.

Three mazes per team, from the team's own set (10 sets, never shared). Each maze
is a grid of tiles. Some tiles are "spinners": every few moves they turn 90
degrees (clockwise or anticlockwise), opening some paths and closing others.
Teams can see every spinner, its direction and when the next turn happens, and
can preview the maze after the next turn. They plan a route through the future
layout, not the current one, and may WAIT a move to let a spinner come round.

  Maze 1  7x7,   spinners turn every 3 moves, reach the exit.
  Maze 2  9x9,   spinners turn every 3 moves, grab the key, then the exit.
  Maze 3  11x11, spinners turn every 2 moves, grab the key, then the exit.

Score per maze = base points minus 3 per move over par (the fewest possible
moves, found by the solver) and 15 per hint, never below 30% of base. Plus a
speed bonus. The server checks every move; the solution never leaves it.
"""
from __future__ import annotations

import random
import secrets
import sqlite3
from collections import deque
from contextlib import closing
from datetime import datetime, timezone
from typing import Callable

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field

from . import sequence

ROUND_NO = 4

N, E, S, W = 1, 2, 4, 8
# direction -> (row step, col step, my opening, neighbour's opening)
DIRS = {"N": (-1, 0, N, S), "E": (0, 1, E, W), "S": (1, 0, S, N), "W": (0, -1, W, E)}

LEVELS = {
    1: {"size": 7, "every": 3, "spin": 6, "key": False, "base": 100, "par": (26, 32)},
    2: {"size": 9, "every": 3, "spin": 10, "key": True, "base": 150, "par": (44, 54)},
    3: {"size": 11, "every": 2, "spin": 16, "key": True, "base": 200, "par": (70, 84)},
}
N_LEVELS = len(LEVELS)
N_SETS = 10
OVER_PAR_PENALTY = 3
HINT_COST = 15
HINTS_PER_LEVEL = 3
HINT_STEPS = 4
MIN_SHARE = 0.3
BONUS_MAX = 100
BONUS_FULL_SECONDS = 12 * 60
BONUS_ZERO_SECONDS = 35 * 60
MAX_SCORE = sum(c["base"] for c in LEVELS.values()) + BONUS_MAX


# --------------------------------------------------------------- the maze
def rot(m: int, n: int) -> int:
    """Turn a tile's openings clockwise n quarter turns (negative = anticlockwise)."""
    for _ in range(n % 4):
        m = ((m << 1) | (m >> 3)) & 15
    return m


def mask_at(lv: dict, r: int, c: int, t: int) -> int:
    d = lv["spin"].get((r, c))
    b = lv["tiles"][r][c]
    return rot(b, d * (t // lv["every"])) if d else b


def can_move(lv: dict, r: int, c: int, t: int, d: str) -> tuple[int, int] | None:
    dr, dc, a, b = DIRS[d]
    nr, nc = r + dr, c + dc
    n = lv["size"]
    if not (0 <= nr < n and 0 <= nc < n):
        return None
    if mask_at(lv, r, c, t) & a and mask_at(lv, nr, nc, t) & b:
        return nr, nc
    return None


def solve(lv: dict, r: int, c: int, t: int, has_key: bool) -> list[str] | None:
    """Fewest actions (moves or WAIT) to finish from this state, or None."""
    period = 4 * lv["every"]
    need = lv["key"] is not None

    def done(rr, cc, k):
        return (rr, cc) == lv["exit"] and (k or not need)

    start = (r, c, t % period, has_key)
    if done(r, c, has_key):
        return []
    prev: dict = {start: None}
    q = deque([start])
    while q:
        cur = q.popleft()
        cr, cc, ct, ck = cur
        for d in ("N", "E", "S", "W", "WAIT"):
            if d == "WAIT":
                nxt = (cr, cc)
            else:
                nxt = can_move(lv, cr, cc, ct, d)
                if nxt is None:
                    continue
            nk = ck or (lv["key"] is not None and nxt == lv["key"])
            st = (nxt[0], nxt[1], (ct + 1) % period, nk)
            if st in prev:
                continue
            prev[st] = (cur, d)
            if done(nxt[0], nxt[1], nk):
                path = []
                while prev[st] is not None:
                    st, a = prev[st]
                    path.append(a)
                return path[::-1]
            q.append(st)
    return None


def _perfect(rng: random.Random, n: int) -> list[list[int]]:
    cells = [[0] * n for _ in range(n)]
    seen = [[False] * n for _ in range(n)]
    stack = [(0, 0)]
    seen[0][0] = True
    while stack:
        r, c = stack[-1]
        opts = [(r + dr, c + dc, a, b) for dr, dc, a, b in DIRS.values()
                if 0 <= r + dr < n and 0 <= c + dc < n and not seen[r + dr][c + dc]]
        if not opts:
            stack.pop()
            continue
        nr, nc, a, b = rng.choice(opts)
        cells[r][c] |= a
        cells[nr][nc] |= b
        seen[nr][nc] = True
        stack.append((nr, nc))
    return cells


def _static_path(cells, n, a, b) -> list[tuple[int, int]]:
    prev = {a: None}
    q = deque([a])
    while q:
        r, c = q.popleft()
        if (r, c) == b:
            break
        for dr, dc, x, y in DIRS.values():
            nr, nc = r + dr, c + dc
            if 0 <= nr < n and 0 <= nc < n and cells[r][c] & x and cells[nr][nc] & y and (nr, nc) not in prev:
                prev[(nr, nc)] = (r, c)
                q.append((nr, nc))
    path, p = [], b
    while p is not None:
        path.append(p)
        p = prev[p]
    return path[::-1]


def _gen_level(set_no: int, k: int) -> dict:
    cfg = LEVELS[k]
    n = cfg["size"]
    lo, hi = cfg["par"]
    best, best_gap = None, 10 ** 9
    for attempt in range(800):
        rng = random.Random(set_no * 100_003 + k * 7_919 + attempt)
        cells = _perfect(rng, n)
        for _ in range(int(n * n * 0.08)):        # a few loops, so there is choice
            r, c = rng.randrange(n), rng.randrange(n)
            dr, dc, a, b = rng.choice(list(DIRS.values()))
            if 0 <= r + dr < n and 0 <= c + dc < n:
                cells[r][c] |= a
                cells[r + dr][c + dc] |= b
        start, exit_ = (0, 0), (n - 1, n - 1)
        key = None
        if cfg["key"]:
            ds = {p: len(_static_path(cells, n, start, p)) for p in
                  [(r, c) for r in range(n) for c in range(n)]}
            de = {p: len(_static_path(cells, n, exit_, p)) for p in ds}
            far = sorted(ds, key=lambda p: -min(ds[p], de[p]))[:6]
            key = rng.choice(far)
        route = (_static_path(cells, n, start, key) + _static_path(cells, n, key, exit_)[1:]
                 if key else _static_path(cells, n, start, exit_))
        fixed = {start, exit_, key}
        ok = lambda p: p not in fixed and 0 < bin(cells[p[0]][p[1]]).count("1") < 4
        on = [p for p in dict.fromkeys(route) if ok(p)]
        off = [(r, c) for r in range(n) for c in range(n) if ok((r, c)) and (r, c) not in on]
        n_on = min(len(on), cfg["spin"] * 2 // 3)
        chosen = rng.sample(on, n_on) + rng.sample(off, min(len(off), cfg["spin"] - n_on))
        tiles = [row[:] for row in cells]
        spin = {}
        for p in chosen:
            spin[p] = rng.choice((1, -1))
            tiles[p[0]][p[1]] = rot(tiles[p[0]][p[1]], rng.randint(1, 3))
        lv = {"k": k, "size": n, "every": cfg["every"], "tiles": tiles, "spin": spin,
              "start": start, "exit": exit_, "key": key, "base": cfg["base"]}
        sol = solve(lv, *start, 0, False)
        if sol is None:
            continue
        lv["par"] = len(sol)
        static = len(route) - 1
        if lv["par"] >= static + 3 and lo <= lv["par"] <= hi:
            return lv
        gap = 0 if lo <= lv["par"] <= hi else min(abs(lv["par"] - lo), abs(lv["par"] - hi))
        if lv["par"] >= static + 2 and gap < best_gap:
            best, best_gap = lv, gap
    assert best is not None, f"could not build maze set {set_no} level {k}"
    return best


SETS = {s: {k: _gen_level(s, k) for k in LEVELS} for s in range(1, N_SETS + 1)}


def _now() -> datetime:
    return datetime.now(timezone.utc)


class MoveReq(BaseModel):
    dir: str = Field(pattern="^(N|E|S|W|WAIT)$")


def build_router(db: Callable[[], sqlite3.Connection], current_team, require_admin) -> APIRouter:
    router = APIRouter()

    def _is_admin(conn, code: str) -> bool:
        return bool(conn.execute(
            "SELECT 1 FROM teams WHERE code=? AND username='admin' COLLATE NOCASE", (code,)).fetchone())

    def _is_tester(conn, code: str) -> bool:
        """admin, test1, test2, test3, test4: test accounts that can play any round at any time."""
        return bool(conn.execute(
            "SELECT 1 FROM teams WHERE code=? AND LOWER(username) IN ('admin','test1','test2','test3','test4')",
            (code,)).fetchone())

    def _used_sets(conn) -> set[int]:
        return {r["set_no"] for r in conn.execute(
            "SELECT set_no FROM maze_teams WHERE team_code IN "
            "(SELECT code FROM teams WHERE LOWER(COALESCE(username,'')) NOT IN ('admin','test1','test2','test3','test4'))")}

    def _round_status(conn, code: str | None = None) -> str:
        return sequence.round_status(conn, ROUND_NO, code)   # rounds open one after another

    def _begin(conn, code: str, set_no: int) -> None:
        conn.execute("INSERT INTO maze_teams (team_code, set_no, started_at) VALUES (?, ?, ?)",
                     (code, set_no, _now().isoformat()))
        conn.execute("INSERT INTO maze_levels (team_code, lvl) VALUES (?, 1)", (code,))
        _sync_round(conn, code)

    def _wipe(conn, code: str) -> None:
        for t in ("maze_levels", "maze_teams"):
            conn.execute(f"DELETE FROM {t} WHERE team_code=?", (code,))

    def _sync_round(conn, code: str) -> None:
        mt = conn.execute("SELECT * FROM maze_teams WHERE team_code = ?", (code,)).fetchone()
        conn.execute("INSERT OR IGNORE INTO team_rounds (team_code, round_no) VALUES (?, ?)", (code, ROUND_NO))
        if mt is None:
            conn.execute("UPDATE team_rounds SET status='pending', score=0, finished_at=NULL "
                         "WHERE team_code=? AND round_no=?", (code, ROUND_NO))
            return
        pts = conn.execute("SELECT COALESCE(SUM(points),0) FROM maze_levels WHERE team_code=?", (code,)).fetchone()[0]
        done = mt["finished_at"] is not None
        conn.execute("UPDATE team_rounds SET status=?, score=?, finished_at=? WHERE team_code=? AND round_no=?",
                     ("completed" if done else "in_progress", pts + mt["bonus"], mt["finished_at"], code, ROUND_NO))

    def _bonus(seconds: float) -> int:
        if seconds <= BONUS_FULL_SECONDS:
            return BONUS_MAX
        if seconds >= BONUS_ZERO_SECONDS:
            return 0
        return round(BONUS_MAX * (BONUS_ZERO_SECONDS - seconds) / (BONUS_ZERO_SECONDS - BONUS_FULL_SECONDS))

    def _points(lv: dict, moves: int, hints: int) -> int:
        raw = lv["base"] - OVER_PAR_PENALTY * max(0, moves - lv["par"]) - HINT_COST * hints
        return max(round(lv["base"] * MIN_SHARE), raw)

    def _board(lv: dict, mt) -> dict:
        t = mt["clock"]
        e = lv["every"]
        return {
            "size": lv["size"], "tiles": lv["tiles"], "every": e, "clock": t,
            "next_turn_in": e - t % e,
            "spin": [{"r": r, "c": c, "dir": d, "turns": d * (t // e)} for (r, c), d in sorted(lv["spin"].items())],
            "start": list(lv["start"]), "exit": list(lv["exit"]),
            "key": list(lv["key"]) if lv["key"] else None, "has_key": bool(mt["has_key"]),
            "pos": [mt["r"], mt["c"]], "par": lv["par"],
        }

    def _state(conn, code: str) -> dict:
        status = _round_status(conn, code)
        mt = conn.execute("SELECT * FROM maze_teams WHERE team_code = ?", (code,)).fetchone()
        admin = _is_admin(conn, code)
        base = {
            "round_status": status, "started": mt is not None, "finished": False, "level": 0,
            "levels": [], "score": 0, "bonus": 0, "max_score": MAX_SCORE, "board": None,
            "moves": 0, "hints_used": 0, "hints_left": 0, "hint_cost": HINT_COST,
            "elapsed_seconds": 0, "is_admin": admin, "set_no": None, "sets_total": N_SETS,
        }
        if mt is None:
            return base
        if admin:
            base["set_no"] = mt["set_no"]
        rows = {r["lvl"]: r for r in conn.execute("SELECT * FROM maze_levels WHERE team_code=?", (code,))}
        finished = mt["finished_at"] is not None
        cur = N_LEVELS + 1 if finished else mt["level"]
        levels = []
        for k in range(1, N_LEVELS + 1):
            r = rows.get(k)
            lv = SETS[mt["set_no"]][k]
            levels.append({"k": k, "status": "solved" if k < cur else "current" if k == cur else "locked",
                           "points": r["points"] if r else 0, "moves": r["moves"] if r else 0,
                           "par": lv["par"], "size": lv["size"], "base": lv["base"]})
        start = datetime.fromisoformat(mt["started_at"])
        end = datetime.fromisoformat(mt["finished_at"]) if finished else _now()
        pts = sum(r["points"] for r in rows.values())
        out = {**base, "finished": finished, "level": cur, "levels": levels,
               "score": pts + mt["bonus"], "bonus": mt["bonus"],
               "elapsed_seconds": int((end - start).total_seconds())}
        if not finished:
            lv = SETS[mt["set_no"]][cur]
            row = rows[cur]
            out["board"] = _board(lv, mt)
            out["moves"] = row["moves"]
            out["hints_used"] = row["hints"]
            out["hints_left"] = HINTS_PER_LEVEL - row["hints"]
        return out

    def _open(conn, code: str):
        mt = conn.execute("SELECT * FROM maze_teams WHERE team_code=?", (code,)).fetchone()
        if mt is None:
            raise HTTPException(409, "Start Round 4 first")
        if mt["finished_at"]:
            raise HTTPException(409, "You already finished Round 4")
        if _round_status(conn, code) == "closed":
            raise HTTPException(409, "Round 4 is closed")
        return mt

    # ------------------------------------------------------------- team API
    @router.get("/api/maze/state")
    def state(team=Depends(current_team)) -> dict:
        with closing(db()) as conn:
            return _state(conn, team.code)

    @router.post("/api/maze/start")
    def start(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if conn.execute("SELECT 1 FROM maze_teams WHERE team_code=?", (team.code,)).fetchone():
                return _state(conn, team.code)
            if _round_status(conn, team.code) != "live":
                raise HTTPException(409, "Round 4 is still sealed. Finish the rounds before it first, or wait for the organisers.")
            if _is_admin(conn, team.code):
                set_no = min(SETS)
            else:
                free = [n for n in SETS if n not in _used_sets(conn)]
                if not free:
                    raise HTTPException(409, "All Round 4 sets are already taken. Tell an organiser.")
                set_no = secrets.choice(free)
            _begin(conn, team.code, set_no)
            return _state(conn, team.code)

    @router.post("/api/maze/admin/set/{n}")
    def admin_pick_set(n: int, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if not _is_admin(conn, team.code):
                raise HTTPException(403, "Only the admin test account can choose a set")
            if n not in SETS:
                raise HTTPException(404, "No such set")
            _wipe(conn, team.code)
            _begin(conn, team.code, n)
            return _state(conn, team.code)

    @router.post("/api/maze/move")
    def move(req: MoveReq, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            mt = _open(conn, team.code)
            k = mt["level"]
            lv = SETS[mt["set_no"]][k]
            r, c, t = mt["r"], mt["c"], mt["clock"]
            if req.dir == "WAIT":
                nr, nc = r, c
            else:
                nxt = can_move(lv, r, c, t, req.dir)
                if nxt is None:
                    return {"ok": False, "event": "blocked", "message": "A wall blocks that way.",
                            "points": 0, "state": _state(conn, team.code)}
                nr, nc = nxt
            has_key = bool(mt["has_key"])
            event, msg = "moved", ""
            if lv["key"] and not has_key and (nr, nc) == lv["key"]:
                has_key, event, msg = True, "key", "Key collected. Now find the exit."
            conn.execute("UPDATE maze_levels SET moves = moves + 1 WHERE team_code=? AND lvl=?", (team.code, k))
            conn.execute("UPDATE maze_teams SET r=?, c=?, clock=?, has_key=? WHERE team_code=?",
                         (nr, nc, t + 1, int(has_key), team.code))
            pts = 0
            if (nr, nc) == lv["exit"] and (has_key or not lv["key"]):
                row = conn.execute("SELECT * FROM maze_levels WHERE team_code=? AND lvl=?", (team.code, k)).fetchone()
                pts = _points(lv, row["moves"], row["hints"])
                now = _now()
                conn.execute("UPDATE maze_levels SET points=?, solved_at=? WHERE team_code=? AND lvl=?",
                             (pts, now.isoformat(), team.code, k))
                if k == N_LEVELS:
                    secs = (now - datetime.fromisoformat(mt["started_at"])).total_seconds()
                    conn.execute("UPDATE maze_teams SET finished_at=?, bonus=? WHERE team_code=?",
                                 (now.isoformat(), _bonus(secs), team.code))
                    event, msg = "finished", "You escaped the last maze! Round 4 finished."
                else:
                    nlv = SETS[mt["set_no"]][k + 1]
                    conn.execute("UPDATE maze_teams SET level=?, r=?, c=?, clock=0, has_key=0 WHERE team_code=?",
                                 (k + 1, nlv["start"][0], nlv["start"][1], team.code))
                    conn.execute("INSERT OR IGNORE INTO maze_levels (team_code, lvl) VALUES (?, ?)",
                                 (team.code, k + 1))
                    event, msg = "level", f"Maze {k} cleared in {row['moves']} moves (par {lv['par']})."
                _sync_round(conn, team.code)
            elif (nr, nc) == lv["exit"]:
                msg = "The exit is sealed. Find the key first."
            return {"ok": True, "event": event, "message": msg, "points": pts, "state": _state(conn, team.code)}

    @router.post("/api/maze/hint")
    def hint(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            mt = _open(conn, team.code)
            k = mt["level"]
            row = conn.execute("SELECT hints FROM maze_levels WHERE team_code=? AND lvl=?", (team.code, k)).fetchone()
            if row["hints"] >= HINTS_PER_LEVEL:
                raise HTTPException(409, "No hints left for this maze")
            lv = SETS[mt["set_no"]][k]
            path = solve(lv, mt["r"], mt["c"], mt["clock"], bool(mt["has_key"])) or []
            conn.execute("UPDATE maze_levels SET hints = hints + 1 WHERE team_code=? AND lvl=?", (team.code, k))
            return {"hint": path[:HINT_STEPS], "left": len(path), "state": _state(conn, team.code)}

    @router.post("/api/maze/admin/skip")
    def admin_skip(team=Depends(current_team)) -> dict:
        """TESTING: admin/admin only. Clear the current maze at par and move on."""
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if not _is_admin(conn, team.code):
                raise HTTPException(403, "Only the admin test account can skip")
            mt = _open(conn, team.code)
            k = mt["level"]
            lv = SETS[mt["set_no"]][k]
            conn.execute("UPDATE maze_levels SET moves=? WHERE team_code=? AND lvl=?", (lv["par"], team.code, k))
            row = conn.execute("SELECT * FROM maze_levels WHERE team_code=? AND lvl=?", (team.code, k)).fetchone()
            pts = _points(lv, row["moves"], row["hints"])
            now = _now()
            conn.execute("UPDATE maze_levels SET points=?, solved_at=? WHERE team_code=? AND lvl=?",
                         (pts, now.isoformat(), team.code, k))
            if k == N_LEVELS:
                secs = (now - datetime.fromisoformat(mt["started_at"])).total_seconds()
                conn.execute("UPDATE maze_teams SET r=?, c=?, finished_at=?, bonus=? WHERE team_code=?",
                             (lv["exit"][0], lv["exit"][1], now.isoformat(), _bonus(secs), team.code))
                event, msg = "finished", "Skipped the last maze. Round 4 finished."
            else:
                nlv = SETS[mt["set_no"]][k + 1]
                conn.execute("UPDATE maze_teams SET level=?, r=?, c=?, clock=0, has_key=0 WHERE team_code=?",
                             (k + 1, nlv["start"][0], nlv["start"][1], team.code))
                conn.execute("INSERT OR IGNORE INTO maze_levels (team_code, lvl) VALUES (?, ?)",
                             (team.code, k + 1))
                event, msg = "level", f"Maze {k} skipped (scored at par {lv['par']})."
            _sync_round(conn, team.code)
            return {"ok": True, "event": event, "message": msg, "points": pts, "state": _state(conn, team.code)}

    # ------------------------------------------------------------ organisers
    @router.get("/api/admin/maze/overview", dependencies=[Depends(require_admin)])
    def overview() -> dict:
        with closing(db()) as conn:
            rows = conn.execute(
                "SELECT t.code, t.name, m.set_no, m.level, m.finished_at, m.bonus, m.started_at, "
                "(SELECT COALESCE(SUM(points),0) FROM maze_levels l WHERE l.team_code=t.code) AS pts, "
                "(SELECT COALESCE(SUM(moves),0) FROM maze_levels l WHERE l.team_code=t.code) AS moves, "
                "(SELECT COALESCE(SUM(hints),0) FROM maze_levels l WHERE l.team_code=t.code) AS hints "
                "FROM teams t LEFT JOIN maze_teams m ON m.team_code=t.code ORDER BY t.created_at").fetchall()
            status = _round_status(conn)
            admin_codes = {r["code"] for r in conn.execute(
                "SELECT code FROM teams WHERE username='admin' COLLATE NOCASE")}
        teams = [{
            "code": r["code"], "team_name": r["name"], "set": r["set_no"], "level": r["level"] or 0,
            "finished": bool(r["finished_at"]), "score": (r["pts"] or 0) + (r["bonus"] or 0),
            "moves": r["moves"], "hints": r["hints"], "started_at": r["started_at"],
        } for r in rows]
        used = {t["set"] for t in teams if t["set"] and t["code"] not in admin_codes}
        return {"round_status": status, "teams": teams, "sets_total": N_SETS, "sets_free": N_SETS - len(used)}

    @router.post("/api/admin/maze/reset/{code}", dependencies=[Depends(require_admin)])
    def reset(code: str) -> dict:
        code = code.strip().upper()
        with closing(db()) as conn, conn:
            _wipe(conn, code)
            _sync_round(conn, code)
        return {"team": code, "reset": True}

    @router.get("/api/admin/maze-console", response_class=HTMLResponse)
    def console() -> str:
        return CONSOLE_HTML

    return router


def init_tables(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS maze_teams (
            team_code   TEXT PRIMARY KEY REFERENCES teams(code) ON DELETE CASCADE,
            set_no      INTEGER NOT NULL,
            started_at  TEXT NOT NULL,
            finished_at TEXT,
            level       INTEGER NOT NULL DEFAULT 1,
            r           INTEGER NOT NULL DEFAULT 0,
            c           INTEGER NOT NULL DEFAULT 0,
            clock       INTEGER NOT NULL DEFAULT 0,
            has_key     INTEGER NOT NULL DEFAULT 0,
            bonus       INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS maze_levels (
            team_code TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
            lvl       INTEGER NOT NULL,
            moves     INTEGER NOT NULL DEFAULT 0,
            hints     INTEGER NOT NULL DEFAULT 0,
            points    INTEGER NOT NULL DEFAULT 0,
            solved_at TEXT,
            PRIMARY KEY (team_code, lvl)
        );
        """
    )


CONSOLE_HTML = """<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
<title>Shifting Maze - organiser console</title>
<style>
body{font:15px system-ui,sans-serif;background:#0b0f1a;color:#ede6d6;margin:0;padding:24px;max-width:980px}
h1{font-size:20px;color:#e8b64c;margin:0 0 4px}p{color:#8a93a8;margin:4px 0 16px}
input,button{font:inherit;padding:8px 12px;border-radius:8px;border:1px solid #2a3348;background:#151c2c;color:#ede6d6}
button{cursor:pointer}button.go{background:#e8b64c;color:#0b0f1a;border:0;font-weight:700}
table{width:100%;border-collapse:collapse;margin-top:16px}th,td{padding:9px 10px;border-bottom:1px solid #2a3348;text-align:left}
th{color:#8a93a8;font-weight:600;font-size:12px;letter-spacing:1px;text-transform:uppercase}
.pill{padding:3px 10px;border-radius:99px;font-size:12px;background:#2a3348}.live{background:#1d5b4f;color:#9ff0e2}
.err{color:#e5675b;margin-top:10px}.row{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
</style>
<h1>Shifting Maze - Round 4 console</h1><p>Open the round, watch which of the 3 mazes each team is in, and reset a team if needed.</p>
<div class=row><input id=key type=password placeholder="Organiser key" size=26>
<button class=go onclick="save()">Connect</button>
<span id=st class=pill>unknown</span>
<button onclick="setRound('live')">Open round 4</button><button onclick="setRound('closed')">Close round 4</button>
<span id=free style="color:#8a93a8"></span></div>
<div id=err class=err></div>
<table><thead><tr><th>Team</th><th>Code</th><th>Set</th><th>Progress</th><th>Score</th><th>Moves</th><th>Hints</th><th></th></tr></thead><tbody id=rows></tbody></table>
<script>
const $=id=>document.getElementById(id);
let key=localStorage.getItem('wc_key')||'';$('key').value=key;
function save(){key=$('key').value.trim();localStorage.setItem('wc_key',key);load()}
async function call(path,method='GET',body){
  const r=await fetch(path,{method,headers:{'X-Admin-Key':key,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});
  if(!r.ok){let m='Error '+r.status;try{m=(await r.json()).detail||m}catch(e){}throw new Error(m)}
  return r.json();
}
async function setRound(s){try{await call('/api/admin/rounds/4','PUT',{status:s});load()}catch(e){$('err').textContent=e.message}}
async function reset(c){if(!confirm('Reset '+c+' and free its set?'))return;try{await call('/api/admin/maze/reset/'+c,'POST');load()}catch(e){$('err').textContent=e.message}}
async function load(){
  if(!key)return;
  try{
    const d=await call('/api/admin/maze/overview');$('err').textContent='';
    $('st').textContent='round 4: '+d.round_status;$('st').className='pill '+(d.round_status==='live'?'live':'');
    $('free').textContent=d.sets_free+' of '+d.sets_total+' sets still free';
    $('rows').innerHTML=d.teams.map(t=>'<tr><td>'+esc(t.team_name)+'</td><td>'+t.code+'</td><td>'+(t.set?('#'+t.set):'-')+
      '</td><td>'+(t.finished?'finished':t.set?('maze '+t.level+' / 3'):'not started')+'</td><td>'+t.score+'</td><td>'+t.moves+'</td><td>'+t.hints+
      '</td><td>'+(t.set?'<button onclick="reset(\\''+t.code+'\\')">Reset</button>':'')+'</td></tr>').join('');
  }catch(e){$('err').textContent=e.message}
}
function esc(s){return String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
load();setInterval(load,5000);
</script>"""
