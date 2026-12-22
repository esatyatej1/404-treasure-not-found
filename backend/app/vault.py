"""Round 3 - Code Breaker (cipher ladder, then a four-lock vault).

Nine steps per team, from the team's own set (10 sets, never shared):

  Rungs 1-5  Caesar, Atbash, Vigenere (key = rung 2 answer), Rail fence,
             Caesar (shift = letters in the rung 4 answer).
  Lock 1     number dial: lengths of the first four ladder answers.
  Lock 2     word wheels: a riddle.
  Lock 3     symbol order: tap four of six symbols in story order.
  Lock 4     master code: first 3 letters of lock 2 + sum of the lock 1 digits.

Everything is generated here from the banks below; the app only ever gets the
cipher text, the clue text and the symbols. Answers never leave the server.
"""
from __future__ import annotations

import random
import re
import secrets
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from typing import Callable

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import HTMLResponse
from pydantic import BaseModel, Field

from . import sequence

ROUND_NO = 3
AL = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"

N_RUNGS = 5
N_STEPS = 9
STEP_POINTS = {**{k: 40 for k in range(1, 6)}, **{k: 50 for k in range(6, 10)}}
STEP_MIN = {**{k: 15 for k in range(1, 6)}, **{k: 20 for k in range(6, 10)}}
HINT_COST = {**{k: (5, 10) for k in range(1, 6)}, **{k: (10, 20) for k in range(6, 10)}}
WRONG_PENALTY = 2
LOCK_AFTER_WRONG = 5
LOCK_SECONDS = 20
BONUS_MAX = 100
BONUS_FULL_SECONDS = 20 * 60
BONUS_ZERO_SECONDS = 50 * 60
MAX_SCORE = sum(STEP_POINTS.values()) + BONUS_MAX

# ------------------------------------------------------------------ banks
SHIFTS = [3, 5, 7, 4, 9, 6, 11, 8, 10, 2]
R1 = ["CASTLE", "HARBOR", "BRIDGE", "CANYON", "GARDEN", "ISLAND", "MEADOW", "VALLEY", "TUNNEL", "SUMMIT"]
R2 = ["RAVEN", "FALCON", "TIGER", "COBRA", "EAGLE", "BADGER", "OTTER", "PANDA", "LIZARD", "HERON"]
R3 = ["ANCHOR", "COMPASS", "LANTERN", "MAGNET", "ROCKET", "CAMERA", "PENCIL", "MIRROR", "WINDOW", "CANDLE"]
R4 = ["FOREST", "DESERT", "GLACIER", "VOLCANO", "JUNGLE", "TUNDRA", "PRAIRIE", "LAGOON", "CAVERN", "ORCHARD"]
R5 = ["TREASURE", "MYSTERY", "JOURNEY", "VICTORY", "FORTUNE", "LEGEND", "PIRATE", "VOYAGE", "EXPLORER", "CAPTAIN"]

# (answer, riddle, hint1 category, hint2 reveals first letter automatically)
RIDDLES = [
    ("KEYBOARD", "I have keys but no locks, and space but no room. You can enter, but you can never go outside.", "You are probably touching one right now."),
    ("SHADOW", "I follow you all day long, yet vanish the moment the light goes out.", "You cannot hold it, but you cast it."),
    ("ECHO", "I speak without a mouth and answer only when you call.", "Mountains and empty halls are where it lives."),
    ("CLOCK", "I have hands but cannot clap, and a face but no eyes.", "It watches the time for everyone."),
    ("RIVER", "I have a mouth and a bed, yet I never sleep and never speak.", "It runs, but has no legs."),
    ("STAIRS", "I go up and I go down, yet I never move an inch.", "Every building has them."),
    ("TOWEL", "The more I dry, the wetter I get.", "Found in every bathroom."),
    ("STAMP", "I travel all around the world, yet I always stay stuck in one corner.", "It rides on an envelope."),
    ("SPONGE", "I am full of holes, yet I can still hold water.", "Used in the kitchen, sold in a pack."),
    ("BOOK", "I have a spine but no bones, and plenty of pages but I am not a tree.", "You open it to read."),
]

# (clue, ordered answer symbols, decoys)
THEMES = [
    ("From first light to the dead of night.", ["🌅", "☀️", "🌇", "🌙"], ["⭐", "🌧️"]),
    ("From seed to full-grown tree.", ["🌰", "🌱", "🌿", "🌳"], ["🍂", "❄️"]),
    ("A month of the moon, new to full and fading again.", ["🌑", "🌓", "🌕", "🌗"], ["☀️", "⭐"]),
    ("Round the year, starting in spring.", ["🌸", "☀️", "🍂", "❄️"], ["🌧️", "🌙"]),
    ("Slowest way to travel to fastest.", ["🚶", "🚲", "🚗", "✈️"], ["🛑", "🏠"]),
    ("Coldest thing to hottest thing.", ["🧊", "💧", "♨️", "🔥"], ["🌙", "🍃"]),
    ("A life, from the very beginning.", ["👶", "🧒", "🧑", "👴"], ["🐶", "🏠"]),
    ("A morning routine: up, clean, eat, go.", ["⏰", "🪥", "🍳", "🚌"], ["🌙", "🛏️"]),
    ("A letter's journey from your desk to their door.", ["✍️", "✉️", "📮", "📬"], ["🧾", "🏠"]),
    ("Heavens by distance from Earth, nearest first.", ["🌙", "☀️", "⭐", "🌌"], ["🌧️", "🏠"]),
]


def _shift(s: str, n: int) -> str:
    return "".join(AL[(AL.index(c) + n) % 26] for c in s)


def _atbash(s: str) -> str:
    return "".join(AL[25 - AL.index(c)] for c in s)


def _vig(s: str, key: str) -> str:
    return "".join(AL[(AL.index(c) + AL.index(key[i % len(key)])) % 26] for i, c in enumerate(s))


def _rail(s: str, rails: int = 3) -> str:
    rows: list[list[str]] = [[] for _ in range(rails)]
    r, d = 0, 1
    for c in s:
        rows[r].append(c)
        if r == 0:
            d = 1
        elif r == rails - 1:
            d = -1
        r += d
    return "".join("".join(x) for x in rows)


def _norm(s: str) -> str:
    return re.sub(r"[^a-z0-9]", "", s.lower())


def build_set(n: int) -> dict:
    """Everything for set n (1..10): steps[1..9] with answer, kind and display data."""
    i = n - 1
    a1, a2, a3, a4, a5 = R1[i], R2[i], R3[i], R4[i], R5[i]
    sh = SHIFTS[i]
    riddle = RIDDLES[i]
    clue, order, decoys = THEMES[i]
    rng = random.Random(1000 + n)
    shown = order + decoys
    rng.shuffle(shown)
    seq_idx = [shown.index(s) for s in order]
    digits = "".join(str(len(x)) for x in (a1, a2, a3, a4))
    master = riddle[0][:3] + str(sum(int(d) for d in digits))

    steps: dict[int, dict] = {
        1: {"kind": "cipher", "title": "Rung 1  ·  Caesar", "cipher": _shift(a1, sh), "answer": a1,
            "text": f"Every letter was pushed {sh} places forward in the alphabet. Push it back.",
            "hints": ["Count backwards through the alphabet. A comes after Z when you wrap around.",
                      f"The answer starts with {a1[0]} and has {len(a1)} letters."]},
        2: {"kind": "cipher", "title": "Rung 2  ·  Atbash", "cipher": _atbash(a2), "answer": a2,
            "text": "The alphabet was mirrored: A becomes Z, B becomes Y, and so on. Keep this answer: it is the key to Rung 3.",
            "hints": ["Swap each letter with the one the same distance from the other end of the alphabet.",
                      f"The answer starts with {a2[0]} and has {len(a2)} letters."]},
        3: {"kind": "cipher", "title": "Rung 3  ·  Vigenere", "cipher": _vig(a3, a2), "answer": a3,
            "text": "Each letter was shifted by the matching letter of a repeating key. The key is your answer to Rung 2.",
            "hints": ["Line the key up under the cipher text, repeating it. A shifts by 0, B by 1, C by 2 and so on. Undo it.",
                      f"The answer starts with {a3[0]} and has {len(a3)} letters."]},
        4: {"kind": "cipher", "title": "Rung 4  ·  Rail fence", "cipher": _rail(a4), "answer": a4,
            "text": "The word was written in a zigzag over 3 rails, then read row by row, top rail first.",
            "hints": ["Work out how many letters sit on each rail, cut the text into three rows, then walk the zigzag.",
                      f"The answer starts with {a4[0]} and has {len(a4)} letters."]},
        5: {"kind": "cipher", "title": "Rung 5  ·  Caesar again", "cipher": _shift(a5, len(a4)), "answer": a5,
            "text": "A Caesar shift, but the shift is the number of letters in your Rung 4 answer.",
            "hints": ["Push every letter back by that many places.",
                      f"The answer starts with {a5[0]} and has {len(a5)} letters."]},
        6: {"kind": "digits", "title": "Lock 1  ·  Number dial", "answer": digits, "length": 4,
            "text": "Four digits. Set them from the lengths of your first four ladder answers, in order.",
            "hints": ["Rung 1, Rung 2, Rung 3, Rung 4: count the letters of each answer.",
                      f"The digits are {', '.join(digits)}."]},
        7: {"kind": "word", "title": "Lock 2  ·  Word wheels", "answer": riddle[0], "length": len(riddle[0]),
            "text": riddle[1],
            "hints": [riddle[2], f"The answer starts with {riddle[0][0]}."]},
        8: {"kind": "symbols", "title": "Lock 3  ·  Symbol order", "answer": ",".join(map(str, seq_idx)),
            "symbols": shown, "pick": 4, "text": f"Tap four symbols in the right order. {clue}",
            "hints": ["Only four of the six symbols belong to the story. Two are decoys.",
                      f"The first symbol is {order[0]}."]},
        9: {"kind": "master", "title": "Lock 4  ·  Master code", "answer": master, "length": len(master),
            "text": "The first 3 letters of the Lock 2 word, then the sum of the four Lock 1 digits.",
            "hints": ["Three letters, then a number. No spaces.",
                      "Add up the four digits you set on Lock 1 to get the number."]},
    }
    return {"set": n, "steps": steps}


SETS = {n: build_set(n) for n in range(1, 11)}


def _now() -> datetime:
    return datetime.now(timezone.utc)


class AnswerReq(BaseModel):
    answer: str = Field(min_length=1, max_length=40)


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
            "SELECT set_no FROM vault_teams WHERE team_code IN "
            "(SELECT code FROM teams WHERE LOWER(COALESCE(username,'')) NOT IN ('admin','test1','test2','test3','test4'))")}

    def _round_status(conn, code: str | None = None) -> str:
        return sequence.round_status(conn, ROUND_NO, code)   # rounds open one after another

    def _begin(conn, code: str, set_no: int) -> None:
        conn.execute("INSERT INTO vault_teams (team_code, set_no, started_at) VALUES (?, ?, ?)",
                     (code, set_no, _now().isoformat()))
        conn.execute("INSERT INTO vault_steps (team_code, k) VALUES (?, 1)", (code,))
        _sync_round(conn, code)

    def _wipe(conn, code: str) -> None:
        for t in ("vault_steps", "vault_teams"):
            conn.execute(f"DELETE FROM {t} WHERE team_code=?", (code,))

    def _sync_round(conn, code: str) -> None:
        wt = conn.execute("SELECT * FROM vault_teams WHERE team_code = ?", (code,)).fetchone()
        conn.execute("INSERT OR IGNORE INTO team_rounds (team_code, round_no) VALUES (?, ?)", (code, ROUND_NO))
        if wt is None:
            conn.execute("UPDATE team_rounds SET status='pending', score=0, finished_at=NULL "
                         "WHERE team_code=? AND round_no=?", (code, ROUND_NO))
            return
        pts = conn.execute("SELECT COALESCE(SUM(points),0) FROM vault_steps WHERE team_code=?", (code,)).fetchone()[0]
        done = wt["finished_at"] is not None
        conn.execute("UPDATE team_rounds SET status=?, score=?, finished_at=? WHERE team_code=? AND round_no=?",
                     ("completed" if done else "in_progress", pts + wt["bonus"], wt["finished_at"], code, ROUND_NO))

    def _bonus(seconds: float) -> int:
        if seconds <= BONUS_FULL_SECONDS:
            return BONUS_MAX
        if seconds >= BONUS_ZERO_SECONDS:
            return 0
        return round(BONUS_MAX * (BONUS_ZERO_SECONDS - seconds) / (BONUS_ZERO_SECONDS - BONUS_FULL_SECONDS))

    def _lock_left(wt) -> int:
        if not wt["locked_until"]:
            return 0
        return max(0, int((datetime.fromisoformat(wt["locked_until"]) - _now()).total_seconds() + 0.99))

    def _state(conn, code: str) -> dict:
        status = _round_status(conn, code)
        wt = conn.execute("SELECT * FROM vault_teams WHERE team_code = ?", (code,)).fetchone()
        admin = _is_admin(conn, code)
        base = {
            "round_status": status, "started": wt is not None, "finished": False, "step": 0,
            "steps": [], "score": 0, "bonus": 0, "max_score": MAX_SCORE, "puzzle": None,
            "hints": [], "hints_left": 0, "next_hint_cost": 0, "lock_seconds": 0,
            "elapsed_seconds": 0, "is_admin": admin, "set_no": None, "sets_total": len(SETS),
            "answers": {},
        }
        if wt is None:
            return base
        if admin:
            base["set_no"] = wt["set_no"]
        s = SETS[wt["set_no"]]["steps"]
        rows = {r["k"]: r for r in conn.execute("SELECT * FROM vault_steps WHERE team_code=?", (code,))}
        finished = wt["finished_at"] is not None
        cur = N_STEPS + 1 if finished else wt["solved"] + 1
        steps, answers = [], {}
        for k in range(1, N_STEPS + 1):
            r = rows.get(k)
            st = "solved" if k <= wt["solved"] else "current" if k == cur else "locked"
            steps.append({"k": k, "status": st, "points": r["points"] if r else 0})
            if st == "solved":
                answers[str(k)] = s[k]["answer"] if s[k]["kind"] != "symbols" else " ".join(
                    s[k]["symbols"][int(x)] for x in s[k]["answer"].split(","))
        start = datetime.fromisoformat(wt["started_at"])
        end = datetime.fromisoformat(wt["finished_at"]) if finished else _now()
        pts = sum(r["points"] for r in rows.values())
        out = {**base, "finished": finished, "step": cur, "steps": steps, "answers": answers,
               "score": pts + wt["bonus"], "bonus": wt["bonus"],
               "lock_seconds": _lock_left(wt), "elapsed_seconds": int((end - start).total_seconds())}
        if cur <= N_STEPS:
            p = s[cur]
            used = rows[cur]["hints"] if cur in rows else 0
            out["puzzle"] = {k: v for k, v in p.items() if k not in ("answer", "hints")}
            out["hints"] = p["hints"][:used]
            out["hints_left"] = 2 - used
            out["next_hint_cost"] = HINT_COST[cur][used] if used < 2 else 0
        return out

    # ------------------------------------------------------------- team API
    @router.get("/api/vault/state")
    def state(team=Depends(current_team)) -> dict:
        with closing(db()) as conn:
            return _state(conn, team.code)

    @router.post("/api/vault/start")
    def start(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if conn.execute("SELECT 1 FROM vault_teams WHERE team_code=?", (team.code,)).fetchone():
                return _state(conn, team.code)
            if _round_status(conn, team.code) != "live":
                raise HTTPException(409, "Round 3 is still sealed. Finish the rounds before it first, or wait for the organisers.")
            if _is_admin(conn, team.code):
                set_no = min(SETS)
            else:
                free = [n for n in SETS if n not in _used_sets(conn)]
                if not free:
                    raise HTTPException(409, "All Round 3 sets are already taken. Tell an organiser.")
                set_no = secrets.choice(free)
            _begin(conn, team.code, set_no)
            return _state(conn, team.code)

    @router.post("/api/vault/admin/set/{n}")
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

    @router.post("/api/vault/answer")
    def answer(req: AnswerReq, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            wt = conn.execute("SELECT * FROM vault_teams WHERE team_code=?", (team.code,)).fetchone()
            if wt is None:
                raise HTTPException(409, "Start Round 3 first")
            if wt["finished_at"]:
                raise HTTPException(409, "You already finished Round 3")
            if _round_status(conn, team.code) == "closed":
                raise HTTPException(409, "Round 3 is closed")
            left = _lock_left(wt)
            if left > 0:
                raise HTTPException(429, f"Too many wrong answers. Try again in {left} seconds.")
            k = wt["solved"] + 1
            step = SETS[wt["set_no"]]["steps"][k]
            row = conn.execute("SELECT * FROM vault_steps WHERE team_code=? AND k=?", (team.code, k)).fetchone()
            # TESTING: the admin/admin account skips through: any answer counts as correct.
            if _is_admin(conn, team.code):
                req.answer = step["answer"]
            if _norm(req.answer) != _norm(step["answer"]):
                conn.execute("UPDATE vault_steps SET wrong = wrong + 1 WHERE team_code=? AND k=?", (team.code, k))
                streak = wt["wrong_streak"] + 1
                msg = "The vault does not budge." if k > N_RUNGS else "That is not the word. Check your working."
                if streak >= LOCK_AFTER_WRONG:
                    conn.execute("UPDATE vault_teams SET locked_until=?, wrong_streak=0 WHERE team_code=?",
                                 ((_now() + timedelta(seconds=LOCK_SECONDS)).isoformat(), team.code))
                    msg = f"Too many wrong answers. Locked for {LOCK_SECONDS} seconds."
                else:
                    conn.execute("UPDATE vault_teams SET wrong_streak=? WHERE team_code=?", (streak, team.code))
                return {"correct": False, "message": msg, "points": 0, "state": _state(conn, team.code)}

            pts = max(STEP_MIN[k], STEP_POINTS[k] - sum(HINT_COST[k][: row["hints"]])
                      - min(row["wrong"], 10) * WRONG_PENALTY)
            now = _now()
            conn.execute("UPDATE vault_steps SET points=?, solved_at=? WHERE team_code=? AND k=?",
                         (pts, now.isoformat(), team.code, k))
            if k == N_STEPS:
                secs = (now - datetime.fromisoformat(wt["started_at"])).total_seconds()
                conn.execute("UPDATE vault_teams SET solved=?, wrong_streak=0, locked_until=NULL, "
                             "finished_at=?, bonus=? WHERE team_code=?", (k, now.isoformat(), _bonus(secs), team.code))
                msg = "The vault swings open! Round 3 finished."
            else:
                conn.execute("UPDATE vault_teams SET solved=?, wrong_streak=0, locked_until=NULL WHERE team_code=?",
                             (k, team.code))
                conn.execute("INSERT OR IGNORE INTO vault_steps (team_code, k) VALUES (?, ?)", (team.code, k + 1))
                msg = "Correct! The ladder goes on." if k < N_RUNGS else (
                    "Ladder complete. The vault is next." if k == N_RUNGS else "Lock open!")
            _sync_round(conn, team.code)
            return {"correct": True, "message": msg, "points": pts, "state": _state(conn, team.code)}

    @router.post("/api/vault/hint")
    def hint(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            wt = conn.execute("SELECT * FROM vault_teams WHERE team_code=?", (team.code,)).fetchone()
            if wt is None or wt["finished_at"]:
                raise HTTPException(409, "No step is open")
            k = wt["solved"] + 1
            row = conn.execute("SELECT hints FROM vault_steps WHERE team_code=? AND k=?", (team.code, k)).fetchone()
            if row["hints"] >= 2:
                raise HTTPException(409, "No hints left for this step")
            conn.execute("UPDATE vault_steps SET hints = hints + 1 WHERE team_code=? AND k=?", (team.code, k))
            return _state(conn, team.code)

    # ------------------------------------------------------------ organisers
    @router.get("/api/admin/vault/overview", dependencies=[Depends(require_admin)])
    def overview() -> dict:
        with closing(db()) as conn:
            rows = conn.execute(
                "SELECT t.code, t.name, w.set_no, w.solved, w.finished_at, w.bonus, w.started_at, "
                "(SELECT COALESCE(SUM(points),0) FROM vault_steps c WHERE c.team_code=t.code) AS pts, "
                "(SELECT COALESCE(SUM(wrong),0) FROM vault_steps c WHERE c.team_code=t.code) AS wrong, "
                "(SELECT COALESCE(SUM(hints),0) FROM vault_steps c WHERE c.team_code=t.code) AS hints "
                "FROM teams t LEFT JOIN vault_teams w ON w.team_code=t.code ORDER BY t.created_at").fetchall()
            status = _round_status(conn)
            admin_codes = {r["code"] for r in conn.execute(
                "SELECT code FROM teams WHERE username='admin' COLLATE NOCASE")}
        teams = [{
            "code": r["code"], "team_name": r["name"], "set": r["set_no"], "solved": r["solved"] or 0,
            "finished": bool(r["finished_at"]), "score": (r["pts"] or 0) + (r["bonus"] or 0),
            "wrong": r["wrong"], "hints": r["hints"], "started_at": r["started_at"],
        } for r in rows]
        used = {t["set"] for t in teams if t["set"] and t["code"] not in admin_codes}
        return {"round_status": status, "teams": teams, "sets_total": len(SETS),
                "sets_free": len(SETS) - len(used)}

    @router.post("/api/admin/vault/reset/{code}", dependencies=[Depends(require_admin)])
    def reset(code: str) -> dict:
        code = code.strip().upper()
        with closing(db()) as conn, conn:
            _wipe(conn, code)
            _sync_round(conn, code)
        return {"team": code, "reset": True}

    @router.get("/api/admin/vault-console", response_class=HTMLResponse)
    def console() -> str:
        return CONSOLE_HTML

    return router


def init_tables(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS vault_teams (
            team_code    TEXT PRIMARY KEY REFERENCES teams(code) ON DELETE CASCADE,
            set_no       INTEGER NOT NULL,
            started_at   TEXT NOT NULL,
            finished_at  TEXT,
            solved       INTEGER NOT NULL DEFAULT 0,
            wrong_streak INTEGER NOT NULL DEFAULT 0,
            locked_until TEXT,
            bonus        INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS vault_steps (
            team_code TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
            k         INTEGER NOT NULL,
            points    INTEGER NOT NULL DEFAULT 0,
            hints     INTEGER NOT NULL DEFAULT 0,
            wrong     INTEGER NOT NULL DEFAULT 0,
            solved_at TEXT,
            PRIMARY KEY (team_code, k)
        );
        """
    )


CONSOLE_HTML = """<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
<title>Code Breaker - organiser console</title>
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
<h1>Code Breaker - Round 3 console</h1><p>Open the round, watch each team's step (9 in all: 5 ladder rungs then 4 vault locks), and reset a team if needed.</p>
<div class=row><input id=key type=password placeholder="Organiser key" size=26>
<button class=go onclick="save()">Connect</button>
<span id=st class=pill>unknown</span>
<button onclick="setRound('live')">Open round 3</button><button onclick="setRound('closed')">Close round 3</button>
<span id=free style="color:#8a93a8"></span></div>
<div id=err class=err></div>
<table><thead><tr><th>Team</th><th>Code</th><th>Set</th><th>Progress</th><th>Score</th><th>Wrong</th><th>Hints</th><th></th></tr></thead><tbody id=rows></tbody></table>
<script>
const $=id=>document.getElementById(id);
let key=localStorage.getItem('wc_key')||'';$('key').value=key;
function save(){key=$('key').value.trim();localStorage.setItem('wc_key',key);load()}
async function call(path,method='GET',body){
  const r=await fetch(path,{method,headers:{'X-Admin-Key':key,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});
  if(!r.ok){let m='Error '+r.status;try{m=(await r.json()).detail||m}catch(e){}throw new Error(m)}
  return r.json();
}
async function setRound(s){try{await call('/api/admin/rounds/3','PUT',{status:s});load()}catch(e){$('err').textContent=e.message}}
async function reset(c){if(!confirm('Reset '+c+' and free its set?'))return;try{await call('/api/admin/vault/reset/'+c,'POST');load()}catch(e){$('err').textContent=e.message}}
async function load(){
  if(!key)return;
  try{
    const d=await call('/api/admin/vault/overview');$('err').textContent='';
    $('st').textContent='round 3: '+d.round_status;$('st').className='pill '+(d.round_status==='live'?'live':'');
    $('free').textContent=d.sets_free+' of '+d.sets_total+' sets still free';
    $('rows').innerHTML=d.teams.map(t=>'<tr><td>'+esc(t.team_name)+'</td><td>'+t.code+'</td><td>'+(t.set?('#'+t.set):'-')+
      '</td><td>'+(t.finished?'finished':t.set?((t.solved<5?'rung '+(t.solved+1)+' / 5':'lock '+(t.solved-4)+' / 4')):'not started')+'</td><td>'+t.score+'</td><td>'+t.wrong+'</td><td>'+t.hints+
      '</td><td>'+(t.set?'<button onclick="reset(\\''+t.code+'\\')">Reset</button>':'')+'</td></tr>').join('');
  }catch(e){$('err').textContent=e.message}
}
function esc(s){return String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
load();setInterval(load,5000);
</script>"""
