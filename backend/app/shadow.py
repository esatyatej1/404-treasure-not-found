"""Round 6 - Shadow Lab.

12 spatial puzzles about solids made of blocks, from the team's own set (10
sets, never shared). The team turns a 3D solid on screen and answers one
question about it. The server starts each question's clock when it hands it
out and stops it when the answer arrives; reloading gains nothing.

Every solid obeys gravity: each block sits on the floor or on another block,
so a solid is a height map (a stack height per floor square). That keeps
"count the hidden blocks" exact.

Three tiers, harder and with more time and more speed points each:
  tier 1 (3x3 floor)   top    shadow from above                  4 grids
                       front  silhouette from the FRONT          4 grids
                       side   silhouette from the RIGHT          4 grids
                       count  how many blocks                    number
  tier 2 (4x3 / 4x4)   count, fill (blocks to complete a box), top, match
  tier 3               net     which flat net folds into this coloured cube
                       shadows which solid casts BOTH shadows shown
                       match   same solid turned (a mirror image is a trap)
                       net     (harder, mirror net among the traps)

Score: 10 for a right answer plus a speed bonus of up to 4 / 6 / 10 points by
tier, 200 in all. One try per question.

Grid conventions (what the client draws):
  top   column = x (left to right), row = z (back at the top, FRONT at the bottom)
  front column = x, row = height (top row first)
  side  seen from the right: column = front .. back, row = height
"""
from __future__ import annotations

import random
import secrets
import sqlite3
import time
from contextlib import closing
from datetime import datetime, timezone
from typing import Callable

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field

from . import sequence

ROUND_NO = 6
N_SETS = 10
BASE_POINTS = 10
GRACE_MS = 1500
# tier -> (answer window ms, max speed points)
TIERS = {1: (45_000, 4), 2: (60_000, 6), 3: (75_000, 10)}
LETTERS = "ABCD"

CUBE_COLOURS = {"Red": "#E24B4A", "Blue": "#378ADD", "Green": "#4FA52B",
                "Yellow": "#EFC127", "Purple": "#9A6BEA", "White": "#F1EDE4"}


def _clock() -> float:
    """Steady clock (see rapid.py): never jumps with the WSL wall clock."""
    return time.monotonic()


def _elapsed_ms(issued: float, now: float) -> int:
    ms = int((now - issued) * 1000)
    return ms if ms >= 0 else 10 ** 9


def _now() -> datetime:
    return datetime.now(timezone.utc)


# ================================================================ solids
# A solid is hs[x][z] = stack height, x = 0..w-1 (left to right),
# z = 0..d-1 (back to FRONT).
def _dims(hs):
    return len(hs), len(hs[0])


def _key(hs) -> tuple:
    return tuple(tuple(c) for c in hs)


def _count(hs) -> int:
    return sum(sum(c) for c in hs)


def _connected(hs) -> bool:
    w, d = _dims(hs)
    cells = {(x, z) for x in range(w) for z in range(d) if hs[x][z] > 0}
    if not cells:
        return False
    seen, todo = set(), [next(iter(cells))]
    while todo:
        c = todo.pop()
        if c in seen:
            continue
        seen.add(c)
        x, z = c
        todo += [n for n in ((x + 1, z), (x - 1, z), (x, z + 1), (x, z - 1)) if n in cells]
    return seen == cells


def _rot(hs):
    """Quarter turn about the vertical axis (a real turn, not a mirror)."""
    w, d = _dims(hs)
    out = [[0] * w for _ in range(d)]
    for x in range(w):
        for z in range(d):
            out[d - 1 - z][x] = hs[x][z]
    return out


def _mirror(hs):
    return [list(c) for c in reversed(hs)]


def _turns(hs):
    out, cur = [], hs
    for _ in range(4):
        out.append(cur)
        cur = _rot(cur)
    return out


def _canon(hs) -> tuple:
    return min((len(t), len(t[0]), _key(t)) for t in _turns(hs))


def _make_solid(rng, w, d, hmax, lo, hi, chiral=False):
    """A random gravity solid that fills its w x d x hmax box's bounds."""
    for _ in range(5000):
        hs = [[0 if rng.random() < 0.22 else rng.randint(1, hmax) for _ in range(d)] for _ in range(w)]
        if not (lo <= _count(hs) <= hi and _connected(hs)):
            continue
        if max(max(c) for c in hs) != hmax:
            continue
        if not any(hs[0]) or not any(hs[-1]):
            continue
        if not any(c[0] for c in hs) or not any(c[-1] for c in hs):
            continue
        if len({v for c in hs for v in c if v}) < 2:
            continue
        if chiral and _canon(hs) == _canon(_mirror(hs)):
            continue
        return hs
    raise RuntimeError("could not build a solid")


def _solid_json(hs, hmax):
    w, d = _dims(hs)
    return {"w": w, "d": d, "h": hmax, "heights": [list(c) for c in hs]}


# ---------------------------------------------------------------- grids
def _grid(w, h, cells) -> dict:
    return {"w": w, "h": h, "cells": sorted([list(c) for c in set(map(tuple, cells))])}


def _gkey(g) -> tuple:
    return g["w"], g["h"], tuple(map(tuple, g["cells"]))


def _top(hs) -> dict:
    w, d = _dims(hs)
    return _grid(w, d, [(x, z) for x in range(w) for z in range(d) if hs[x][z] > 0])


def _cols_grid(heights, hmax) -> dict:
    return _grid(len(heights), hmax, [(i, hmax - 1 - y) for i, m in enumerate(heights) for y in range(m)])


def _front_cols(hs):
    return [max(c) for c in hs]


def _side_cols(hs):
    w, d = _dims(hs)
    return [max(hs[x][z] for x in range(w)) for z in reversed(range(d))]


def _front(hs, hmax):
    return _cols_grid(_front_cols(hs), hmax)


def _side(hs, hmax):
    return _cols_grid(_side_cols(hs), hmax)


def _grid_mirror(g):
    return _grid(g["w"], g["h"], [(g["w"] - 1 - c, r) for c, r in g["cells"]])


def _grid_flip(g):
    return _grid(g["w"], g["h"], [(c, g["h"] - 1 - r) for c, r in g["cells"]])


def _pick_grids(rng, answer, traps, mutate) -> tuple[list[dict], int]:
    """Answer + 3 different wrong grids, traps first. Returns options, answer index."""
    seen = {_gkey(answer)}
    wrong = []
    for g in traps:
        if g and g["cells"] and _gkey(g) not in seen and len(wrong) < 2:
            seen.add(_gkey(g))
            wrong.append(g)
    for _ in range(500):
        if len(wrong) == 3:
            break
        g = mutate()
        if g and g["cells"] and _gkey(g) not in seen:
            seen.add(_gkey(g))
            wrong.append(g)
    assert len(wrong) == 3
    opts = wrong + [answer]
    rng.shuffle(opts)
    return opts, next(i for i, g in enumerate(opts) if _gkey(g) == _gkey(answer))


def _mut_cols(rng, cols, hmax):
    def go():
        c = list(cols)
        for _ in range(rng.choice([1, 1, 2])):
            i = rng.randrange(len(c))
            c[i] = max(0, min(hmax, c[i] + rng.choice([-1, 1])))
        if not any(c):
            return None
        return _cols_grid(c, hmax)
    return go


def _mut_top(rng, hs):
    w, d = _dims(hs)

    def go():
        t = [[1 if hs[x][z] else 0 for z in range(d)] for x in range(w)]
        for _ in range(rng.choice([1, 1, 2])):
            x, z = rng.randrange(w), rng.randrange(d)
            t[x][z] ^= 1
        if not _connected(t):
            return None
        return _top(t)
    return go


# ============================================================ cube nets
FACES = ("U", "D", "N", "S", "E", "W")
_ROLL = {  # new[pos] = old[src]
    "E": {"E": "U", "D": "E", "W": "D", "U": "W"},
    "W": {"W": "U", "D": "W", "E": "D", "U": "E"},
    "S": {"S": "U", "D": "S", "N": "D", "U": "N"},
    "N": {"N": "U", "D": "N", "S": "D", "U": "S"},
}
_STEP = {"E": (1, 0), "W": (-1, 0), "S": (0, 1), "N": (0, -1)}


def _roll(state, d):
    new = dict(state)
    for pos, src in _ROLL[d].items():
        new[pos] = state[src]
    return new


def _fold(cells: dict) -> dict | None:
    """cells {(c, r): colour}. Folds with the printed side out. Returns
    {face: colour} or None if the shape is not a cube net."""
    start = min(cells)
    got: dict[str, str] = {}
    seen = set()

    def walk(cell, state):
        seen.add(cell)
        face = state["D"]
        if face in got:
            raise ValueError
        got[face] = cells[cell]
        for d, (dc, dr) in _STEP.items():
            n = (cell[0] + dc, cell[1] + dr)
            if n in cells and n not in seen:
                walk(n, _roll(state, d))

    try:
        walk(start, {f: f for f in FACES})
    except ValueError:
        return None
    if len(got) != 6:
        return None
    # Rolling stamps the cube from inside; printed-side-out is its mirror (swap U/D).
    got["U"], got["D"] = got["D"], got["U"]
    return got


def _cube_turn(c, axis):
    if axis == "y":   # N -> E -> S -> W -> N
        return {"U": c["U"], "D": c["D"], "E": c["N"], "S": c["E"], "W": c["S"], "N": c["W"]}
    return {"E": c["E"], "W": c["W"], "N": c["U"], "D": c["N"], "S": c["D"], "U": c["S"]}  # about x


def _cube_all(c) -> list[dict]:
    out, todo, seen = [], [c], set()
    while todo:
        x = todo.pop()
        k = tuple(x[f] for f in FACES)
        if k in seen:
            continue
        seen.add(k)
        out.append(x)
        todo += [_cube_turn(x, "y"), _cube_turn(x, "x")]
    return out


def _cube_canon(c) -> tuple:
    return min(tuple(x[f] for f in FACES) for x in _cube_all(c))


def _random_net_shape(rng) -> list[tuple[int, int]]:
    for _ in range(10000):
        cells = {(0, 0)}
        while len(cells) < 6:
            c, r = rng.choice(sorted(cells))
            dc, dr = rng.choice(list(_STEP.values()))
            cells.add((c + dc, r + dr))
        if _fold({x: "x" + str(i) for i, x in enumerate(sorted(cells))}) is None:
            continue
        mc, mr = min(c for c, _ in cells), min(r for _, r in cells)
        return sorted((c - mc, r - mr) for c, r in cells)
    raise RuntimeError("no net")


def _net_json(cells: dict) -> dict:
    w = max(c for c, _ in cells) + 1
    h = max(r for _, r in cells) + 1
    return {"w": w, "h": h, "cells": [[c, r, CUBE_COLOURS[v]] for (c, r), v in sorted(cells.items())]}


def _net_mirror(cells: dict) -> dict:
    w = max(c for c, _ in cells)
    return {(w - c, r): v for (c, r), v in cells.items()}


# ============================================================ questions
def _q_view(rng, kind, w, d, hmax, lo, hi):
    hs = _make_solid(rng, w, d, hmax, lo, hi)
    top, front, side = _top(hs), _front(hs, hmax), _side(hs, hmax)
    if kind == "top":
        ans = top
        traps = [_grid_mirror(top), _grid_flip(top)]
        mut = _mut_top(rng, hs)
        title, prompt = "Top shadow", "Which is its shadow from directly above?"
        hint = "In the answers the FRONT edge is at the bottom."
    elif kind == "front":
        ans = front
        traps = [_grid_mirror(front), side if side["w"] == front["w"] else None]
        mut = _mut_cols(rng, _front_cols(hs), hmax)
        title, prompt = "Front view", "Which is its silhouette seen from the FRONT?"
        hint = "A silhouette is flat: only the tallest stack in each column counts."
    else:
        ans = side
        traps = [_grid_mirror(side), front if front["w"] == side["w"] else None]
        mut = _mut_cols(rng, _side_cols(hs), hmax)
        title, prompt = "Side view", "Which is its silhouette seen from the RIGHT side (R)?"
        hint = "Standing at R and facing the solid, the FRONT edge is on your left."
    opts, ai = _pick_grids(rng, ans, traps, mut)
    return {"type": kind, "kind": "choice", "title": title, "prompt": prompt, "hint": hint,
            "solid": _solid_json(hs, hmax), "options": [{"grid": g} for g in opts], "answer": LETTERS[ai]}


def _q_count(rng, w, d, hmax, lo, hi):
    hs = _make_solid(rng, w, d, hmax, lo, hi)
    return {"type": "count", "kind": "number", "title": "Block count",
            "prompt": "How many blocks make up this solid, hidden ones included?",
            "hint": "Every block rests on the floor or on another block. Turn it to see every stack.",
            "solid": _solid_json(hs, hmax), "options": [], "answer": str(_count(hs))}


def _q_fill(rng, w, d, hmax, lo, hi):
    hs = _make_solid(rng, w, d, hmax, lo, hi)
    return {"type": "fill", "kind": "number", "title": "Fill the box",
            "prompt": f"How many more blocks would turn this into a solid {w} × {d} × {hmax} box?",
            "hint": f"A full box holds {w} × {d} × {hmax} blocks.",
            "solid": _solid_json(hs, hmax), "options": [], "answer": str(w * d * hmax - _count(hs))}


def _move_block(rng, hs, hmax):
    w, d = _dims(hs)
    for _ in range(200):
        t = [list(c) for c in hs]
        src = [(x, z) for x in range(w) for z in range(d) if t[x][z] > 0]
        x, z = rng.choice(src)
        t[x][z] -= 1
        x2, z2 = rng.randrange(w), rng.randrange(d)
        if (x2, z2) == (x, z) or t[x2][z2] >= hmax:
            continue
        t[x2][z2] += 1
        if _connected(t):
            return t
    return None


def _q_match(rng, w, d, hmax, lo, hi, hard):
    hs = _make_solid(rng, w, d, hmax, lo, hi, chiral=True)
    target = _canon(hs)
    answer = _turns(hs)[rng.randint(1, 3)]
    wrong, seen = [], {target}
    cands = [_mirror(hs)]
    for _ in range(300):
        if hard:
            cands.append(_move_block(rng, _mirror(hs), hmax) if rng.random() < 0.5 else _move_block(rng, hs, hmax))
        else:
            cands.append(_move_block(rng, hs, hmax))
    for c in cands:
        if c is None:
            continue
        k = _canon(c)
        if k in seen:
            continue
        seen.add(k)
        wrong.append(_turns(c)[rng.randrange(4)])
        if len(wrong) == 3:
            break
    assert len(wrong) == 3
    opts = wrong + [answer]
    rng.shuffle(opts)
    ai = next(i for i, o in enumerate(opts) if o is answer)
    return {"type": "match", "kind": "choice", "title": "Same solid?",
            "prompt": "Which option is the same solid, only turned around?",
            "hint": "Turning is allowed. A mirror image is not the same solid.",
            "solid": _solid_json(hs, hmax), "options": [{"solid": _solid_json(o, hmax)} for o in opts],
            "answer": LETTERS[ai]}


def _mutate_any(rng, hs, hmax):
    w, d = _dims(hs)
    t = [list(c) for c in hs]
    op = rng.random()
    if op < 0.45:
        r = _move_block(rng, hs, hmax)
        return r
    x, z = rng.randrange(w), rng.randrange(d)
    t[x][z] = max(0, min(hmax, t[x][z] + rng.choice([-1, 1, 2, -2])))
    return t if _connected(t) else None


def _q_shadows(rng, w, d, hmax, lo, hi):
    hs = _make_solid(rng, w, d, hmax, lo, hi)
    top, front = _gkey(_top(hs)), _gkey(_front(hs, hmax))
    one, none, seen = [], [], {_key(hs)}
    for _ in range(3000):
        t = _mutate_any(rng, hs, hmax)
        if t is None or _key(t) in seen or not any(any(c) for c in t):
            continue
        if max(max(c) for c in t) > hmax:
            continue
        mt, mf = _gkey(_top(t)) == top, _gkey(_front(t, hmax)) == front
        if mt and mf:
            continue
        seen.add(_key(t))
        (one if (mt or mf) else none).append(t)
        if len(one) >= 3:
            break
    wrong = (one + none)[:3]
    assert len(wrong) == 3
    opts = wrong + [hs]
    rng.shuffle(opts)
    ai = next(i for i, o in enumerate(opts) if o is hs)
    return {"type": "shadows", "kind": "choice", "title": "Two shadows",
            "prompt": "Which solid casts BOTH of these shadows?",
            "hint": "Each wrong solid gets at most one of the two shadows right.",
            "views": {"top": _top(hs), "front": _front(hs, hmax)}, "solid": None,
            "options": [{"solid": _solid_json(o, hmax)} for o in opts], "answer": LETTERS[ai]}


def _q_net(rng, hard):
    shape = _random_net_shape(rng)
    names = list(CUBE_COLOURS)
    rng.shuffle(names)
    ans_cells = {c: names[i] for i, c in enumerate(shape)}
    cube = _fold(ans_cells)
    target = _cube_canon(cube)
    shown = rng.choice(_cube_all(cube))
    wrong, seen = [], {target}

    def add(cells):
        f = _fold(cells)
        if f is None:
            return
        k = _cube_canon(f)
        if k in seen or len(wrong) >= 3:
            return
        seen.add(k)
        wrong.append(cells)

    add(_net_mirror(ans_cells))              # folds into the mirror-image cube
    tries = 0
    while len(wrong) < 3 and tries < 2000:
        tries += 1
        r = rng.random()
        if r < 0.5 or not hard:
            cells = dict(ans_cells)
            a, b = rng.sample(shape, 2)
            cells[a], cells[b] = cells[b], cells[a]
        else:
            other = _random_net_shape(rng)
            cols = list(CUBE_COLOURS)
            rng.shuffle(cols)
            cells = {c: cols[i] for i, c in enumerate(other)}
        add(cells)
    if not hard:   # easy net: drop the mirror trap if a plain swap can take its place
        pass
    assert len(wrong) == 3
    opts = wrong + [ans_cells]
    rng.shuffle(opts)
    ai = next(i for i, o in enumerate(opts) if o is ans_cells)
    return {"type": "net", "kind": "choice", "title": "Fold the net",
            "prompt": "Which flat net folds into this cube (printed side out)?",
            "hint": "Check which colours end up opposite each other, then which way round they go.",
            "cube": {f: CUBE_COLOURS[v] for f, v in shown.items()}, "solid": None,
            "options": [{"net": _net_json(o)} for o in opts], "answer": LETTERS[ai]}


def _gen_set(set_no: int) -> list[dict]:
    rng = random.Random(set_no * 7919 + 606)
    t1 = [lambda: _q_view(rng, "top", 3, 3, 3, 6, 12),
          lambda: _q_view(rng, "front", 3, 3, 3, 6, 12),
          lambda: _q_view(rng, "side", 3, 3, 3, 6, 12),
          lambda: _q_count(rng, 3, 3, 3, 7, 13)]
    t2 = [lambda: _q_count(rng, 4, 4, 3, 13, 22),
          lambda: _q_fill(rng, 4, 3, 3, 12, 22),
          lambda: _q_view(rng, "top", 4, 4, 3, 10, 20),
          lambda: _q_match(rng, 3, 3, 3, 8, 14, hard=False)]
    t3 = [lambda: _q_net(rng, hard=False),
          lambda: _q_shadows(rng, 3, 3, 3, 8, 15),
          lambda: _q_match(rng, 4, 3, 3, 10, 18, hard=True),
          lambda: _q_net(rng, hard=True)]
    out = []
    for tier, makers in ((1, t1), (2, t2), (3, t3)):
        order = list(range(4))
        rng.shuffle(order)
        for i in order:
            q = makers[i]()
            q["tier"] = tier
            q["window_ms"], q["speed_max"] = TIERS[tier]
            q.setdefault("views", None)
            q.setdefault("cube", None)
            out.append(q)
    for i, q in enumerate(out):
        q["idx"] = i
    return out


SETS = {s: _gen_set(s) for s in range(1, N_SETS + 1)}
N_QUESTIONS = len(SETS[1])
MAX_SCORE = sum(BASE_POINTS + q["speed_max"] for q in SETS[1])


def _public(q: dict) -> dict:
    """What the team sees: never the answer."""
    return {k: q[k] for k in ("idx", "tier", "type", "kind", "title", "prompt", "hint", "solid",
                              "views", "cube", "options", "window_ms", "speed_max")}


class AnswerReq(BaseModel):
    idx: int = Field(ge=0, lt=64)
    choice: str | None = Field(default=None, max_length=10)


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
            "SELECT set_no FROM shadow_teams WHERE team_code IN "
            "(SELECT code FROM teams WHERE LOWER(COALESCE(username,'')) NOT IN ('admin','test1','test2','test3','test4'))")}

    def _round_status(conn, code: str | None = None) -> str:
        return sequence.round_status(conn, ROUND_NO, code)   # rounds open one after another

    def _begin(conn, code: str, set_no: int) -> None:
        conn.execute("INSERT INTO shadow_teams (team_code, set_no, started_at) VALUES (?, ?, ?)",
                     (code, set_no, _now().isoformat()))
        _sync_round(conn, code)

    def _wipe(conn, code: str) -> None:
        for t in ("shadow_answers", "shadow_teams"):
            conn.execute(f"DELETE FROM {t} WHERE team_code=?", (code,))

    def _sync_round(conn, code: str) -> None:
        rt = conn.execute("SELECT * FROM shadow_teams WHERE team_code=?", (code,)).fetchone()
        conn.execute("INSERT OR IGNORE INTO team_rounds (team_code, round_no) VALUES (?, ?)", (code, ROUND_NO))
        if rt is None:
            conn.execute("UPDATE team_rounds SET status='pending', score=0, finished_at=NULL "
                         "WHERE team_code=? AND round_no=?", (code, ROUND_NO))
            return
        pts = conn.execute("SELECT COALESCE(SUM(points),0) FROM shadow_answers WHERE team_code=?",
                           (code,)).fetchone()[0]
        done = rt["finished_at"] is not None
        conn.execute("UPDATE team_rounds SET status=?, score=?, finished_at=? WHERE team_code=? AND round_no=?",
                     ("completed" if done else "in_progress", pts, rt["finished_at"], code, ROUND_NO))

    def _record(conn, rt, idx: int, choice: str | None, now: float) -> dict:
        q = SETS[rt["set_no"]][idx]
        elapsed = _elapsed_ms(rt["issued_at"], now)
        late = elapsed > q["window_ms"] + GRACE_MS
        correct = (not late) and choice is not None and choice == q["answer"]
        pts = 0
        if correct:
            left = max(0, q["window_ms"] - elapsed)
            pts = BASE_POINTS + round(q["speed_max"] * min(1.0, left / q["window_ms"]))
        conn.execute("INSERT OR REPLACE INTO shadow_answers (team_code, idx, choice, correct, ms, points) "
                     "VALUES (?, ?, ?, ?, ?, ?)",
                     (rt["team_code"], idx, choice, int(correct), elapsed, pts))
        nxt = idx + 1
        finished = nxt >= N_QUESTIONS
        conn.execute("UPDATE shadow_teams SET cur=?, issued_at=NULL, finished_at=? WHERE team_code=?",
                     (nxt, _now().isoformat() if finished else None, rt["team_code"]))
        _sync_round(conn, rt["team_code"])
        return {"idx": idx, "correct": correct, "late": late, "points": pts, "ms": elapsed,
                "answer": q["answer"]}

    def _state(conn, code: str) -> dict:
        status = _round_status(conn, code)
        rt = conn.execute("SELECT * FROM shadow_teams WHERE team_code=?", (code,)).fetchone()
        admin = _is_admin(conn, code)
        base = {"round_status": status, "started": rt is not None, "finished": False, "current": 0,
                "total": N_QUESTIONS, "score": 0, "max_score": MAX_SCORE, "correct": 0,
                "tiers": [{"tier": t, "window_ms": w, "speed_max": s} for t, (w, s) in TIERS.items()],
                "history": [], "pending": None, "is_admin": admin, "set_no": None, "sets_total": N_SETS}
        if rt is None:
            return base
        if admin:
            base["set_no"] = rt["set_no"]
        rows = conn.execute("SELECT * FROM shadow_answers WHERE team_code=? ORDER BY idx", (code,)).fetchall()
        qs = SETS[rt["set_no"]]
        hist = [{"idx": r["idx"], "type": qs[r["idx"]]["type"], "tier": qs[r["idx"]]["tier"],
                 "correct": bool(r["correct"]), "points": r["points"], "ms": r["ms"]} for r in rows]
        out = {**base, "finished": rt["finished_at"] is not None, "current": rt["cur"],
               "score": sum(r["points"] for r in rows), "correct": sum(1 for r in rows if r["correct"]),
               "history": hist}
        if rt["issued_at"] is not None and rt["finished_at"] is None:
            q = qs[rt["cur"]]
            left = q["window_ms"] - _elapsed_ms(rt["issued_at"], _clock())
            out["pending"] = {**_public(q), "remaining_ms": max(0, left)}
        return out

    def _open(conn, code: str):
        rt = conn.execute("SELECT * FROM shadow_teams WHERE team_code=?", (code,)).fetchone()
        if rt is None:
            raise HTTPException(409, "Start Round 6 first")
        if rt["finished_at"]:
            raise HTTPException(409, "You already finished Round 6")
        if _round_status(conn, code) == "closed":
            raise HTTPException(409, "Round 6 is closed")
        return rt

    # ------------------------------------------------------------- team API
    @router.get("/api/shadow/state")
    def state(team=Depends(current_team)) -> dict:
        with closing(db()) as conn:
            return _state(conn, team.code)

    @router.post("/api/shadow/start")
    def start(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if conn.execute("SELECT 1 FROM shadow_teams WHERE team_code=?", (team.code,)).fetchone():
                return _state(conn, team.code)
            if _round_status(conn, team.code) != "live":
                raise HTTPException(409, "Round 6 is still sealed. Finish the rounds before it first, or wait for the organisers.")
            if _is_admin(conn, team.code):
                set_no = min(SETS)
            else:
                free = [n for n in SETS if n not in _used_sets(conn)]
                if not free:
                    raise HTTPException(409, "All Round 6 sets are already taken. Tell an organiser.")
                set_no = secrets.choice(free)
            _begin(conn, team.code, set_no)
            return _state(conn, team.code)

    @router.post("/api/shadow/admin/set/{n}")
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

    @router.post("/api/shadow/next")
    def next_question(team=Depends(current_team)) -> dict:
        """Hand out the next puzzle and start its clock (same rules as Round 5)."""
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            rt = _open(conn, team.code)
            now = _clock()
            missed = None
            if rt["issued_at"] is not None:
                q = SETS[rt["set_no"]][rt["cur"]]
                if _elapsed_ms(rt["issued_at"], now) <= q["window_ms"] + GRACE_MS:
                    return {"missed": None, "state": _state(conn, team.code)}
                missed = _record(conn, rt, rt["cur"], None, now)
                rt = conn.execute("SELECT * FROM shadow_teams WHERE team_code=?", (team.code,)).fetchone()
                if rt["finished_at"]:
                    return {"missed": missed, "state": _state(conn, team.code)}
            conn.execute("UPDATE shadow_teams SET issued_at=? WHERE team_code=?", (now, team.code))
            return {"missed": missed, "state": _state(conn, team.code)}

    @router.post("/api/shadow/answer")
    def answer(req: AnswerReq, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            now = _clock()
            rt = _open(conn, team.code)
            if rt["issued_at"] is None or req.idx != rt["cur"]:
                raise HTTPException(409, "That puzzle is no longer open")
            choice = (req.choice or "").strip().upper() or None
            if choice is not None and choice.isdigit():
                choice = str(int(choice))
            # TESTING: the admin/admin account skips through: any answer counts as correct.
            if _is_admin(conn, team.code):
                choice = SETS[rt["set_no"]][rt["cur"]]["answer"]
            verdict = _record(conn, rt, rt["cur"], choice, now)
            return {**verdict, "state": _state(conn, team.code)}

    # ------------------------------------------------------------ organisers
    @router.get("/api/admin/shadow/overview", dependencies=[Depends(require_admin)])
    def overview() -> dict:
        with closing(db()) as conn:
            rows = conn.execute(
                "SELECT t.code, t.name, r.set_no, r.cur, r.finished_at, r.started_at, "
                "(SELECT COALESCE(SUM(points),0) FROM shadow_answers a WHERE a.team_code=t.code) AS pts, "
                "(SELECT COALESCE(SUM(correct),0) FROM shadow_answers a WHERE a.team_code=t.code) AS ok "
                "FROM teams t LEFT JOIN shadow_teams r ON r.team_code=t.code ORDER BY t.created_at").fetchall()
            status = _round_status(conn)
            admin_codes = {r["code"] for r in conn.execute(
                "SELECT code FROM teams WHERE username='admin' COLLATE NOCASE")}
        teams = [{"code": r["code"], "team_name": r["name"], "set": r["set_no"], "current": r["cur"] or 0,
                  "finished": bool(r["finished_at"]), "score": r["pts"] or 0, "correct": r["ok"] or 0,
                  "started_at": r["started_at"]} for r in rows]
        used = {t["set"] for t in teams if t["set"] and t["code"] not in admin_codes}
        return {"round_status": status, "teams": teams, "total": N_QUESTIONS, "max_score": MAX_SCORE,
                "sets_total": N_SETS, "sets_free": N_SETS - len(used)}

    @router.get("/api/admin/shadow/answers/{set_no}", dependencies=[Depends(require_admin)])
    def answers(set_no: int) -> dict:
        if set_no not in SETS:
            raise HTTPException(404, "No such set")
        return {"set": set_no, "answers": [{"idx": q["idx"] + 1, "tier": q["tier"], "type": q["type"],
                                            "answer": q["answer"]} for q in SETS[set_no]]}

    @router.post("/api/admin/shadow/reset/{code}", dependencies=[Depends(require_admin)])
    def reset(code: str) -> dict:
        code = code.strip().upper()
        with closing(db()) as conn, conn:
            _wipe(conn, code)
            _sync_round(conn, code)
        return {"team": code, "reset": True}

    @router.get("/api/admin/shadow-console", response_class=HTMLResponse)
    def console() -> str:
        return CONSOLE_HTML

    return router


def init_tables(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS shadow_teams (
            team_code   TEXT PRIMARY KEY REFERENCES teams(code) ON DELETE CASCADE,
            set_no      INTEGER NOT NULL,
            started_at  TEXT NOT NULL,
            finished_at TEXT,
            cur         INTEGER NOT NULL DEFAULT 0,
            issued_at   REAL
        );
        CREATE TABLE IF NOT EXISTS shadow_answers (
            team_code TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
            idx       INTEGER NOT NULL,
            choice    TEXT,
            correct   INTEGER NOT NULL DEFAULT 0,
            ms        INTEGER NOT NULL DEFAULT 0,
            points    INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (team_code, idx)
        );
        """
    )


CONSOLE_HTML = """<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
<title>Shadow Lab - organiser console</title>
<style>
body{font:15px system-ui,sans-serif;background:#0b0f1a;color:#ede6d6;margin:0;padding:24px;max-width:1000px}
h1{font-size:20px;color:#e8b64c;margin:0 0 4px}h2{font-size:15px;color:#e8b64c;margin:28px 0 6px}p{color:#8a93a8;margin:4px 0 16px}
input,button,select{font:inherit;padding:8px 12px;border-radius:8px;border:1px solid #2a3348;background:#151c2c;color:#ede6d6}
button{cursor:pointer}button.go{background:#e8b64c;color:#0b0f1a;border:0;font-weight:700}
table{width:100%;border-collapse:collapse;margin-top:16px}th,td{padding:9px 10px;border-bottom:1px solid #2a3348;text-align:left}
th{color:#8a93a8;font-weight:600;font-size:12px;letter-spacing:1px;text-transform:uppercase}
.pill{padding:3px 10px;border-radius:99px;font-size:12px;background:#2a3348}.live{background:#1d5b4f;color:#9ff0e2}
.err{color:#e5675b;margin-top:10px}.row{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
.keys span{display:inline-block;margin:0 10px 6px 0;padding:4px 10px;border-radius:8px;background:#151c2c;border:1px solid #2a3348}
</style>
<h1>Shadow Lab - Round 6 console</h1><p>Open the round, watch each team's puzzle count and score, and reset a team if needed.</p>
<div class=row><input id=key type=password placeholder="Organiser key" size=26>
<button class=go onclick="save()">Connect</button>
<span id=st class=pill>unknown</span>
<button onclick="setRound('live')">Open round 6</button><button onclick="setRound('closed')">Close round 6</button>
<span id=free style="color:#8a93a8"></span></div>
<div id=err class=err></div>
<table><thead><tr><th>Team</th><th>Code</th><th>Set</th><th>Progress</th><th>Right</th><th>Score</th><th></th></tr></thead><tbody id=rows></tbody></table>
<h2>Answer key</h2><div class=row><select id=set onchange="keys()"></select></div><div id=keys class=keys style="margin-top:12px"></div>
<script>
const $=id=>document.getElementById(id);
let key=localStorage.getItem('wc_key')||'';$('key').value=key;
for(let i=1;i<=10;i++)$('set').innerHTML+='<option value='+i+'>Set '+i+'</option>';
function save(){key=$('key').value.trim();localStorage.setItem('wc_key',key);load();keys()}
async function call(path,method='GET',body){
  const r=await fetch(path,{method,headers:{'X-Admin-Key':key,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});
  if(!r.ok){let m='Error '+r.status;try{m=(await r.json()).detail||m}catch(e){}throw new Error(m)}
  return r.json();
}
async function setRound(s){try{await call('/api/admin/rounds/6','PUT',{status:s});load()}catch(e){$('err').textContent=e.message}}
async function reset(c){if(!confirm('Reset '+c+' and free its set?'))return;try{await call('/api/admin/shadow/reset/'+c,'POST');load()}catch(e){$('err').textContent=e.message}}
async function keys(){if(!key)return;try{const d=await call('/api/admin/shadow/answers/'+$('set').value);
  $('keys').innerHTML=d.answers.map(a=>'<span>'+a.idx+'. '+a.type+' (tier '+a.tier+'): <b>'+a.answer+'</b></span>').join('')}catch(e){$('err').textContent=e.message}}
async function load(){
  if(!key)return;
  try{
    const d=await call('/api/admin/shadow/overview');$('err').textContent='';
    $('st').textContent='round 6: '+d.round_status;$('st').className='pill '+(d.round_status==='live'?'live':'');
    $('free').textContent=d.sets_free+' of '+d.sets_total+' sets still free';
    $('rows').innerHTML=d.teams.map(t=>'<tr><td>'+esc(t.team_name)+'</td><td>'+t.code+'</td><td>'+(t.set?('#'+t.set):'-')+
      '</td><td>'+(t.finished?'finished':t.set?('puzzle '+Math.min(t.current+1,d.total)+' / '+d.total):'not started')+'</td><td>'+t.correct+
      '</td><td>'+t.score+' / '+d.max_score+'</td><td>'+(t.set?'<button onclick="reset(\\''+t.code+'\\')">Reset</button>':'')+'</td></tr>').join('');
  }catch(e){$('err').textContent=e.message}
}
function esc(s){return String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
load();keys();setInterval(load,5000);
</script>"""
