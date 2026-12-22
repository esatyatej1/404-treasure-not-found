"""Round 5 - Rapid Fire Gauntlet.

20 mini-puzzles in a row, from the team's own set (10 sets, never shared). Every
question is open for 6 seconds of answering time (plus the time its colour
flashes take). The server starts the clock when it hands out the
question and stops it when the answer arrives, so pausing or reloading the app
gains nothing. Too slow is the same as wrong.

The point: a team that photographs the screen and asks an AI for help is still
waiting for the reply when the window closes.

Question types (mixed, harder towards the end):
  caesar   decode a Caesar-shifted word           4 choices
  atbash   decode an Atbash word                  4 choices
  stroop   a colour word printed in another ink:   4 choices
           name the ink (later: sometimes the word)
  memory   colours flash one by one, name the nth  4 choices
  count    count one colour + shape in a grid      4 choices
  odd      tap the one character that differs      tap the cell
  math     quick mental arithmetic                 4 choices
  series   next number in a sequence               4 choices

Score per question: 10 for a right answer plus up to 10 for speed.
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

ROUND_NO = 5
N_SETS = 10
N_QUESTIONS = 20
ANSWER_MS = 6000          # answering time every question gets
GRACE_MS = 700            # network slack before an answer counts as late
BASE_POINTS = 10
SPEED_POINTS = 10
MAX_SCORE = N_QUESTIONS * (BASE_POINTS + SPEED_POINTS)

WORDS = [
    "HELLO", "TIGER", "CLOUD", "MAGIC", "RIVER", "STONE", "PLANT", "BRAVE", "LIGHT", "QUEEN",
    "SWORD", "HONEY", "OCEAN", "FLAME", "GHOST", "CROWN", "MONEY", "PIANO", "SUGAR", "TRAIN",
    "WATER", "ZEBRA", "LEMON", "NIGHT", "PEARL", "ROBOT", "SNAKE", "TOWER", "VOICE", "WHEEL",
    "EAGLE", "FROST", "GRAPE", "HEART", "JUICE", "KNIFE", "MANGO", "NOBLE", "ORBIT", "QUIET",
    "CANDLE", "DRAGON", "FOREST", "GARDEN", "HAMMER", "ISLAND", "JUNGLE", "KITTEN", "LADDER",
    "MIRROR", "PEPPER", "ROCKET", "SILVER", "TICKET", "WINTER", "BRIDGE", "CASTLE", "PLANET",
]
COLOURS = {"Red": "#E24B4A", "Blue": "#378ADD", "Green": "#4FA52B", "Amber": "#EF9F27",
           "Purple": "#9A6BEA", "Pink": "#E05A93"}
SHAPES = ["triangle", "circle", "square", "star"]
ODD_PAIRS = [("O", "Q"), ("E", "F"), ("8", "B"), ("M", "N"), ("6", "9"), ("P", "R"), ("C", "G"),
             ("V", "Y"), ("5", "S"), ("U", "V"), ("D", "O"), ("2", "Z")]


def _clock() -> float:
    """Steady clock for question timing. Unlike the wall clock it never jumps
    when the system time is corrected, and on Linux it carries on across a
    server reload (it counts from boot)."""
    return time.monotonic()


def _elapsed_ms(issued: float, now: float) -> int:
    """Milliseconds since a question opened. After a reboot the steady clock
    starts again, so a question from before it simply counts as timed out."""
    ms = int((now - issued) * 1000)
    return ms if ms >= 0 else 10 ** 9


def _now() -> datetime:
    return datetime.now(timezone.utc)


# ------------------------------------------------------------ the questions
def _opts(rng: random.Random, answer: str, pool: list[str]) -> list[str]:
    # lists only (no sets), so the same set always comes out in the same order
    out = [answer]
    pool = [p for p in dict.fromkeys(pool) if p != answer]
    rng.shuffle(pool)
    for p in pool:
        if len(out) == 4:
            break
        out.append(p)
    rng.shuffle(out)
    return out


def _shift(w: str, k: int) -> str:
    return "".join(chr((ord(c) - 65 + k) % 26 + 65) for c in w)


def _atbash(w: str) -> str:
    return "".join(chr(90 - (ord(c) - 65)) for c in w)


def _same_len(w: str) -> list[str]:
    return [x for x in WORDS if len(x) == len(w) and x != w]


def _q_caesar(rng, d):
    w = rng.choice(WORDS if d > 0.5 else [x for x in WORDS if len(x) == 5])
    k = rng.randint(1, 4) if d < 0.4 else rng.randint(4, 11)
    return {"type": "caesar", "title": "Cipher", "prompt": f"Caesar, shift back {k}", "show": _shift(w, k),
            "answer": w, "options": _opts(rng, w, _same_len(w))}


def _q_atbash(rng, d):
    w = rng.choice(WORDS if d > 0.5 else [x for x in WORDS if len(x) == 5])
    return {"type": "atbash", "title": "Cipher", "prompt": "Atbash (A↔Z, B↔Y …)", "show": _atbash(w),
            "answer": w, "options": _opts(rng, w, _same_len(w))}


def _q_stroop(rng, d):
    """A colour word printed in a different ink. The brain reads the word first."""
    word, ink = rng.sample(list(COLOURS), 2)
    ask_word = d >= 0.5 and rng.random() < 0.4      # later on, sometimes flip the question
    answer = word if ask_word else ink
    other = ink if ask_word else word
    rest = [c for c in COLOURS if c not in (word, ink)]
    rng.shuffle(rest)
    opts = [answer, other] + rest[:2]               # the trap answer is always there
    rng.shuffle(opts)
    return {"type": "stroop", "title": "Colour trap",
            "prompt": "What does the word SAY?" if ask_word else "What colour is the INK?", "show": "",
            "answer": answer, "options": opts,
            "data": {"word": word.upper(), "ink": COLOURS[ink]}}


def _q_memory(rng, d):
    n = 4 if d < 0.35 else 5 if d < 0.7 else 6
    step = 650 if d < 0.5 else 560
    seq = [rng.choice(list(COLOURS)) for _ in range(n)]
    pos = rng.randrange(n)
    nth = ["1st", "2nd", "3rd", "4th", "5th", "6th"][pos]
    return {"type": "memory", "title": "Memory", "prompt": f"Which colour was {nth}?", "show": "",
            "answer": seq[pos], "options": _opts(rng, seq[pos], list(COLOURS)),
            "data": {"flash": [COLOURS[c] for c in seq], "step_ms": step, "on_ms": int(step * 0.72),
                     "palette": COLOURS},
            "media_ms": n * step + 150}


def _q_count(rng, d):
    n_cells = 24 if d < 0.4 else 36 if d < 0.75 else 48
    shapes = SHAPES[:3] if d < 0.5 else SHAPES
    cols = ["Red", "Blue", "Green"] if d < 0.5 else ["Red", "Blue", "Green", "Amber"]
    ts, tc = rng.choice(shapes), rng.choice(cols)
    cells = [{"s": rng.choice(shapes), "c": rng.choice(cols)} for _ in range(n_cells)]
    cnt = sum(1 for x in cells if x["s"] == ts and x["c"] == tc)
    a = str(cnt)
    near = [str(cnt + k) for k in (-2, -1, 1, 2, 3) if cnt + k >= 0]
    return {"type": "count", "title": "Count", "prompt": f"How many {tc.lower()} {ts}s?", "show": "",
            "answer": a, "options": _opts(rng, a, near),
            "data": {"cells": [{"s": x["s"], "c": COLOURS[x["c"]]} for x in cells],
                     "cols": 12 if n_cells > 24 else 8}}


def _q_odd(rng, d):
    rows = 4 if d < 0.4 else 5 if d < 0.75 else 6
    cols = 8
    a, b = rng.choice(ODD_PAIRS)
    if rng.random() < 0.5:
        a, b = b, a
    pos = rng.randrange(rows * cols)
    chars = [b if i == pos else a for i in range(rows * cols)]
    return {"type": "odd", "title": "Spot it", "prompt": "Tap the one that is different", "show": "",
            "answer": str(pos), "options": [], "data": {"chars": chars, "cols": cols}}


def _q_math(rng, d):
    if d < 0.4:
        a, b, c = rng.randint(3, 9), rng.randint(3, 9), rng.randint(2, 15)
        txt, r = f"{a} × {b} + {c}", a * b + c
    elif d < 0.75:
        a, b, c = rng.randint(6, 13), rng.randint(4, 9), rng.randint(5, 30)
        txt, r = f"{a} × {b} − {c}", a * b - c
    else:
        a, b, c, e = rng.randint(4, 9), rng.randint(4, 9), rng.randint(2, 6), rng.randint(3, 9)
        txt, r = f"{a} × {b} − {c} × {e}", a * b - c * e
    ans = str(r)
    near = [str(r + k) for k in (-10, -2, -1, 1, 2, 10)]
    return {"type": "math", "title": "Quick maths", "prompt": "Work it out", "show": txt,
            "answer": ans, "options": _opts(rng, ans, near)}


def _q_series(rng, d):
    kind = rng.choice(["add", "mul", "sq", "fib"] if d < 0.5 else ["mul", "sq", "fib", "alt", "grow"])
    if kind == "add":
        a, k = rng.randint(2, 20), rng.randint(3, 12)
        s = [a + k * i for i in range(5)]
    elif kind == "mul":
        a, k = rng.randint(2, 5), rng.choice([2, 3])
        s = [a * k ** i for i in range(5)]
    elif kind == "sq":
        a = rng.randint(1, 6)
        s = [(a + i) ** 2 for i in range(5)]
    elif kind == "fib":
        x, y = rng.randint(1, 5), rng.randint(2, 7)
        s = [x, y]
        while len(s) < 5:
            s.append(s[-1] + s[-2])
    elif kind == "alt":
        a, p, m = rng.randint(10, 30), rng.randint(5, 9), rng.randint(2, 4)
        s = [a]
        for i in range(4):
            s.append(s[-1] + (p if i % 2 == 0 else -m))
    else:  # differences grow by one
        a, k = rng.randint(1, 10), rng.randint(1, 4)
        s = [a]
        for i in range(4):
            s.append(s[-1] + k + i)
    shown, r = s[:4], s[4]
    ans = str(r)
    step = abs(s[4] - s[3]) or 1
    near = [str(r + x) for x in (-step, step, -1, 1, 2, -2) if r + x != r]
    return {"type": "series", "title": "Sequence", "prompt": "What comes next?",
            "show": ",  ".join(map(str, shown)) + ",  ?", "answer": ans, "options": _opts(rng, ans, near)}


GEN = {"caesar": _q_caesar, "atbash": _q_atbash, "stroop": _q_stroop, "memory": _q_memory,
       "count": _q_count, "odd": _q_odd, "math": _q_math, "series": _q_series}


def _gen_set(set_no: int) -> list[dict]:
    rng = random.Random(set_no * 104_729 + 55)
    kinds = list(GEN) * 2 + ["stroop", "memory", "count", "odd"]
    for _ in range(500):
        rng.shuffle(kinds)
        if all(kinds[i] != kinds[i + 1] for i in range(len(kinds) - 1)):
            break
    out = []
    for i, k in enumerate(kinds):
        q = GEN[k](rng, i / (N_QUESTIONS - 1))
        q.setdefault("media_ms", 0)
        q.setdefault("data", {})
        q["idx"] = i
        q["window_ms"] = q["media_ms"] + ANSWER_MS
        out.append(q)
    return out


SETS = {s: _gen_set(s) for s in range(1, N_SETS + 1)}


def _public(q: dict) -> dict:
    """What the team sees: never the answer."""
    return {k: q[k] for k in ("idx", "type", "title", "prompt", "show", "options", "data",
                              "media_ms", "window_ms")}


class AnswerReq(BaseModel):
    idx: int = Field(ge=0, lt=N_QUESTIONS)
    choice: str | None = Field(default=None, max_length=40)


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
            "SELECT set_no FROM rapid_teams WHERE team_code IN "
            "(SELECT code FROM teams WHERE LOWER(COALESCE(username,'')) NOT IN ('admin','test1','test2','test3','test4'))")}

    def _round_status(conn, code: str | None = None) -> str:
        return sequence.round_status(conn, ROUND_NO, code)   # rounds open one after another

    def _begin(conn, code: str, set_no: int) -> None:
        conn.execute("INSERT INTO rapid_teams (team_code, set_no, started_at) VALUES (?, ?, ?)",
                     (code, set_no, _now().isoformat()))
        _sync_round(conn, code)

    def _wipe(conn, code: str) -> None:
        for t in ("rapid_answers", "rapid_teams"):
            conn.execute(f"DELETE FROM {t} WHERE team_code=?", (code,))

    def _sync_round(conn, code: str) -> None:
        rt = conn.execute("SELECT * FROM rapid_teams WHERE team_code=?", (code,)).fetchone()
        conn.execute("INSERT OR IGNORE INTO team_rounds (team_code, round_no) VALUES (?, ?)", (code, ROUND_NO))
        if rt is None:
            conn.execute("UPDATE team_rounds SET status='pending', score=0, finished_at=NULL "
                         "WHERE team_code=? AND round_no=?", (code, ROUND_NO))
            return
        pts = conn.execute("SELECT COALESCE(SUM(points),0) FROM rapid_answers WHERE team_code=?",
                           (code,)).fetchone()[0]
        done = rt["finished_at"] is not None
        conn.execute("UPDATE team_rounds SET status=?, score=?, finished_at=? WHERE team_code=? AND round_no=?",
                     ("completed" if done else "in_progress", pts, rt["finished_at"], code, ROUND_NO))

    def _record(conn, rt, idx: int, choice: str | None, now: float) -> dict:
        """Mark question idx answered (or timed out). Returns the verdict."""
        q = SETS[rt["set_no"]][idx]
        elapsed = _elapsed_ms(rt["issued_at"], now)
        late = elapsed > q["window_ms"] + GRACE_MS
        correct = (not late) and choice is not None and choice == q["answer"].upper()
        pts = 0
        if correct:
            left = max(0, q["window_ms"] - elapsed)
            pts = BASE_POINTS + round(SPEED_POINTS * min(1.0, left / ANSWER_MS))
        conn.execute("INSERT OR REPLACE INTO rapid_answers (team_code, idx, choice, correct, ms, points) "
                     "VALUES (?, ?, ?, ?, ?, ?)",
                     (rt["team_code"], idx, choice, int(correct), elapsed, pts))
        nxt = idx + 1
        finished = nxt >= N_QUESTIONS
        conn.execute("UPDATE rapid_teams SET cur=?, issued_at=NULL, finished_at=? WHERE team_code=?",
                     (nxt, _now().isoformat() if finished else None, rt["team_code"]))
        _sync_round(conn, rt["team_code"])
        return {"idx": idx, "correct": correct, "late": late, "points": pts, "ms": elapsed,
                "answer": q["answer"]}

    def _state(conn, code: str) -> dict:
        status = _round_status(conn, code)
        rt = conn.execute("SELECT * FROM rapid_teams WHERE team_code=?", (code,)).fetchone()
        admin = _is_admin(conn, code)
        base = {"round_status": status, "started": rt is not None, "finished": False, "current": 0,
                "total": N_QUESTIONS, "score": 0, "max_score": MAX_SCORE, "correct": 0, "answer_ms": ANSWER_MS,
                "history": [], "pending": None, "is_admin": admin, "set_no": None, "sets_total": N_SETS}
        if rt is None:
            return base
        if admin:
            base["set_no"] = rt["set_no"]
        rows = conn.execute("SELECT * FROM rapid_answers WHERE team_code=? ORDER BY idx", (code,)).fetchall()
        qs = SETS[rt["set_no"]]
        hist = [{"idx": r["idx"], "type": qs[r["idx"]]["type"], "correct": bool(r["correct"]),
                 "points": r["points"], "ms": r["ms"]} for r in rows]
        out = {**base, "finished": rt["finished_at"] is not None, "current": rt["cur"],
               "score": sum(r["points"] for r in rows), "correct": sum(1 for r in rows if r["correct"]),
               "history": hist}
        if rt["issued_at"] is not None and rt["finished_at"] is None:
            q = qs[rt["cur"]]
            left = q["window_ms"] - _elapsed_ms(rt["issued_at"], _clock())
            out["pending"] = {**_public(q), "remaining_ms": max(0, left)}
        return out

    def _open(conn, code: str):
        rt = conn.execute("SELECT * FROM rapid_teams WHERE team_code=?", (code,)).fetchone()
        if rt is None:
            raise HTTPException(409, "Start Round 5 first")
        if rt["finished_at"]:
            raise HTTPException(409, "You already finished Round 5")
        if _round_status(conn, code) == "closed":
            raise HTTPException(409, "Round 5 is closed")
        return rt

    # ------------------------------------------------------------- team API
    @router.get("/api/rapid/state")
    def state(team=Depends(current_team)) -> dict:
        with closing(db()) as conn:
            return _state(conn, team.code)

    @router.post("/api/rapid/start")
    def start(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if conn.execute("SELECT 1 FROM rapid_teams WHERE team_code=?", (team.code,)).fetchone():
                return _state(conn, team.code)
            if _round_status(conn, team.code) != "live":
                raise HTTPException(409, "Round 5 is still sealed. Finish the rounds before it first, or wait for the organisers.")
            if _is_admin(conn, team.code):
                set_no = min(SETS)
            else:
                free = [n for n in SETS if n not in _used_sets(conn)]
                if not free:
                    raise HTTPException(409, "All Round 5 sets are already taken. Tell an organiser.")
                set_no = secrets.choice(free)
            _begin(conn, team.code, set_no)
            return _state(conn, team.code)

    @router.post("/api/rapid/admin/set/{n}")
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

    @router.post("/api/rapid/next")
    def next_question(team=Depends(current_team)) -> dict:
        """Hand out the next question and start its clock.

        If a question is already out, it is returned again with the time that is
        left (reloading does not reset the clock). If its time already ran out,
        it is scored as missed and the next one is handed out.
        """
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
                rt = conn.execute("SELECT * FROM rapid_teams WHERE team_code=?", (team.code,)).fetchone()
                if rt["finished_at"]:
                    return {"missed": missed, "state": _state(conn, team.code)}
            conn.execute("UPDATE rapid_teams SET issued_at=? WHERE team_code=?", (now, team.code))
            return {"missed": missed, "state": _state(conn, team.code)}

    @router.post("/api/rapid/answer")
    def answer(req: AnswerReq, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            now = _clock()
            rt = _open(conn, team.code)
            if rt["issued_at"] is None or req.idx != rt["cur"]:
                raise HTTPException(409, "That question is no longer open")
            choice = (req.choice or "").strip().upper() or None
            # TESTING: the admin/admin account skips through: any answer counts as correct.
            if _is_admin(conn, team.code):
                choice = str(SETS[rt["set_no"]][rt["cur"]]["answer"]).upper()
            verdict = _record(conn, rt, rt["cur"], choice, now)
            return {**verdict, "state": _state(conn, team.code)}

    # ------------------------------------------------------------ organisers
    @router.get("/api/admin/rapid/overview", dependencies=[Depends(require_admin)])
    def overview() -> dict:
        with closing(db()) as conn:
            rows = conn.execute(
                "SELECT t.code, t.name, r.set_no, r.cur, r.finished_at, r.started_at, "
                "(SELECT COALESCE(SUM(points),0) FROM rapid_answers a WHERE a.team_code=t.code) AS pts, "
                "(SELECT COALESCE(SUM(correct),0) FROM rapid_answers a WHERE a.team_code=t.code) AS ok "
                "FROM teams t LEFT JOIN rapid_teams r ON r.team_code=t.code ORDER BY t.created_at").fetchall()
            status = _round_status(conn)
            admin_codes = {r["code"] for r in conn.execute(
                "SELECT code FROM teams WHERE username='admin' COLLATE NOCASE")}
        teams = [{"code": r["code"], "team_name": r["name"], "set": r["set_no"], "current": r["cur"] or 0,
                  "finished": bool(r["finished_at"]), "score": r["pts"] or 0, "correct": r["ok"] or 0,
                  "started_at": r["started_at"]} for r in rows]
        used = {t["set"] for t in teams if t["set"] and t["code"] not in admin_codes}
        return {"round_status": status, "teams": teams, "total": N_QUESTIONS,
                "sets_total": N_SETS, "sets_free": N_SETS - len(used)}

    @router.post("/api/admin/rapid/reset/{code}", dependencies=[Depends(require_admin)])
    def reset(code: str) -> dict:
        code = code.strip().upper()
        with closing(db()) as conn, conn:
            _wipe(conn, code)
            _sync_round(conn, code)
        return {"team": code, "reset": True}

    @router.get("/api/admin/rapid-console", response_class=HTMLResponse)
    def console() -> str:
        return CONSOLE_HTML

    return router


def init_tables(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS rapid_teams (
            team_code   TEXT PRIMARY KEY REFERENCES teams(code) ON DELETE CASCADE,
            set_no      INTEGER NOT NULL,
            started_at  TEXT NOT NULL,
            finished_at TEXT,
            cur         INTEGER NOT NULL DEFAULT 0,
            issued_at   REAL
        );
        CREATE TABLE IF NOT EXISTS rapid_answers (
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
<title>Rapid Fire - organiser console</title>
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
<h1>Rapid Fire Gauntlet - Round 5 console</h1><p>Open the round, watch each team's question count and score, and reset a team if needed.</p>
<div class=row><input id=key type=password placeholder="Organiser key" size=26>
<button class=go onclick="save()">Connect</button>
<span id=st class=pill>unknown</span>
<button onclick="setRound('live')">Open round 5</button><button onclick="setRound('closed')">Close round 5</button>
<span id=free style="color:#8a93a8"></span></div>
<div id=err class=err></div>
<table><thead><tr><th>Team</th><th>Code</th><th>Set</th><th>Progress</th><th>Right</th><th>Score</th><th></th></tr></thead><tbody id=rows></tbody></table>
<script>
const $=id=>document.getElementById(id);
let key=localStorage.getItem('wc_key')||'';$('key').value=key;
function save(){key=$('key').value.trim();localStorage.setItem('wc_key',key);load()}
async function call(path,method='GET',body){
  const r=await fetch(path,{method,headers:{'X-Admin-Key':key,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});
  if(!r.ok){let m='Error '+r.status;try{m=(await r.json()).detail||m}catch(e){}throw new Error(m)}
  return r.json();
}
async function setRound(s){try{await call('/api/admin/rounds/5','PUT',{status:s});load()}catch(e){$('err').textContent=e.message}}
async function reset(c){if(!confirm('Reset '+c+' and free its set?'))return;try{await call('/api/admin/rapid/reset/'+c,'POST');load()}catch(e){$('err').textContent=e.message}}
async function load(){
  if(!key)return;
  try{
    const d=await call('/api/admin/rapid/overview');$('err').textContent='';
    $('st').textContent='round 5: '+d.round_status;$('st').className='pill '+(d.round_status==='live'?'live':'');
    $('free').textContent=d.sets_free+' of '+d.sets_total+' sets still free';
    $('rows').innerHTML=d.teams.map(t=>'<tr><td>'+esc(t.team_name)+'</td><td>'+t.code+'</td><td>'+(t.set?('#'+t.set):'-')+
      '</td><td>'+(t.finished?'finished':t.set?('question '+Math.min(t.current+1,d.total)+' / '+d.total):'not started')+'</td><td>'+t.correct+
      '</td><td>'+t.score+'</td><td>'+(t.set?'<button onclick="reset(\\''+t.code+'\\')">Reset</button>':'')+'</td></tr>').join('');
  }catch(e){$('err').textContent=e.message}
}
function esc(s){return String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
load();setInterval(load,5000);
</script>"""
