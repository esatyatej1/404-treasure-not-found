"""Round 9 - Five Keys (team co-op: one puzzle split across four phones and a laptop).

The team logs in on ONE laptop: that is where answers are typed. The laptop
shows four QR codes; each team member scans one with their own phone (no
login) and that phone shows only its own card. Each stage has five cards:
cards 0-3 rotate round the four phones after every stage (phone seat s holds
card (s + k - 1) % 4 in stage k); card 4, the input, always stays on the laptop.

  Stage 1  Grid signal     Map, Legend, Cipher wheel, Rules card | laptop: Input pad
  Stage 2  Wire panel      Panel, Manual, Serial plate, Exceptions | laptop: Cutter
  Stage 3  Dark floor      Floor plan, Hazards, Target, Compass | laptop: Walker
  Stage 4  Clock lock      Clock, Offset, Mirror, Time of day | laptop: Lock dial
  Stage 5  Five witnesses  Witnesses A-D | laptop: Witness E + keypad (one of them lies)

Each stage cleared earns a Key fragment (they carry into Round 10).
10 sets, built here in code from fixed seeds.
"""
from __future__ import annotations

import random
import re
import secrets
import sqlite3
from collections import deque
from contextlib import closing
from datetime import datetime, timedelta, timezone
from itertools import permutations
from typing import Callable

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import Response
from pydantic import BaseModel, Field

from . import gameclock, sequence, termination

ROUND_NO = 9
N_STAGES = 5
N_PHONES = 4
KEY_ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
INPUT_CARD = 4
AL = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"

STAGE_POINTS = 60
STAGE_MIN = 20
WRONG_PENALTY = 5
HINT_COST = 15
LOCK_AFTER_WRONG = 5
LOCK_SECONDS = 20
BONUS_MAX = 100
BONUS_FULL_SECONDS = 15 * 60
BONUS_ZERO_SECONDS = 40 * 60
MAX_SCORE = N_STAGES * STAGE_POINTS + BONUS_MAX

STAGE_NAMES = ["Grid signal", "Wire panel", "Dark floor", "Clock lock", "Five witnesses"]
ROLE_NAMES = [
    ["Map", "Legend", "Cipher wheel", "Rules card", "Input pad"],
    ["Panel", "Manual", "Serial plate", "Exceptions", "Cutter"],
    ["Floor plan", "Hazards", "Target", "Compass", "Walker"],
    ["Clock", "Offset", "Mirror", "Time of day", "Lock dial"],
    ["Witness A", "Witness B", "Witness C", "Witness D", "Witness E + keypad"],
]

# ----------------------------------------------------------- stage 1: grid
WORDS1 = ["VAULT", "TORCH", "GHOST", "BLADE", "CROWN", "SPARK", "ORBIT", "PRISM", "RAVEN", "QUEST"]
SHAPES = ["star", "triangle", "circle", "square", "diamond"]
COLOURS3 = ["red", "blue", "green"]


def _shift(s: str, n: int) -> str:
    return "".join(AL[(AL.index(c) + n) % 26] for c in s)


def _stage1(rng: random.Random, word: str) -> dict:
    skip = rng.choice(COLOURS3)
    others = [c for c in COLOURS3 if c != skip]
    kind = rng.choice(["diag", "anti", "row", "col"])
    line = rng.randrange(6)
    path = {
        "diag": [(i, i) for i in range(6)],
        "anti": [(i, 5 - i) for i in range(6)],
        "row": [(line, i) for i in range(6)],
        "col": [(i, line) for i in range(6)],
    }[kind]
    desc = {
        "diag": "the diagonal from the top-left corner to the bottom-right corner",
        "anti": "the diagonal from the top-right corner to the bottom-left corner",
        "row": f"row {line + 1}, read left to right",
        "col": f"column {line + 1}, read top to bottom",
    }[kind]
    skip_pos = rng.randrange(6)
    reverse = rng.random() < 0.5
    cond = rng.choice([(r, c) for r in range(6) for c in range(6) if (r, c) not in path])
    cond_colour = rng.choice(others)
    fixed = set(path) | {cond}
    # Row whose count of skip-colour cells is the shift.
    while True:
        r2 = rng.randrange(6)
        if kind == "row" and r2 == line:
            continue
        f = 1 if path[skip_pos][0] == r2 else 0
        free = [(r2, c) for c in range(6) if (r2, c) not in fixed]
        lo, hi = max(1, 2 - f), min(len(free), 5 - f)
        if lo <= hi:
            break
    shift = f + rng.randint(lo, hi)
    coded = _shift(word, shift)

    # Legend: 5 shapes x 3 colours, every letter different; word letters never in the skip colour.
    need = sorted(set(coded))
    slots = [(s, c) for s in SHAPES for c in COLOURS3]
    safe = [x for x in slots if x[1] != skip]
    rng.shuffle(safe)
    legend: dict[tuple[str, str], str] = {}
    for letter, slot in zip(need, safe):
        legend[slot] = letter
    fillers = [x for x in AL if x not in need]
    rng.shuffle(fillers)
    for slot in slots:
        if slot not in legend:
            legend[slot] = fillers.pop()
    where = {v: k for k, v in legend.items()}

    grid: list[list[list[str] | None]] = [[None] * 6 for _ in range(6)]
    seq = list(coded)[::-1] if reverse else list(coded)
    it = iter(seq)
    for i, (r, c) in enumerate(path):
        if i == skip_pos:
            grid[r][c] = [rng.choice(SHAPES), skip]
        else:
            s, col = where[next(it)]
            grid[r][c] = [s, col]
    grid[cond[0]][cond[1]] = [rng.choice(SHAPES), cond_colour if reverse else [o for o in others if o != cond_colour][0]]
    picks = set(rng.sample(free, shift - f))
    for c in range(6):
        if grid[r2][c] is None:
            grid[r2][c] = [rng.choice(SHAPES), skip if (r2, c) in picks else rng.choice(others)]
    for r in range(6):
        for c in range(6):
            if grid[r][c] is None:
                grid[r][c] = [rng.choice(SHAPES), rng.choice(COLOURS3)]

    cards = [
        {"kind": "grid", "text": "Only you can see the grid. Rows are numbered top to bottom, columns left to right. Describe what your team asks for.",
         "grid": grid},
        {"kind": "legend", "text": "Each symbol stands for a different letter in each colour.",
         "legend": [{"shape": s, "letters": {c: legend[(s, c)] for c in COLOURS3}} for s in SHAPES]},
        {"kind": "wheel", "text": f"Shift = the number of {skip} cells in row {r2 + 1} of the Map. Turn the wheel BACK by that many, then decode each letter."},
        {"kind": "text", "text": "Read these rules out. Nobody else has them.",
         "lines": [f"Your path is {desc}.", f"Skip every {skip} cell on the path.",
                   f"If the cell at row {cond[0] + 1}, column {cond[1] + 1} is {cond_colour}, read the path backwards.",
                   "Turn each symbol into a letter with the Legend.",
                   "Decode each letter with the Cipher wheel.",
                   "The result is a 5-letter word. Only the Input pad can send it."]},
        {"kind": "input_word", "text": "You hold the only keyboard. Collect the word from your team, then send it.", "length": 5},
    ]
    detail = (f"1. Follow {desc}. Skip cell {skip_pos + 1}, it is {skip}.\n"
              f"2. {'Read it backwards' if reverse else 'Read it forwards'}. The Legend turns it into {coded}.\n"
              f"3. Row {r2 + 1} has {shift} {skip} cells, so turn every letter back {shift}: {word}.")
    return {"answer": word, "cards": cards, "hint": f"The word starts with {word[0]}.", "detail": detail}


# ----------------------------------------------------------- stage 2: wires
COLOURS6 = ["red", "blue", "yellow", "green", "white", "black"]


def _cut_order(wires, serial: str, order, use_stripes=True, use_serial=True, use_reverse=True) -> list[int]:
    digits = {ch for ch in serial if ch.isdigit()}
    keep = [i for i in range(1, 7)
            if not (use_stripes and wires[i - 1][1]) and not (use_serial and str(i) in digits)]
    keep.sort(key=lambda i: (order.index(wires[i - 1][0]), i))
    if use_reverse and int(serial[-1]) % 2 == 1:
        keep.reverse()
    return keep


def _stage2(rng: random.Random) -> dict:
    while True:
        wires = [(rng.choice(COLOURS6), rng.random() < 0.3) for _ in range(6)]
        order = COLOURS6[:]
        rng.shuffle(order)
        letters = [rng.choice("ABCDEFGHJKLMNPQRSTUVWXYZ") for _ in range(3)]
        digs = [str(rng.randint(1, 9)) for _ in range(3)]
        body = letters + digs[:2]
        rng.shuffle(body)
        serial = "".join(body) + digs[2]
        ans = _cut_order(wires, serial, order)
        if not 2 <= len(ans) <= 4:
            continue
        if (_cut_order(wires, serial, order, use_stripes=False) == ans
                or _cut_order(wires, serial, order, use_serial=False) == ans):
            continue
        break
    cards = [
        {"kind": "wires", "text": "Only you can see the wires. Wire 1 is at the top.",
         "wires": [{"n": i + 1, "colour": c, "striped": s} for i, (c, s) in enumerate(wires)]},
        {"kind": "text", "text": "The bomb manual. Read it out.",
         "lines": ["Never cut a striped wire.", "Cut the wires in this colour order: " + ", ".join(order) + ".",
                   "Two wires of the same colour: the lower-numbered one goes first."]},
        {"kind": "text", "text": "The serial plate on the case. Read it out exactly.", "big": serial},
        {"kind": "text", "text": "Exceptions. These beat the manual.",
         "lines": ["Leave alone any wire whose number appears in the serial number.",
                   "If the serial number ends in an odd digit, cut in the reverse order."]},
        {"kind": "input_cut", "text": "You hold the cutters, but you can't see the colours. Tap the wires in the order to cut them, then send.",
         "n": 6},
    ]
    answer = "".join(map(str, ans))
    striped = [str(i + 1) for i, (_, s) in enumerate(wires) if s]
    printed = [str(i) for i in range(1, 7) if str(i) in serial]
    detail = ("Wires: " + ", ".join(f"{i + 1} {c}" for i, (c, _) in enumerate(wires)) + ".\n"
              f"Leave alone: striped ({', '.join(striped) or 'none'}) and any number in the serial {serial} "
              f"({', '.join(printed) or 'none'}).\n"
              f"Colour order: {', '.join(order)}. The serial ends in {serial[-1]}, "
              f"{'odd, so cut in reverse' if int(serial[-1]) % 2 else 'even, so keep that order'}.")
    return {"answer": answer, "cards": cards, "hint": f"The first wire to cut is wire {answer[0]}.",
            "detail": detail, "shown": " then ".join(answer)}


# ----------------------------------------------------------- stage 3: floor
DIRS = [(-1, 0), (0, 1), (1, 0), (0, -1)]          # plan: north, east, south, west
EDGES = ["top", "right", "bottom", "left"]
FLOOR_SYMBOLS = ["star", "circle", "triangle", "square"]


def _cell(r: int, c: int) -> str:
    return f"{'ABCDE'[c]}{r + 1}"


def _bfs(blocked: set, start, target) -> list[int] | None:
    prev = {start: None}
    q = deque([start])
    while q:
        cur = q.popleft()
        if cur == target:
            path = []
            while prev[cur] is not None:
                cur, d = prev[cur]
                path.append(d)
            return path[::-1]
        for d, (dr, dc) in enumerate(DIRS):
            nr, nc = cur[0] + dr, cur[1] + dc
            if 0 <= nr < 5 and 0 <= nc < 5 and (nr, nc) not in blocked and (nr, nc) not in prev:
                prev[(nr, nc)] = (cur, d)
                q.append((nr, nc))
    return None


def _stage3(rng: random.Random) -> dict:
    cells = [(r, c) for r in range(5) for c in range(5)]
    edge = [x for x in cells if x[0] in (0, 4) or x[1] in (0, 4)]
    while True:
        start = rng.choice(edge)
        rest = [x for x in cells if x != start]
        rng.shuffle(rest)
        walls = set(rest[:6])
        syms = rest[6:10]
        hazards = set(rest[10:13])
        t = rng.randrange(4)
        target = syms[t]
        safe = _bfs(walls | hazards, start, target)
        loose = _bfs(walls, start, target)
        if safe and 5 <= len(safe) <= 10 and loose is not None and len(loose) < len(safe):
            break
    rot = rng.choice([1, 2, 3])
    walker = "".join("URDL"[(d - rot) % 4] for d in safe)
    plan = [[{"wall": (r, c) in walls, "start": (r, c) == start,
              "symbol": FLOOR_SYMBOLS[syms.index((r, c))] if (r, c) in syms else None}
             for c in range(5)] for r in range(5)]
    cards = [
        {"kind": "plan", "text": "The floor plan. Dark squares are walls. S is where the Walker stands. Columns A-E, rows 1-5.",
         "plan": plan},
        {"kind": "text", "text": "Rooms you must never enter. They are not on the plan.",
         "lines": ["Flooded rooms: " + ", ".join(sorted(_cell(*h) for h in hazards)) + ".",
                   "Walls and the outer edge also stop the Walker."]},
        {"kind": "text", "text": "Where the exit is.",
         "lines": [f"The exit is the room marked with the {FLOOR_SYMBOLS[t]}.",
                   "The other symbols are decoys. Ending there fails."]},
        {"kind": "text", "text": "The Walker's compass is broken.",
         "lines": [f"The Walker's UP arrow moves toward the plan's {EDGES[rot]} edge.",
                   "The other arrows turn with it, the same way."]},
        {"kind": "input_walk", "text": "You are in the dark. Build the route with your arrows, then send it. Every step must be safe.",
         "max": 20},
    ]
    detail = (f"These are the arrows the Walker presses. Any other safe route also counts.\n"
              f"From {_cell(*start)} to the {FLOOR_SYMBOLS[t]} at {_cell(*target)}. "
              f"Flooded: {', '.join(sorted(_cell(*h) for h in hazards))}. "
              f"The Walker's UP moves to the plan's {EDGES[rot]} edge.")
    arrows = {"U": "↑", "R": "→", "D": "↓", "L": "←"}
    return {"answer": walker, "cards": cards, "detail": detail,
            "hint": f"The Walker's first arrow is {arrows[walker[0]]}.",
            "shown": " ".join(arrows[x] for x in walker),
            "floor": {"walls": sorted(walls), "hazards": sorted(hazards), "start": start, "target": target, "rot": rot}}


def _walk_ok(floor: dict, moves: str) -> bool:
    walls = {tuple(x) for x in floor["walls"]}
    hazards = {tuple(x) for x in floor["hazards"]}
    r, c = floor["start"]
    if not moves or len(moves) > 30:
        return False
    for m in moves:
        d = ("URDL".index(m) + floor["rot"]) % 4
        r, c = r + DIRS[d][0], c + DIRS[d][1]
        if not (0 <= r < 5 and 0 <= c < 5) or (r, c) in walls or (r, c) in hazards:
            return False
    return (r, c) == tuple(floor["target"])


# ----------------------------------------------------------- stage 4: clock
def _hm(v: int) -> str:
    h = v // 60
    return f"{12 if h == 0 else h}:{v % 60:02d}"


def _stage4(rng: random.Random) -> dict:
    h, m = rng.randint(1, 12), rng.randrange(0, 60, 5)
    shown = (h % 12) * 60 + m
    mirror = rng.random() < 0.6
    real = (720 - shown) % 720 if mirror else shown
    oh, om = rng.randint(1, 5), rng.randrange(5, 60, 5)
    later = rng.random() < 0.5
    v = (real + (1 if later else -1) * (oh * 60 + om)) % 720
    pm = rng.random() < 0.5
    hh, mm = v // 60 + (12 if pm else 0), v % 60
    answer = f"{hh:02d}{mm:02d}"
    cards = [
        {"kind": "clock", "text": "The wall clock, exactly as you see it. Read it out.", "h": h, "m": m},
        {"kind": "text", "text": "The lock's timer.",
         "lines": [f"The lock opens {oh} hour{'s' if oh > 1 else ''} {om} minutes {'LATER' if later else 'EARLIER'} than the real time."]},
        {"kind": "text", "text": "About the clock phone.",
         "lines": ["The Clock phone is looking at the clock in a mirror. Work out the real time first."
                   if mirror else "The Clock phone sees the real clock, not a reflection.",
                   "A mirror swaps left and right: 2:00 seen in a mirror is really 10:00."]},
        {"kind": "text", "text": "Time of day.",
         "lines": [f"It is {'evening (PM)' if pm else 'morning (AM)'}.",
                   "The lock dial uses 24-hour time. Midnight is 00, noon is 12."]},
        {"kind": "input_time", "text": "Set the lock dial to the opening time (24-hour), then send."},
    ]
    detail = (f"The clock shows {h}:{m:02d}. "
              f"{f'It is a mirror image, so the real time is {_hm(real)}' if mirror else 'It is not a mirror image'}.\n"
              f"Go {oh} hour{'s' if oh > 1 else ''} {om} minutes {'later' if later else 'earlier'}: {_hm(v)} "
              f"{'PM' if pm else 'AM'}, which is {hh:02d}:{mm:02d} on the 24-hour dial.")
    return {"answer": answer, "cards": cards, "detail": detail,
            "hint": f"The real time on the clock (before the timer) is {_hm(real)}.",
            "shown": f"{hh:02d}:{mm:02d}"}


# ------------------------------------------------------- stage 5: witnesses
ORD = ["first", "second", "third", "fourth"]
CODES = list(permutations(range(10), 4))


def _stmt(rng: random.Random, c: tuple) -> tuple[str, Callable]:
    t = rng.randrange(8)
    i, j = rng.sample(range(4), 2)
    if t == 0:
        s = sum(c) + rng.choice([0, 0, 0, -3, -1, 1, 2])
        return f"The four digits add up to {s}.", lambda x, s=s: sum(x) == s
    if t == 1:
        e = rng.choice(["even", "odd"])
        return f"The {ORD[i]} digit is {e}.", lambda x, i=i, e=e: (x[i] % 2 == 0) == (e == "even")
    if t == 2:
        return f"The {ORD[i]} digit is bigger than the {ORD[j]} digit.", lambda x, i=i, j=j: x[i] > x[j]
    if t == 3:
        d = rng.choice(c) if rng.random() < 0.5 else rng.randrange(10)
        return f"The code contains a {d}.", lambda x, d=d: d in x
    if t == 4:
        d = rng.choice(c) if rng.random() < 0.3 else rng.randrange(10)
        return f"There is no {d} anywhere in the code.", lambda x, d=d: d not in x
    if t == 5:
        y = c[i] + c[j] + rng.choice([0, 0, -1, 1, 2])
        return f"The {ORD[i]} and {ORD[j]} digits add up to {y}.", lambda x, i=i, j=j, y=y: x[i] + x[j] == y
    if t == 6:
        k = abs(c[i] - c[j]) + rng.choice([0, 0, 1, -1])
        if k <= 0:
            k = 1
        hi, lo = (i, j) if c[i] >= c[j] else (j, i)
        if rng.random() < 0.3:
            hi, lo = lo, hi
        return (f"The {ORD[hi]} digit is exactly {k} more than the {ORD[lo]} digit.",
                lambda x, hi=hi, lo=lo, k=k: x[hi] - x[lo] == k)
    n = c[0] * 1000 + c[1] * 100 + c[2] * 10 + c[3]
    a = max(100, min(9800, n + rng.choice([-1, 1]) * rng.randrange(100, 2500, 100)))
    a = a // 100 * 100
    return f"Read as a number, the code is bigger than {a}.", lambda x, a=a: x[0] * 1000 + x[1] * 100 + x[2] * 10 + x[3] > a


def _stage5(rng: random.Random) -> dict:
    full = frozenset(CODES)
    while True:
        code = tuple(rng.sample(range(10), 4))
        liar = rng.randrange(5)
        st = []
        for w in range(5):
            pair = []
            while len(pair) < 2:
                text, p = _stmt(rng, code)
                if p(code) == (w != liar) and text not in [x[0] for x in pair]:
                    pair.append((text, p))
            st.append(pair)
        sat = [[frozenset(x for x in CODES if p(x)) for _, p in pair] for pair in st]
        found = []
        for L in range(5):
            cand = full
            for w in range(5):
                if w != L:
                    cand = cand & sat[w][0] & sat[w][1]
            cand = cand - sat[L][0] - sat[L][1]
            found += [(L, x) for x in cand]
            if len(found) > 1:
                break
        if found == [(liar, code)]:
            break
    rule = "Exactly one witness is lying: both of their lines are false. Everything the others say is true. The code has 4 different digits."
    names = "ABCDE"
    cards = []
    for w in range(5):
        card = {"kind": "input_code" if w == INPUT_CARD else "text",
                "text": f"Witness {names[w]} says:", "lines": [st[w][0][0], st[w][1][0]], "rule": rule}
        if w == INPUT_CARD:
            card["length"] = 4
        cards.append(card)
    answer = "".join(map(str, code))
    return {"answer": answer, "cards": cards, "hint": f"Witness {names[liar]} is the liar.",
            "detail": f"Witness {names[liar]} is the liar. Believe the other four."}


# --------------------------------------------------------------- the sets
def build_set(n: int) -> dict:
    stages = {
        1: _stage1(random.Random(9100 + n), WORDS1[n - 1]),
        2: _stage2(random.Random(9200 + n)),
        3: _stage3(random.Random(9300 + n)),
        4: _stage4(random.Random(9400 + n)),
        5: _stage5(random.Random(9500 + n)),
    }
    return {"set": n, "stages": stages}


SETS = {n: build_set(n) for n in range(1, 11)}


def card_for(seat: int, k: int) -> int:
    """Which info card (0..3) phone seat (0..3) holds in stage k (1..5). Card 4 stays on the laptop."""
    return (seat + k - 1) % N_PHONES


def _norm_letters(s: str) -> str:
    return re.sub(r"[^A-Z]", "", s.upper())


def _norm_digits(s: str) -> str:
    return re.sub(r"[^0-9]", "", s)


def check(stage: dict, k: int, answer: str) -> bool:
    if k == 1:
        return _norm_letters(answer) == stage["answer"]
    if k == 3:
        return _walk_ok(stage["floor"], re.sub(r"[^URDL]", "", answer.upper()))
    return _norm_digits(answer) == stage["answer"]


def answer_key(set_no: int) -> list[dict]:
    out = []
    for k, st in SETS[set_no]["stages"].items():
        out.append({"label": f"Stage {k}  ·  {STAGE_NAMES[k - 1]}", "answer": st.get("shown", st["answer"]),
                    "detail": st["detail"]})
    return out


def _now() -> datetime:
    return gameclock.now()


def _qr_png(url: str) -> bytes:
    import io

    import segno
    buf = io.BytesIO()
    segno.make(url, error="m").save(buf, kind="png", scale=10, border=2, dark="#05070F", light="#FFFFFF")
    return buf.getvalue()


class AnswerReq(BaseModel):
    answer: str = Field(default="", max_length=60)


def build_router(db: Callable[[], sqlite3.Connection], current_team, require_admin) -> APIRouter:
    router = APIRouter()

    def _is_admin(conn, code: str) -> bool:
        return bool(conn.execute(
            "SELECT 1 FROM teams WHERE code=? AND username='admin' COLLATE NOCASE", (code,)).fetchone())

    def _is_tester(conn, code: str) -> bool:
        return bool(conn.execute(
            "SELECT 1 FROM teams WHERE code=? AND LOWER(username) IN ('admin','test1','test2','test3','test4')",
            (code,)).fetchone())

    def _used_sets(conn) -> set[int]:
        return {r["set_no"] for r in conn.execute(
            "SELECT set_no FROM keys_teams WHERE team_code IN "
            "(SELECT code FROM teams WHERE LOWER(COALESCE(username,'')) NOT IN ('admin','test1','test2','test3','test4'))")}

    def _round_status(conn, code: str | None = None) -> str:
        return sequence.round_status(conn, ROUND_NO, code)   # rounds open one after another

    def _new_key(conn) -> str:
        while True:
            key = "".join(secrets.choice(KEY_ALPHABET) for _ in range(8))
            if not conn.execute("SELECT 1 FROM keys_seats WHERE seat_key=?", (key,)).fetchone():
                return key

    def _seats(conn, code: str) -> dict[int, sqlite3.Row]:
        """The team's 4 phone seats, made on first use (each has its own QR key)."""
        rows = {r["seat"]: r for r in conn.execute("SELECT * FROM keys_seats WHERE team_code=?", (code,))}
        if len(rows) < N_PHONES:
            for s in range(N_PHONES):
                if s not in rows:
                    conn.execute("INSERT INTO keys_seats (team_code, seat, seat_key) VALUES (?, ?, ?)",
                                 (code, s, _new_key(conn)))
            conn.commit()
            rows = {r["seat"]: r for r in conn.execute("SELECT * FROM keys_seats WHERE team_code=?", (code,))}
        return rows

    def _online(row) -> bool:
        if not row["last_seen"]:
            return False
        # Real time, not game time: a phone can drop off during a pause too.
        return (datetime.now(timezone.utc) - datetime.fromisoformat(row["last_seen"])).total_seconds() < 12

    def _begin(conn, code: str, set_no: int) -> None:
        conn.execute("INSERT INTO keys_teams (team_code, set_no, started_at) VALUES (?, ?, ?)",
                     (code, set_no, _now().isoformat()))
        conn.execute("INSERT INTO keys_stages (team_code, k) VALUES (?, 1)", (code,))
        _sync_round(conn, code)

    def _wipe(conn, code: str, seats: bool = True) -> None:
        tables = ("keys_stages", "keys_teams") + (("keys_seats",) if seats else ())
        for t in tables:
            conn.execute(f"DELETE FROM {t} WHERE team_code=?", (code,))

    def _sync_round(conn, code: str) -> None:
        kt = conn.execute("SELECT * FROM keys_teams WHERE team_code=?", (code,)).fetchone()
        conn.execute("INSERT OR IGNORE INTO team_rounds (team_code, round_no) VALUES (?, ?)", (code, ROUND_NO))
        if kt is None:
            conn.execute("UPDATE team_rounds SET status='pending', score=0, finished_at=NULL "
                         "WHERE team_code=? AND round_no=?", (code, ROUND_NO))
            return
        pts = conn.execute("SELECT COALESCE(SUM(points),0) FROM keys_stages WHERE team_code=?", (code,)).fetchone()[0]
        done = kt["finished_at"] is not None
        conn.execute("UPDATE team_rounds SET status=?, score=?, finished_at=? WHERE team_code=? AND round_no=?",
                     ("completed" if done else "in_progress", pts + kt["bonus"], kt["finished_at"], code, ROUND_NO))

    def _bonus(seconds: float) -> int:
        if seconds <= BONUS_FULL_SECONDS:
            return BONUS_MAX
        if seconds >= BONUS_ZERO_SECONDS:
            return 0
        return round(BONUS_MAX * (BONUS_ZERO_SECONDS - seconds) / (BONUS_ZERO_SECONDS - BONUS_FULL_SECONDS))

    def _lock_left(kt) -> int:
        if not kt["locked_until"]:
            return 0
        return max(0, int((datetime.fromisoformat(kt["locked_until"]) - _now()).total_seconds() + 0.99))

    def _stage_no(kt) -> int:
        return 0 if kt is None else (N_STAGES + 1 if kt["finished_at"] else kt["solved"] + 1)

    def _last(conn, code: str, kt) -> dict | None:
        if kt is None or kt["solved"] < 1:
            return None
        r = conn.execute("SELECT points FROM keys_stages WHERE team_code=? AND k=?", (code, kt["solved"])).fetchone()
        return {"k": kt["solved"], "points": r["points"] if r else 0}

    def _state(conn, code: str) -> dict:
        """The laptop's view: phones and their QR keys, the input card, score."""
        status = _round_status(conn, code)
        kt = conn.execute("SELECT * FROM keys_teams WHERE team_code=?", (code,)).fetchone()
        admin = _is_admin(conn, code)
        seats = _seats(conn, code)
        k = _stage_no(kt)
        playing = 1 <= k <= N_STAGES
        seat_list = [{"seat": s, "phone": s + 1, "key": seats[s]["seat_key"], "joined": bool(seats[s]["joined_at"]),
                      "online": _online(seats[s]),
                      "role": ROLE_NAMES[k - 1][card_for(s, k)] if playing else None} for s in range(N_PHONES)]
        base = {
            "round_status": status, "started": kt is not None, "finished": False, "stage": k,
            "stage_name": STAGE_NAMES[k - 1] if playing else "", "stages": [], "keys": 0,
            "score": 0, "bonus": 0, "max_score": MAX_SCORE, "seats": seat_list,
            "all_joined": all(x["joined"] for x in seat_list), "cards": [],
            "laptop_role": ROLE_NAMES[k - 1][INPUT_CARD] if playing else None,
            "hint": None, "hint_cost": HINT_COST, "lock_seconds": 0, "elapsed_seconds": 0,
            "is_admin": admin, "set_no": None, "sets_total": len(SETS), "last": _last(conn, code, kt),
        }
        if kt is None:
            return base
        if admin:
            base["set_no"] = kt["set_no"]
        stages = SETS[kt["set_no"]]["stages"]
        rows = {r["k"]: r for r in conn.execute("SELECT * FROM keys_stages WHERE team_code=?", (code,))}
        finished = kt["finished_at"] is not None
        steps = []
        for i in range(1, N_STAGES + 1):
            r = rows.get(i)
            st = "solved" if i <= kt["solved"] else "current" if i == k else "locked"
            steps.append({"k": i, "name": STAGE_NAMES[i - 1], "status": st, "points": r["points"] if r else 0})
        start = datetime.fromisoformat(kt["started_at"])
        end = datetime.fromisoformat(kt["finished_at"]) if finished else _now()
        pts = sum(r["points"] for r in rows.values())
        out = {**base, "finished": finished, "stages": steps, "keys": kt["solved"], "score": pts + kt["bonus"],
               "bonus": kt["bonus"], "lock_seconds": _lock_left(kt),
               "elapsed_seconds": int((end - start).total_seconds())}
        if playing:
            stage = stages[k]
            cards = [{"phone": 0, "card": INPUT_CARD, "role": ROLE_NAMES[k - 1][INPUT_CARD], **stage["cards"][INPUT_CARD]}]
            if admin:  # TESTING: the admin laptop also sees every phone's card
                cards += [{"phone": s + 1, "card": card_for(s, k), "role": ROLE_NAMES[k - 1][card_for(s, k)],
                           **stage["cards"][card_for(s, k)]} for s in range(N_PHONES)]
            out["cards"] = cards
            if k in rows and rows[k]["hint"]:
                out["hint"] = stage["hint"]
        return out

    # ------------------------------------------------------- laptop (team login)
    @router.get("/api/keys/state")
    def state(team=Depends(current_team)) -> dict:
        with closing(db()) as conn:
            return _state(conn, team.code)

    @router.get("/api/keys/qr/{seat}.png")
    def qr(seat: int, token: str = "", base: str = "") -> Response:
        """<img> can't send headers, so the laptop's session token rides in the URL."""
        if not 0 <= seat < N_PHONES:
            raise HTTPException(404, "No such phone")
        base = base.strip().rstrip("/")
        if not re.fullmatch(r"https?://[A-Za-z0-9.\-:]+", base):
            raise HTTPException(422, "Bad address")
        with closing(db()) as conn:
            row = conn.execute("SELECT team_code FROM sessions WHERE token=?", (token,)).fetchone()
            if row is None:
                raise HTTPException(401, "Not logged in")
            termination.refuse(conn, row["team_code"])
            key = _seats(conn, row["team_code"])[seat]["seat_key"]
        return Response(_qr_png(f"{base}/?seat={key}"), media_type="image/png",
                        headers={"Cache-Control": "no-store"})

    @router.post("/api/keys/seat/{seat}/renew")
    def renew(seat: int, team=Depends(current_team)) -> dict:
        """New QR for one phone (the old link stops working)."""
        if not 0 <= seat < N_PHONES:
            raise HTTPException(404, "No such phone")
        with closing(db()) as conn, conn:
            _seats(conn, team.code)
            conn.execute("UPDATE keys_seats SET seat_key=?, joined_at=NULL, last_seen=NULL WHERE team_code=? AND seat=?",
                         (_new_key(conn), team.code, seat))
            return _state(conn, team.code)

    @router.post("/api/keys/start")
    def start(force: bool = False, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if conn.execute("SELECT 1 FROM keys_teams WHERE team_code=?", (team.code,)).fetchone():
                return _state(conn, team.code)
            if _round_status(conn, team.code) != "live":
                raise HTTPException(409, "Round 9 is still sealed. Finish the rounds before it first, or wait for the organisers.")
            joined = sum(1 for r in _seats(conn, team.code).values() if r["joined_at"])
            if joined < N_PHONES and not force:
                raise HTTPException(409, f"Only {joined} of {N_PHONES} phones have scanned their QR code.")
            if _is_admin(conn, team.code):
                set_no = min(SETS)
            else:
                free = [n for n in SETS if n not in _used_sets(conn)]
                if not free:
                    raise HTTPException(409, "All Round 9 sets are already taken. Tell an organiser.")
                set_no = secrets.choice(free)
            _begin(conn, team.code, set_no)
            return _state(conn, team.code)

    @router.post("/api/keys/admin/set/{n}")
    def admin_pick_set(n: int, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if not _is_admin(conn, team.code):
                raise HTTPException(403, "Only the admin test account can choose a set")
            if n not in SETS:
                raise HTTPException(404, "No such set")
            _wipe(conn, team.code, seats=False)
            _begin(conn, team.code, n)
            return _state(conn, team.code)

    @router.post("/api/keys/answer")
    def answer(req: AnswerReq, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            kt = conn.execute("SELECT * FROM keys_teams WHERE team_code=?", (team.code,)).fetchone()
            if kt is None:
                raise HTTPException(409, "Start Round 9 first")
            if kt["finished_at"]:
                raise HTTPException(409, "You already finished Round 9")
            if _round_status(conn, team.code) == "closed":
                raise HTTPException(409, "Round 9 is closed")
            left = _lock_left(kt)
            if left > 0:
                raise HTTPException(429, f"Too many wrong answers. Try again in {left} seconds.")
            k = kt["solved"] + 1
            stage = SETS[kt["set_no"]]["stages"][k]
            row = conn.execute("SELECT * FROM keys_stages WHERE team_code=? AND k=?", (team.code, k)).fetchone()
            ok = _is_admin(conn, team.code) or check(stage, k, req.answer)
            if not ok:
                conn.execute("UPDATE keys_stages SET wrong = wrong + 1 WHERE team_code=? AND k=?", (team.code, k))
                streak = kt["wrong_streak"] + 1
                msg = f"Wrong. −{WRONG_PENALTY} gold coins. Talk it through again."
                if streak >= LOCK_AFTER_WRONG:
                    conn.execute("UPDATE keys_teams SET locked_until=?, wrong_streak=0 WHERE team_code=?",
                                 ((_now() + timedelta(seconds=LOCK_SECONDS)).isoformat(), team.code))
                    msg = f"Too many wrong answers. Locked for {LOCK_SECONDS} seconds."
                else:
                    conn.execute("UPDATE keys_teams SET wrong_streak=? WHERE team_code=?", (streak, team.code))
                return {"correct": False, "message": msg, "points": 0, "state": _state(conn, team.code)}
            pts = max(STAGE_MIN, STAGE_POINTS - (HINT_COST if row["hint"] else 0)
                      - min(row["wrong"], 10) * WRONG_PENALTY)
            now = _now()
            conn.execute("UPDATE keys_stages SET points=?, solved_at=? WHERE team_code=? AND k=?",
                         (pts, now.isoformat(), team.code, k))
            if k == N_STAGES:
                secs = (now - datetime.fromisoformat(kt["started_at"])).total_seconds()
                conn.execute("UPDATE keys_teams SET solved=?, wrong_streak=0, locked_until=NULL, finished_at=?, bonus=? "
                             "WHERE team_code=?", (k, now.isoformat(), _bonus(secs), team.code))
                msg = "Fifth key! All five keys are yours. Round 9 finished."
            else:
                conn.execute("UPDATE keys_teams SET solved=?, wrong_streak=0, locked_until=NULL WHERE team_code=?",
                             (k, team.code))
                conn.execute("INSERT OR IGNORE INTO keys_stages (team_code, k) VALUES (?, ?)", (team.code, k + 1))
                msg = f"Key {k} earned! The phones' cards rotate now."
            _sync_round(conn, team.code)
            return {"correct": True, "message": msg, "points": pts, "state": _state(conn, team.code)}

    @router.post("/api/keys/hint")
    def hint(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            kt = conn.execute("SELECT * FROM keys_teams WHERE team_code=?", (team.code,)).fetchone()
            if kt is None or kt["finished_at"]:
                raise HTTPException(409, "No stage is open")
            conn.execute("UPDATE keys_stages SET hint = 1 WHERE team_code=? AND k=?", (team.code, kt["solved"] + 1))
            return _state(conn, team.code)

    # ----------------------------------------------- phones (QR key, no login)
    @router.get("/api/keys/phone/{key}")
    def phone(key: str) -> dict:
        key = re.sub(r"[^A-Z0-9]", "", key.upper())[:12]
        with closing(db()) as conn, conn:
            seat = conn.execute("SELECT * FROM keys_seats WHERE seat_key=?", (key,)).fetchone()
            if seat is None:
                raise HTTPException(404, "This QR code is not valid any more. Scan the one on your team's laptop again.")
            termination.refuse(conn, seat["team_code"])
            now = datetime.now(timezone.utc).isoformat()    # real time, see _online
            conn.execute("UPDATE keys_seats SET joined_at=COALESCE(joined_at, ?), last_seen=? WHERE seat_key=?",
                         (now, now, key))
            code, s = seat["team_code"], seat["seat"]
            team = conn.execute("SELECT name FROM teams WHERE code=?", (code,)).fetchone()
            kt = conn.execute("SELECT * FROM keys_teams WHERE team_code=?", (code,)).fetchone()
            k = _stage_no(kt)
            out = {"team_name": team["name"] if team else "", "phone": s + 1, "round_status": _round_status(conn, code),
                   "started": kt is not None, "finished": bool(kt and kt["finished_at"]), "stage": k,
                   "stage_name": STAGE_NAMES[k - 1] if 1 <= k <= N_STAGES else "",
                   "keys": kt["solved"] if kt else 0, "card": None, "last": _last(conn, code, kt)}
            if 1 <= k <= N_STAGES:
                ci = card_for(s, k)
                out["card"] = {"phone": s + 1, "card": ci, "role": ROLE_NAMES[k - 1][ci],
                               **SETS[kt["set_no"]]["stages"][k]["cards"][ci]}
            return out

    # ------------------------------------------------------------ organisers
    @router.post("/api/admin/keys/reset/{code}", dependencies=[Depends(require_admin)])
    def reset(code: str) -> dict:
        code = code.strip().upper()
        with closing(db()) as conn, conn:
            _wipe(conn, code)
            _sync_round(conn, code)
        return {"team": code, "reset": True}

    return router


def progress_rows(conn: sqlite3.Connection) -> list[tuple[str, int]]:
    try:
        return [(r[0], int(r[1] or 0)) for r in conn.execute("SELECT team_code, solved FROM keys_teams")]
    except sqlite3.Error:
        return []


def init_tables(conn: sqlite3.Connection) -> None:
    cols = {r[1] for r in conn.execute("PRAGMA table_info(keys_seats)")}
    if cols and "seat_key" not in cols:
        conn.execute("DROP TABLE keys_seats")   # first version: seats were login sessions
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS keys_seats (
            team_code  TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
            seat       INTEGER NOT NULL,
            seat_key   TEXT NOT NULL UNIQUE,
            joined_at  TEXT,
            last_seen  TEXT,
            PRIMARY KEY (team_code, seat)
        );
        CREATE TABLE IF NOT EXISTS keys_stages (
            team_code TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
            k         INTEGER NOT NULL,
            points    INTEGER NOT NULL DEFAULT 0,
            hint      INTEGER NOT NULL DEFAULT 0,
            wrong     INTEGER NOT NULL DEFAULT 0,
            solved_at TEXT,
            solved_by INTEGER,
            PRIMARY KEY (team_code, k)
        );
        CREATE TABLE IF NOT EXISTS keys_teams (
            team_code    TEXT PRIMARY KEY REFERENCES teams(code) ON DELETE CASCADE,
            set_no       INTEGER NOT NULL,
            started_at   TEXT NOT NULL,
            finished_at  TEXT,
            solved       INTEGER NOT NULL DEFAULT 0,
            wrong_streak INTEGER NOT NULL DEFAULT 0,
            locked_until TEXT,
            bonus        INTEGER NOT NULL DEFAULT 0
        );
        """
    )
