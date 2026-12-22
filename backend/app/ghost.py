"""Round 8 - Ghost Signal (real-world QR hunt).

25 small QR stickers are hidden around the venue: 20 beacons, 4 decoys and the
Ghost Room. Every team uses the same stickers, but its own set gives it:

  * a route of 8 beacons (no two sets need the same beacon at the same step,
    every beacon is used by exactly 4 sets, no two sets share a "next hop"),
  * a different cipher for every riddle (8 cipher kinds, rotated per set),
  * its own hidden 8-word message, handed out one word per beacon, out of order.

A team decodes the riddle, works out which place it means, finds the sticker
there and scans it (phone camera opens /G/CODE, or the 4-letter code is typed).
Only the next beacon on its own route counts. After 8 beacons it must find the
Ghost Room, then put the 8 words in the right order.

Places, riddles and sticker codes live in data/ghost/ (installed by
ghost_signal/build_ghost.py). Answers and routes never leave the server.
"""
from __future__ import annotations

import html
import json
import random
import re
import secrets
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Callable

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import HTMLResponse, Response
from pydantic import BaseModel, Field

from . import sequence

ROUND_NO = 8
DATA_DIR = Path(__file__).resolve().parent.parent / "data" / "ghost"
AL = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"

N_STEPS = 8
BEACON_POINTS = 30
BEACON_MIN = 5
HINT_COST = (5, 10, 15)            # method/key, plain riddle, exact spot
FINAL_POINTS = 80
FINAL_MIN = 20
FINAL_WRONG = 10
FINAL_HINT_COST = (10, 20)         # first+last word, every position
WRONG_SCAN_PENALTY = 3
DECOY_PENALTY = 15
JAM_AFTER = 3                      # wrong scans in a row
JAM_SECONDS = 45
BAD_CODE_JAM = 5                   # unknown typed codes in a row
FINAL_LOCK_AFTER = 3
FINAL_LOCK_SECONDS = 30
BONUS_MAX = 80
BONUS_FULL_SECONDS = 25 * 60
BONUS_ZERO_SECONDS = 60 * 60
MAX_SCORE = N_STEPS * BEACON_POINTS + FINAL_POINTS + BONUS_MAX

# ------------------------------------------------------------------ sets
# Beacon numbers 1..20 in visiting order. Found by search: no two routes share
# a beacon at the same step, each beacon is on exactly 4 routes, and no two
# routes share a consecutive pair, so following another team does not help.
ROUTES = [
    [1, 4, 7, 18, 13, 8, 19, 20], [7, 6, 3, 8, 5, 2, 11, 4], [19, 12, 5, 4, 17, 16, 9, 10],
    [11, 10, 15, 16, 1, 12, 13, 18], [5, 18, 11, 20, 19, 4, 15, 6], [3, 14, 19, 10, 9, 6, 7, 2],
    [13, 16, 17, 6, 15, 14, 1, 8], [15, 8, 1, 2, 7, 20, 5, 16], [17, 20, 9, 14, 11, 18, 3, 12],
    [9, 2, 13, 12, 3, 10, 17, 14],
]
MESSAGES = [
    "THE SIGNAL DIES WHERE THE LIGHTS NEVER SLEEP",
    "FOLLOW THE COLD VOICE BEHIND THE SILVER DOOR",
    "ONLY THE PATIENT HEAR THE GHOST WHISPER TWICE",
    "SEVEN DOORS OPEN WHEN THE CLOCK STOPS TICKING",
    "THE LAST LIGHT HIDES INSIDE THE SECOND SHADOW",
    "WE NEVER LEFT THIS ROOM WE ONLY FADED",
    "COUNT THE STEPS AND THE GHOST WILL ANSWER",
    "EVERY ECHO HERE ONCE BELONGED TO SOMEONE ELSE",
    "THE SIGNAL GROWS STRONGER WHEN YOU STAND STILL",
    "LISTEN CLOSE THE WALLS STILL REMEMBER OUR NAMES",
]
CIPHER_ORDER = ["caesar", "atbash_shift", "vigenere", "rail", "polybius", "numbers", "morse_swap", "rot13_rev"]


def _build_set(n: int) -> dict:
    words = MESSAGES[n - 1].split()
    order = list(range(N_STEPS))
    random.Random(n * 97 + 13).shuffle(order)       # which word each beacon gives
    ciphers = [CIPHER_ORDER[(n * 3 + k) % len(CIPHER_ORDER)] for k in range(N_STEPS + 1)]
    return {"set": n, "route": ROUTES[n - 1], "words": words, "order": order, "ciphers": ciphers}


SETS = {n: _build_set(n) for n in range(1, len(ROUTES) + 1)}

# --------------------------------------------------------------- ciphers
MORSE = {"A": ".-", "B": "-...", "C": "-.-.", "D": "-..", "E": ".", "F": "..-.", "G": "--.", "H": "....",
         "I": "..", "J": ".---", "K": "-.-", "L": ".-..", "M": "--", "N": "-.", "O": "---", "P": ".--.",
         "Q": "--.-", "R": ".-.", "S": "...", "T": "-", "U": "..-", "V": "...-", "W": ".--", "X": "-..-",
         "Y": "-.--", "Z": "--.."}
POLY = "ABCDEFGHIKLMNOPQRSTUVWXYZ"     # 5x5, I and J share a cell


def plain(text: str) -> str:
    """Upper-case letters and single spaces only."""
    return " ".join(re.sub(r"[^A-Z ]", " ", text.upper()).split())


def _shift(s: str, n: int) -> str:
    return "".join(AL[(AL.index(c) + n) % 26] if c in AL else c for c in s)


def _atbash(s: str) -> str:
    return "".join(AL[25 - AL.index(c)] if c in AL else c for c in s)


def _vig(s: str, key: str) -> str:
    out, i = [], 0
    for c in s:
        if c in AL:
            out.append(AL[(AL.index(c) + AL.index(key[i % len(key)])) % 26])
            i += 1
        else:
            out.append(c)
    return "".join(out)


def _rail(s: str, rails: int = 3) -> str:
    letters = s.replace(" ", "")
    rows: list[list[str]] = [[] for _ in range(rails)]
    r, d = 0, 1
    for c in letters:
        rows[r].append(c)
        if r == 0:
            d = 1
        elif r == rails - 1:
            d = -1
        r += d
    flat = "".join("".join(x) for x in rows)
    return " ".join(flat[i:i + 5] for i in range(0, len(flat), 5))


def _caesar_shift(set_no: int, k: int) -> int:
    return 3 + (set_no * 7 + k * 5) % 21


def encrypt(kind: str, text: str, set_no: int, k: int, key: str) -> tuple[str, str, str]:
    """-> (cipher text, label shown to the team, hint 1 = method and key)."""
    p = plain(text)
    if kind == "caesar":
        s = _caesar_shift(set_no, k)
        return _shift(p, s), "CAESAR · shift unknown", f"Caesar shift. Move every letter back by {s}."
    if kind == "atbash_shift":
        n = k + 1
        return (_shift(_atbash(p), n), "MIRROR, THEN MOVE",
                f"It was mirrored with Atbash (A↔Z, B↔Y…), then shifted forward by {n} (the riddle number). "
                f"Undo it: shift back {n}, then Atbash.")
    if kind == "vigenere":
        label = "VIGENÈRE · key = what you are hunting" if k == 0 else "VIGENÈRE · key = your newest fragment"
        return _vig(p, key), label, f"Vigenère cipher. The key is {key}."
    if kind == "rail":
        return (_rail(p), "ZIG-ZAG",
                "Rail fence with 3 rails. Spaces were removed and the groups of 5 are only spacing. "
                "Write the letters in a zig-zag over 3 rows and read along the zig-zag.")
    if kind == "polybius":
        enc = " / ".join(" ".join(f"{POLY.index('I' if c == 'J' else c) // 5 + 1}"
                                  f"{POLY.index('I' if c == 'J' else c) % 5 + 1}" for c in w) for w in p.split())
        return (enc, "THE GRID",
                "Polybius square: the alphabet in a 5×5 grid (A B C D E / F G H I K / …, I and J share), "
                "each pair is row then column, / between words.")
    if kind == "numbers":
        enc = " / ".join("-".join(str(26 - AL.index(c)) for c in w) for w in p.split())
        return enc, "NUMBERS", "Each number is a letter counted from the end: Z=1, Y=2 … A=26. / between words."
    if kind == "morse_swap":
        swap = str.maketrans(".-", "-.")
        enc = " / ".join(" ".join(MORSE[c].translate(swap) for c in w) for w in p.split())
        return enc, "MORSE?", "Morse code, but every dot and dash was swapped. Swap them back, then read Morse."
    if kind == "rot13_rev":
        return (" ".join(_shift(w, 13)[::-1] for w in p.split()), "BACKWARD 13",
                "Each word was written backwards and shifted by 13 (ROT13). Shift by 13 again and reverse each word.")
    raise ValueError(kind)


# ------------------------------------------------------------- locations
_cache: dict = {"mtime": None, "data": None}


def load_places() -> dict:
    """{'by_code': code -> place, 'beacons': [..20], 'decoys': [..4], 'ghost': place}."""
    loc_f, codes_f = DATA_DIR / "locations.json", DATA_DIR / "codes.json"
    if not loc_f.exists() or not codes_f.exists():
        raise HTTPException(503, "Ghost Signal places are not installed yet. Run ghost_signal/build_ghost.py.")
    mtime = (loc_f.stat().st_mtime, codes_f.stat().st_mtime)
    if _cache["mtime"] == mtime:
        return _cache["data"]
    loc = json.loads(loc_f.read_text(encoding="utf-8"))
    codes = json.loads(codes_f.read_text(encoding="utf-8"))
    beacons = [{"id": f"B{i}", "n": i, "kind": "beacon", **b, "code": codes[f"B{i}"]}
               for i, b in enumerate(loc["beacons"], 1)]
    decoys = [{"id": f"D{i}", "n": None, "kind": "decoy", **d, "code": codes[f"D{i}"]}
              for i, d in enumerate(loc["decoys"], 1)]
    ghost = {"id": "G", "n": None, "kind": "ghost", **loc["ghost_room"], "code": codes["G"]}
    data = {"beacons": beacons, "decoys": decoys, "ghost": ghost,
            "by_code": {p["code"]: p for p in [*beacons, *decoys, ghost]}}
    _cache.update(mtime=mtime, data=data)
    return data


def _now() -> datetime:
    return datetime.now(timezone.utc)


class ScanReq(BaseModel):
    code: str = Field(min_length=1, max_length=12)


class FinalReq(BaseModel):
    words: list[str] = Field(min_length=1, max_length=12)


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
            "SELECT set_no FROM ghost_teams WHERE team_code IN "
            "(SELECT code FROM teams WHERE LOWER(COALESCE(username,'')) NOT IN ('admin','test1','test2','test3','test4'))")}

    def _round_status(conn, code: str | None = None) -> str:
        return sequence.round_status(conn, ROUND_NO, code)   # rounds open one after another

    def _begin(conn, code: str, set_no: int) -> None:
        conn.execute("INSERT INTO ghost_teams (team_code, set_no, started_at) VALUES (?, ?, ?)",
                     (code, set_no, _now().isoformat()))
        conn.execute("INSERT INTO ghost_steps (team_code, k) VALUES (?, 0)", (code,))
        _sync_round(conn, code)

    def _wipe(conn, code: str) -> None:
        for t in ("ghost_scans", "ghost_steps", "ghost_teams"):
            conn.execute(f"DELETE FROM {t} WHERE team_code=?", (code,))

    def _score(conn, gt) -> int:
        pts = conn.execute("SELECT COALESCE(SUM(points),0) FROM ghost_steps WHERE team_code=?",
                           (gt["team_code"],)).fetchone()[0]
        return max(0, pts + gt["final_points"] + gt["bonus"] - gt["penalties"])

    def _sync_round(conn, code: str) -> None:
        gt = conn.execute("SELECT * FROM ghost_teams WHERE team_code=?", (code,)).fetchone()
        conn.execute("INSERT OR IGNORE INTO team_rounds (team_code, round_no) VALUES (?, ?)", (code, ROUND_NO))
        if gt is None:
            conn.execute("UPDATE team_rounds SET status='pending', score=0, finished_at=NULL "
                         "WHERE team_code=? AND round_no=?", (code, ROUND_NO))
            return
        done = gt["finished_at"] is not None
        conn.execute("UPDATE team_rounds SET status=?, score=?, finished_at=? WHERE team_code=? AND round_no=?",
                     ("completed" if done else "in_progress", _score(conn, gt), gt["finished_at"], code, ROUND_NO))

    def _bonus(seconds: float) -> int:
        if seconds <= BONUS_FULL_SECONDS:
            return BONUS_MAX
        if seconds >= BONUS_ZERO_SECONDS:
            return 0
        return round(BONUS_MAX * (BONUS_ZERO_SECONDS - seconds) / (BONUS_ZERO_SECONDS - BONUS_FULL_SECONDS))

    def _jam_left(gt) -> int:
        if not gt["jam_until"]:
            return 0
        return max(0, int((datetime.fromisoformat(gt["jam_until"]) - _now()).total_seconds() + 0.99))

    def _phase(gt) -> str:
        if gt["finished_at"]:
            return "done"
        if gt["step"] < N_STEPS:
            return "hunt"
        return "final" if gt["at_ghost"] else "ghost"

    def _target(gt, places) -> dict:
        s = SETS[gt["set_no"]]
        if gt["step"] < N_STEPS:
            return places["beacons"][s["route"][gt["step"]] - 1]
        return places["ghost"]

    def _key_for(gt) -> str:
        s = SETS[gt["set_no"]]
        k = gt["step"]
        return "GHOST" if k == 0 else s["words"][s["order"][k - 1]]

    def _fragments(gt) -> list[str]:
        s = SETS[gt["set_no"]]
        return [s["words"][s["order"][k]] for k in range(gt["step"])]

    def _state(conn, code: str) -> dict:
        status = _round_status(conn, code)
        gt = conn.execute("SELECT * FROM ghost_teams WHERE team_code=?", (code,)).fetchone()
        admin = _is_admin(conn, code)
        base = {
            "round_status": status, "started": gt is not None, "finished": False, "phase": "intro",
            "step": 0, "total": N_STEPS, "score": 0, "bonus": 0, "penalties": 0, "max_score": MAX_SCORE,
            "elapsed_seconds": 0, "jam_seconds": 0, "is_admin": admin, "set_no": None,
            "sets_total": len(SETS), "clue": None, "fragments": [], "final": None, "steps": [],
            "beacon_points": BEACON_POINTS, "final_points_max": FINAL_POINTS,
        }
        if gt is None:
            return base
        places = load_places()
        s = SETS[gt["set_no"]]
        if admin:
            base["set_no"] = gt["set_no"]
        phase = _phase(gt)
        start = datetime.fromisoformat(gt["started_at"])
        end = datetime.fromisoformat(gt["finished_at"]) if gt["finished_at"] else _now()
        rows = {r["k"]: r for r in conn.execute("SELECT * FROM ghost_steps WHERE team_code=?", (code,))}
        out = {**base, "finished": phase == "done", "phase": phase, "step": gt["step"],
               "score": _score(conn, gt), "bonus": gt["bonus"], "penalties": gt["penalties"],
               "elapsed_seconds": int((end - start).total_seconds()), "jam_seconds": _jam_left(gt),
               "fragments": _fragments(gt),
               "steps": [{"k": k + 1, "points": rows[k]["points"] if k in rows and k < gt["step"] else 0,
                          "status": "found" if k < gt["step"] else "current" if k == gt["step"] else "locked"}
                         for k in range(N_STEPS)]}
        if phase in ("hunt", "ghost"):
            k = gt["step"]
            tgt = _target(gt, places)
            text, label, method = encrypt(s["ciphers"][k], tgt["riddle"], gt["set_no"], k, _key_for(gt))
            used = rows[k]["hints"] if k in rows else 0
            hints = [method, "“" + tgt["riddle"] + "”", f"{tgt['name']}: {tgt['spot']}"][:used]
            out["clue"] = {
                "n": k + 1, "is_ghost": phase == "ghost", "cipher": label, "text": text,
                "hints": hints, "hints_left": 3 - used,
                "next_hint_cost": HINT_COST[used] if used < 3 else 0,
                "hint_names": ["Method and key", "Plain riddle", "Exact spot"],
            }
        if phase == "final":
            fh = gt["final_hints"]
            reveal = []
            if fh >= 1:
                reveal = [0, N_STEPS - 1]
            if fh >= 2:
                reveal = list(range(N_STEPS))
            out["final"] = {
                "hints_used": fh, "hints_left": 2 - fh,
                "next_hint_cost": FINAL_HINT_COST[fh] if fh < 2 else 0,
                "revealed": [{"pos": i + 1, "word": s["words"][i]} for i in reveal],
                "wrong": gt["final_wrong"],
            }
        return out

    def _log(conn, code: str, sticker: str, result: str) -> None:
        conn.execute("INSERT INTO ghost_scans (team_code, code, result, at) VALUES (?, ?, ?, ?)",
                     (code, sticker, result, _now().isoformat()))

    def _get(conn, code: str):
        return conn.execute("SELECT * FROM ghost_teams WHERE team_code=?", (code,)).fetchone()

    def _do_scan(conn, team_code: str, raw: str) -> dict:
        places = load_places()
        gt = _get(conn, team_code)
        sticker = re.sub(r"[^A-Z0-9]", "", raw.upper())[:8]
        if gt["finished_at"]:
            return {"result": "done", "message": "Your signal is already decoded. Round 8 is finished.", "points": 0}
        if _round_status(conn, team_code) == "closed":
            raise HTTPException(409, "Round 8 is closed")
        left = _jam_left(gt)
        if left > 0:
            raise HTTPException(429, f"Signal jammed. Your scanner comes back in {left} seconds.")
        place = places["by_code"].get(sticker)
        if place is None:
            bad = gt["bad_codes"] + 1
            if bad >= BAD_CODE_JAM:
                conn.execute("UPDATE ghost_teams SET bad_codes=0, jam_until=? WHERE team_code=?",
                             ((_now() + timedelta(seconds=JAM_SECONDS)).isoformat(), team_code))
                msg = f"Too many unknown codes. Signal jammed for {JAM_SECONDS} seconds."
            else:
                conn.execute("UPDATE ghost_teams SET bad_codes=? WHERE team_code=?", (bad, team_code))
                msg = "No sticker has that code. Check the letters."
            _log(conn, team_code, sticker, "unknown")
            return {"result": "unknown", "message": msg, "points": 0}
        conn.execute("UPDATE ghost_teams SET bad_codes=0 WHERE team_code=?", (team_code,))
        target = _target(gt, places)
        s = SETS[gt["set_no"]]
        if place["code"] == target["code"]:
            if place["kind"] == "ghost":
                conn.execute("UPDATE ghost_teams SET at_ghost=1, wrong_streak=0 WHERE team_code=?", (team_code,))
                _log(conn, team_code, sticker, "ghost")
                return {"result": "ghost", "message": "You found the Ghost Room. Now put its 8 words in order.",
                        "points": 0}
            k = gt["step"]
            hints = conn.execute("SELECT hints FROM ghost_steps WHERE team_code=? AND k=?",
                                 (team_code, k)).fetchone()["hints"]
            pts = max(BEACON_MIN, BEACON_POINTS - sum(HINT_COST[:hints]))
            conn.execute("UPDATE ghost_steps SET points=?, found_at=? WHERE team_code=? AND k=?",
                         (pts, _now().isoformat(), team_code, k))
            conn.execute("UPDATE ghost_teams SET step=step+1, wrong_streak=0 WHERE team_code=?", (team_code,))
            conn.execute("INSERT OR IGNORE INTO ghost_steps (team_code, k) VALUES (?, ?)", (team_code, k + 1))
            word = s["words"][s["order"][k]]
            _log(conn, team_code, sticker, f"found {k + 1}")
            nxt = "Next riddle unlocked." if k + 1 < N_STEPS else "All 8 words found. Now find the Ghost Room."
            return {"result": "found", "message": f"Signal locked. New word: {word}. {nxt}",
                    "points": pts, "fragment": word}
        # Not the one this team needs.
        route_done = [places["beacons"][n - 1]["code"] for n in s["route"][:gt["step"]]]
        if place["code"] in route_done or (place["kind"] == "ghost" and gt["at_ghost"]):
            _log(conn, team_code, sticker, "repeat")
            return {"result": "repeat", "message": "You already took this signal. No penalty.", "points": 0}
        if place["kind"] == "ghost":
            _log(conn, team_code, sticker, "ghost-early")
            return {"result": "weak", "message": f"The Ghost Room is silent. Find all 8 beacons first "
                    f"({gt['step']}/8). No penalty.", "points": 0}
        penalty = DECOY_PENALTY if place["kind"] == "decoy" else WRONG_SCAN_PENALTY
        streak = gt["wrong_streak"] + 1
        jam = None
        if streak >= JAM_AFTER:
            jam = (_now() + timedelta(seconds=JAM_SECONDS)).isoformat()
            streak = 0
        conn.execute("UPDATE ghost_teams SET penalties=penalties+?, wrong_streak=?, jam_until=COALESCE(?, jam_until) "
                     "WHERE team_code=?", (penalty, streak, jam, team_code))
        _log(conn, team_code, sticker, "decoy" if place["kind"] == "decoy" else "wrong")
        if place["kind"] == "decoy":
            msg = f"STATIC! That sticker is a decoy. −{DECOY_PENALTY} points."
            result = "decoy"
        else:
            msg = f"Signal too weak. A real beacon, but not your next one. −{WRONG_SCAN_PENALTY} points."
            result = "weak"
        if jam:
            msg += f" Three wrong scans in a row: signal jammed for {JAM_SECONDS} seconds."
        return {"result": result, "message": msg, "points": -penalty}

    def _do_final(conn, team_code: str, words: list[str]) -> dict:
        gt = _get(conn, team_code)
        if _phase(gt) != "final":
            raise HTTPException(409, "Find the Ghost Room first")
        left = _jam_left(gt)
        if left > 0:
            raise HTTPException(429, f"The ghost is not listening. Try again in {left} seconds.")
        s = SETS[gt["set_no"]]
        given = [re.sub(r"[^A-Z]", "", w.upper()) for w in words]
        if given != s["words"]:
            wrong = gt["final_wrong"] + 1
            lock = (_now() + timedelta(seconds=FINAL_LOCK_SECONDS)).isoformat() if wrong % FINAL_LOCK_AFTER == 0 else None
            conn.execute("UPDATE ghost_teams SET final_wrong=?, jam_until=COALESCE(?, jam_until) WHERE team_code=?",
                         (wrong, lock, team_code))
            msg = f"Garbled. That is not the ghost's message. −{FINAL_WRONG} points."
            if lock:
                msg += f" The ghost stops listening for {FINAL_LOCK_SECONDS} seconds."
            return {"correct": False, "message": msg}
        now = _now()
        fp = max(FINAL_MIN, FINAL_POINTS - sum(FINAL_HINT_COST[:gt["final_hints"]]) - FINAL_WRONG * gt["final_wrong"])
        secs = (now - datetime.fromisoformat(gt["started_at"])).total_seconds()
        conn.execute("UPDATE ghost_teams SET finished_at=?, final_points=?, bonus=? WHERE team_code=?",
                     (now.isoformat(), fp, _bonus(secs), team_code))
        _log(conn, team_code, "FINAL", "decoded")
        return {"correct": True, "message": "Signal decoded. The ghost is at rest. Round 8 finished."}

    def _ensure_started(conn, team_code: str):
        gt = _get(conn, team_code)
        if gt is not None:
            return gt
        if _round_status(conn, team_code) != "live":
            raise HTTPException(409, "Round 8 is still sealed. Finish the rounds before it first, or wait for the organisers.")
        if _is_admin(conn, team_code):
            set_no = min(SETS)
        else:
            free = [n for n in SETS if n not in _used_sets(conn)]
            if not free:
                raise HTTPException(409, "All Round 8 routes are already taken. Tell an organiser.")
            set_no = secrets.choice(free)
        _begin(conn, team_code, set_no)
        return _get(conn, team_code)

    # ------------------------------------------------------------- team API
    @router.get("/api/ghost/state")
    def state(team=Depends(current_team)) -> dict:
        with closing(db()) as conn:
            return _state(conn, team.code)

    @router.post("/api/ghost/start")
    def start(team=Depends(current_team)) -> dict:
        load_places()
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            _ensure_started(conn, team.code)
            return _state(conn, team.code)

    @router.post("/api/ghost/scan")
    def scan(req: ScanReq, team=Depends(current_team)) -> dict:
        load_places()
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            _ensure_started(conn, team.code)    # a first scan also starts the round
            r = _do_scan(conn, team.code, req.code)
            _sync_round(conn, team.code)
            return {**r, "state": _state(conn, team.code)}

    @router.post("/api/ghost/hint")
    def hint(team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            gt = _get(conn, team.code)
            if gt is None or gt["finished_at"]:
                raise HTTPException(409, "No riddle is open")
            if _phase(gt) == "final":
                if gt["final_hints"] >= 2:
                    raise HTTPException(409, "No hints left")
                conn.execute("UPDATE ghost_teams SET final_hints=final_hints+1 WHERE team_code=?", (team.code,))
            else:
                k = gt["step"]
                row = conn.execute("SELECT hints FROM ghost_steps WHERE team_code=? AND k=?", (team.code, k)).fetchone()
                if row["hints"] >= 3:
                    raise HTTPException(409, "No hints left for this riddle")
                conn.execute("UPDATE ghost_steps SET hints=hints+1 WHERE team_code=? AND k=?", (team.code, k))
            _sync_round(conn, team.code)
            return _state(conn, team.code)

    @router.post("/api/ghost/final")
    def final(req: FinalReq, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if _get(conn, team.code) is None:
                raise HTTPException(409, "Start Round 8 first")
            words = req.words
            if _is_admin(conn, team.code):      # TESTING: admin skip
                words = SETS[_get(conn, team.code)["set_no"]]["words"]
            r = _do_final(conn, team.code, words)
            _sync_round(conn, team.code)
            return {**r, "state": _state(conn, team.code)}

    @router.post("/api/ghost/admin/set/{n}")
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

    @router.post("/api/ghost/admin/skip")
    def admin_skip(team=Depends(current_team)) -> dict:
        """TESTING: admin/admin scans its next sticker (or solves the final) without walking."""
        places = load_places()
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if not _is_admin(conn, team.code):
                raise HTTPException(403, "Only the admin test account can skip")
            gt = _ensure_started(conn, team.code)
            conn.execute("UPDATE ghost_teams SET jam_until=NULL WHERE team_code=?", (team.code,))
            if _phase(gt) == "final":
                r = _do_final(conn, team.code, SETS[gt["set_no"]]["words"])
                r = {"result": "decoded", "points": 0, **r}
            elif _phase(gt) == "done":
                r = {"result": "done", "message": "Already finished.", "points": 0}
            else:
                r = _do_scan(conn, team.code, _target(gt, places)["code"])
            _sync_round(conn, team.code)
            return {**r, "state": _state(conn, team.code)}

    # ------------------------------------------------------------ organisers
    @router.get("/api/admin/ghost/overview", dependencies=[Depends(require_admin)])
    def overview() -> dict:
        places = load_places()
        with closing(db()) as conn:
            status = _round_status(conn)
            rows = conn.execute("SELECT t.code, t.name, t.username, g.* FROM teams t "
                                "LEFT JOIN ghost_teams g ON g.team_code=t.code ORDER BY t.created_at").fetchall()
            teams = []
            for r in rows:
                if r["set_no"] is None:
                    teams.append({"code": r["code"], "team_name": r["name"], "set": None})
                    continue
                hints = conn.execute("SELECT COALESCE(SUM(hints),0) FROM ghost_steps WHERE team_code=?",
                                     (r["code"],)).fetchone()[0] + r["final_hints"]
                last = conn.execute("SELECT code, result, at FROM ghost_scans WHERE team_code=? ORDER BY id DESC LIMIT 1",
                                    (r["code"],)).fetchone()
                tgt = _target(r, places) if not r["finished_at"] else None
                teams.append({
                    "code": r["code"], "team_name": r["name"], "set": r["set_no"], "phase": _phase(r),
                    "step": r["step"], "score": _score(conn, r), "penalties": r["penalties"], "hints": hints,
                    "next": tgt["name"] if tgt else None, "jam": _jam_left(r),
                    "last": dict(last) if last else None,
                    "is_test": (r["username"] or "").lower() in ("admin", "test1", "test2", "test3", "test4"),
                })
            feed = [dict(x) for x in conn.execute(
                "SELECT s.at, s.code, s.result, t.name AS team FROM ghost_scans s JOIN teams t ON t.code=s.team_code "
                "ORDER BY s.id DESC LIMIT 25")]
        used = {t["set"] for t in teams if t.get("set") and not t.get("is_test")}
        return {"round_status": status, "teams": teams, "feed": feed, "sets_total": len(SETS),
                "sets_free": len(SETS) - len(used)}

    @router.get("/api/admin/ghost/key", dependencies=[Depends(require_admin)])
    def answer_key() -> dict:
        places = load_places()
        sets = []
        for n, s in SETS.items():
            sets.append({"set": n, "message": " ".join(s["words"]), "route": [
                {"k": k + 1, "place": places["beacons"][b - 1]["name"], "code": places["beacons"][b - 1]["code"],
                 "cipher": s["ciphers"][k], "word": s["words"][s["order"][k]]} for k, b in enumerate(s["route"])]})
        stickers = [{"id": p["id"], "kind": p["kind"], "name": p["name"], "spot": p.get("spot", ""), "code": p["code"]}
                    for p in [*places["beacons"], *places["decoys"], places["ghost"]]]
        return {"sets": sets, "stickers": stickers}

    @router.get("/api/admin/ghost/stickers", response_class=HTMLResponse, dependencies=[Depends(require_admin)])
    def stickers(base: str, size_mm: int = 30, show_code: int = 1) -> str:
        return sticker_sheet(load_places(), base, size_mm, bool(show_code))

    @router.get("/api/admin/ghost/stickers.pdf", dependencies=[Depends(require_admin)])
    def stickers_pdf(base: str, size_mm: int = 30, show_code: int = 1) -> Response:
        pdf = sticker_pdf(load_places(), base, size_mm, bool(show_code))
        return Response(pdf, media_type="application/pdf",
                        headers={"Content-Disposition": 'attachment; filename="ghost-signal-stickers.pdf"'})

    @router.post("/api/admin/ghost/reset/{code}", dependencies=[Depends(require_admin)])
    def reset(code: str) -> dict:
        code = code.strip().upper()
        with closing(db()) as conn, conn:
            _wipe(conn, code)
            _sync_round(conn, code)
        return {"team": code, "reset": True}

    @router.get("/api/admin/ghost-console", response_class=HTMLResponse)
    def console() -> str:
        return CONSOLE_HTML

    return router


def progress_rows(conn: sqlite3.Connection) -> list[tuple[str, int]]:
    """(team, beacons found + 1 when finished) for the TV, out of N_STEPS + 1."""
    try:
        return [(r[0], r[1]) for r in conn.execute(
            "SELECT team_code, step + CASE WHEN finished_at IS NOT NULL THEN 1 ELSE 0 END FROM ghost_teams")]
    except sqlite3.Error:
        return []


def init_tables(conn: sqlite3.Connection) -> None:
    conn.executescript(
        """
        CREATE TABLE IF NOT EXISTS ghost_teams (
            team_code    TEXT PRIMARY KEY REFERENCES teams(code) ON DELETE CASCADE,
            set_no       INTEGER NOT NULL,
            started_at   TEXT NOT NULL,
            finished_at  TEXT,
            step         INTEGER NOT NULL DEFAULT 0,
            at_ghost     INTEGER NOT NULL DEFAULT 0,
            penalties    INTEGER NOT NULL DEFAULT 0,
            wrong_streak INTEGER NOT NULL DEFAULT 0,
            bad_codes    INTEGER NOT NULL DEFAULT 0,
            jam_until    TEXT,
            final_hints  INTEGER NOT NULL DEFAULT 0,
            final_wrong  INTEGER NOT NULL DEFAULT 0,
            final_points INTEGER NOT NULL DEFAULT 0,
            bonus        INTEGER NOT NULL DEFAULT 0
        );
        CREATE TABLE IF NOT EXISTS ghost_steps (
            team_code TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
            k         INTEGER NOT NULL,
            points    INTEGER NOT NULL DEFAULT 0,
            hints     INTEGER NOT NULL DEFAULT 0,
            found_at  TEXT,
            PRIMARY KEY (team_code, k)
        );
        CREATE TABLE IF NOT EXISTS ghost_scans (
            id        INTEGER PRIMARY KEY AUTOINCREMENT,
            team_code TEXT NOT NULL REFERENCES teams(code) ON DELETE CASCADE,
            code      TEXT NOT NULL,
            result    TEXT NOT NULL,
            at        TEXT NOT NULL
        );
        """
    )


# ---------------------------------------------------------- sticker sheet
def _qr_svg(text: str, size_mm: float) -> str:
    import segno  # only needed for printing stickers
    q = segno.make(text, error="m", boost_error=False)
    m = [list(r) for r in q.matrix]
    border = 2
    n = len(m) + 2 * border
    rects = "".join(f'<rect x="{x + border}" y="{y + border}" width="1.02" height="1.02"/>'
                    for y, row in enumerate(m) for x, v in enumerate(row) if v)
    return (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {n} {n}" width="{size_mm}mm" '
            f'height="{size_mm}mm" shape-rendering="crispEdges"><rect width="{n}" height="{n}" fill="#fff"/>'
            f'<g fill="#000">{rects}</g></svg>')


def sticker_sheet(places: dict, base: str, size_mm: int, show_code: bool) -> str:
    base = base.strip().rstrip("/")
    if not re.match(r"^https?://[A-Za-z0-9.\-:]+$", base):
        raise HTTPException(422, "Base address must look like https://name.trycloudflare.com")
    size_mm = max(15, min(60, size_mm))
    allp = [*places["beacons"], *places["decoys"], places["ghost"]]
    # Shuffle so the sheet order gives nothing away; the placement list maps code -> place.
    order = sorted(allp, key=lambda p: p["code"])
    cells = []
    for p in order:
        svg = _qr_svg(f"{base.upper()}/G/{p['code']}", size_mm)
        code = f'<div class="code">{p["code"]}</div>' if show_code else ""
        cells.append(f'<div class="st">{svg}{code}</div>')
    rows = "".join(
        f"<tr><td><b>{p['code']}</b></td><td>{html.escape(p['id'])}</td><td>{p['kind']}</td>"
        f"<td>{html.escape(p['name'])}</td><td>{html.escape(p.get('spot', ''))}</td><td>☐</td></tr>"
        for p in allp)
    return f"""<!doctype html><html><head><meta charset="utf-8"><title>Ghost Signal stickers</title>
<style>
@page {{ size: A4; margin: 10mm; }}
body {{ font-family: Segoe UI, Arial, sans-serif; margin: 0; padding: 10mm; color: #111; }}
@media print {{ body {{ padding: 0; }} .noprint {{ display: none; }} .page2 {{ page-break-before: always; }} }}
.tip {{ background: #fff6d6; border: 1px solid #e6c95c; padding: 8px 10px; font-size: 12px; margin-bottom: 8px; }}
h1 {{ font-size: 14px; margin: 0 0 6px; letter-spacing: 1px; }}
.grid {{ display: flex; flex-wrap: wrap; gap: 4mm; }}
.st {{ border: 0.25mm dashed #aaa; padding: 1.5mm; line-height: 0; }}
.st svg {{ display: block; }}
.code {{ font: 700 2.8mm/1 Consolas, monospace; letter-spacing: .6mm; text-align: center; margin-top: 1mm; }}
table {{ border-collapse: collapse; width: 100%; font-size: 11px; }}
td, th {{ border-bottom: 1px solid #ccc; padding: 4px 6px; text-align: left; }}
small {{ color: #555; }}
</style></head><body>
<div class="tip noprint">Print with <b>Scale 100% / Actual size</b>, headers and footers off, on matte paper.
Page 1 = the 25 stickers to cut out (sorted by code, so the sheet does not show which is a decoy).
Page 2 = the placement list for organisers only. Stickers point to <b>{html.escape(base)}</b>:
if the tunnel address changes, print again.</div>
<h1>GHOST SIGNAL · 25 STICKERS · {size_mm / 10:g} cm</h1>
<div class="grid">{''.join(cells)}</div>
<div class="page2"><h1 style="margin-top:8mm">PLACEMENT LIST · ORGANISERS ONLY</h1>
<small>Stick each code at its place. Tick when done. Then scan every sticker once with a test account.</small>
<table><tr><th>Code</th><th>ID</th><th>Kind</th><th>Place</th><th>Exact spot</th><th>Placed</th></tr>{rows}</table></div>
</body></html>"""


# ------------------------------------------------------------ sticker PDF
_MM = 72 / 25.4
_A4 = (210.0, 297.0)


def _pdf_text(t: str) -> str:
    t = t.encode("latin-1", "replace").decode("latin-1")
    return t.replace("\\", "\\\\").replace("(", "\\(").replace(")", "\\)")


def _cut(t: str, n: int) -> str:
    return t if len(t) <= n else t[: n - 2].rstrip() + ".."


class _Page:
    """Tiny PDF page writer; coordinates in mm from the TOP-left corner."""

    def __init__(self) -> None:
        self.ops: list[str] = []

    def text(self, x: float, y: float, t: str, size: float = 9, font: str = "F1", spacing: float = 0) -> None:
        self.ops.append(f"BT /{font} {size} Tf {spacing} Tc {x * _MM:.2f} {(_A4[1] - y) * _MM:.2f} Td "
                        f"({_pdf_text(t)}) Tj ET")

    def rect(self, x: float, y: float, w: float, h: float, dash: bool = False, gray: float = 0.6) -> None:
        d = "[3 2] 0 d" if dash else "[] 0 d"
        self.ops.append(f"{gray} {gray} {gray} RG 0.5 w {d} {x * _MM:.2f} {(_A4[1] - y - h) * _MM:.2f} "
                        f"{w * _MM:.2f} {h * _MM:.2f} re S [] 0 d")

    def line(self, x1: float, y1: float, x2: float, y2: float, width: float = 0.8) -> None:
        self.ops.append(f"0 0 0 RG {width} w {x1 * _MM:.2f} {(_A4[1] - y1) * _MM:.2f} m "
                        f"{x2 * _MM:.2f} {(_A4[1] - y2) * _MM:.2f} l S")

    def qr(self, x: float, y: float, size: float, text: str) -> None:
        import segno
        q = segno.make(text, error="m", boost_error=False)
        m = [list(r) for r in q.matrix]
        border = 2
        cell = size / (len(m) + 2 * border)
        parts = ["1 1 1 rg", f"{x * _MM:.2f} {(_A4[1] - y - size) * _MM:.2f} {size * _MM:.2f} {size * _MM:.2f} re f",
                 "0 0 0 rg"]
        s = cell * _MM * 1.02
        for r, row in enumerate(m):
            for c, v in enumerate(row):
                if v:
                    px = (x + (c + border) * cell) * _MM
                    py = (_A4[1] - y - (r + border + 1) * cell) * _MM
                    parts.append(f"{px:.3f} {py:.3f} {s:.3f} {s:.3f} re")
        parts.append("f")
        self.ops.append("\n".join(parts))

    def stream(self) -> bytes:
        return "\n".join(self.ops).encode("latin-1")


def _pdf(pages: list[_Page]) -> bytes:
    fonts = ["Helvetica", "Helvetica-Bold", "Courier-Bold"]
    objs: list[bytes] = []
    n_pages = len(pages)
    first_page = 3 + len(fonts)
    kids = " ".join(f"{first_page + 2 * i} 0 R" for i in range(n_pages))
    objs.append(b"<< /Type /Catalog /Pages 2 0 R >>")
    objs.append(f"<< /Type /Pages /Kids [{kids}] /Count {n_pages} >>".encode())
    for f in fonts:
        objs.append(f"<< /Type /Font /Subtype /Type1 /BaseFont /{f} /Encoding /WinAnsiEncoding >>".encode())
    font_res = " ".join(f"/F{i + 1} {3 + i} 0 R" for i in range(len(fonts)))
    for i, pg in enumerate(pages):
        content_no = first_page + 2 * i + 1
        objs.append((f"<< /Type /Page /Parent 2 0 R /MediaBox [0 0 {_A4[0] * _MM:.2f} {_A4[1] * _MM:.2f}] "
                     f"/Resources << /Font << {font_res} >> >> /Contents {content_no} 0 R >>").encode())
        data = pg.stream()
        objs.append(f"<< /Length {len(data)} >>\nstream\n".encode() + data + b"\nendstream")
    out = bytearray(b"%PDF-1.4\n%\xe2\xe3\xcf\xd3\n")
    offsets = []
    for i, o in enumerate(objs, 1):
        offsets.append(len(out))
        out += f"{i} 0 obj\n".encode() + o + b"\nendobj\n"
    xref = len(out)
    out += f"xref\n0 {len(objs) + 1}\n0000000000 65535 f \n".encode()
    for off in offsets:
        out += f"{off:010d} 00000 n \n".encode()
    out += f"trailer\n<< /Size {len(objs) + 1} /Root 1 0 R >>\nstartxref\n{xref}\n%%EOF\n".encode()
    return bytes(out)


def sticker_pdf(places: dict, base: str, size_mm: int = 30, show_code: bool = True) -> bytes:
    """A4 PDF: page 1 = every sticker at true size with cut lines, page 2 = placement list."""
    base = base.strip().rstrip("/")
    if not re.match(r"^https?://[A-Za-z0-9.\-:]+$", base):
        raise HTTPException(422, "Base address must look like https://name.trycloudflare.com")
    size = float(max(15, min(60, size_mm)))
    allp = [*places["beacons"], *places["decoys"], places["ghost"]]
    order = sorted(allp, key=lambda p: p["code"])

    p1 = _Page()
    p1.text(10, 14, f"GHOST SIGNAL  -  {len(allp)} STICKERS  -  {size / 10:g} cm", 12, "F2")
    p1.text(10, 19.5, f"QR address: {base}/G/<code>     Print at 100% / Actual size (not 'fit to page'). "
                      "Cut along the dashed lines.", 7.5)
    pad, code_h, gap = 3.0, (5.0 if show_code else 0.0), 2.0
    w, h = size + 2 * pad, size + 2 * pad + code_h
    cols = int((190 + gap) // (w + gap))
    x0, y0 = 10.0, 24.0
    for i, pl in enumerate(order):
        r, c = divmod(i, cols)
        x, y = x0 + c * (w + gap), y0 + r * (h + gap)
        p1.rect(x, y, w, h, dash=True)
        p1.qr(x + pad, y + pad, size, f"{base.upper()}/G/{pl['code']}")
        if show_code:
            fs, sp = 8.0, 1.5
            tw = (4 * 0.6 * fs + 3 * sp) / _MM
            p1.text(x + w / 2 - tw / 2, y + pad + size + 3.6, pl["code"], fs, "F3", sp)
    yb = y0 + ((len(order) + cols - 1) // cols) * (h + gap) + 8
    p1.line(10, yb, 60, yb)
    p1.line(10, yb - 1.5, 10, yb + 1.5)
    p1.line(60, yb - 1.5, 60, yb + 1.5)
    p1.text(63, yb + 1.2, "Print check: this bar must measure exactly 5 cm.", 7.5)
    p1.text(10, yb + 8, "Sorted by code so the sheet does not show which sticker is a decoy. "
                        "Page 2 (organisers only) says where each one goes.", 7.5)

    p2 = _Page()
    p2.text(10, 14, "GHOST SIGNAL  -  PLACEMENT LIST  -  ORGANISERS ONLY", 12, "F2")
    p2.text(10, 19.5, "Stick each code at its place and tick the box. Then scan every sticker once with a test "
                      "account.", 8)
    cols2 = [(10, "CODE"), (26, "KIND"), (50, "PLACE"), (112, "EXACT SPOT"), (192, "OK")]
    y = 29.0
    for x, t in cols2:
        p2.text(x, y, t, 7.5, "F2")
    p2.line(10, y + 1.8, 200, y + 1.8, 0.4)
    kinds = {"beacon": "Beacon", "decoy": "DECOY", "ghost": "GHOST ROOM"}
    for pl in allp:
        y += 7.6
        p2.text(10, y, pl["code"], 9, "F3", 1)
        p2.text(26, y, kinds[pl["kind"]] + (f" {pl['n']}" if pl["kind"] == "beacon" else ""), 8,
                "F2" if pl["kind"] != "beacon" else "F1")
        p2.text(50, y, _cut(pl["name"], 36), 8)
        p2.text(112, y, _cut(pl.get("spot", "") or "-", 48), 8)
        p2.rect(192, y - 3.2, 4, 4, gray=0.2)
        p2.line(10, y + 2.6, 200, y + 2.6, 0.2)
    return _pdf([p1, p2])


CONSOLE_HTML = """<!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width,initial-scale=1">
<title>Ghost Signal - organiser console</title>
<style>
body{font:15px system-ui,sans-serif;background:#0b0f1a;color:#ede6d6;margin:0;padding:24px;max-width:1100px}
h1{font-size:20px;color:#5cffb5;margin:0 0 4px}h2{font-size:15px;color:#e8b64c;margin:26px 0 6px}p{color:#8a93a8;margin:4px 0 16px}
input,button{font:inherit;padding:8px 12px;border-radius:8px;border:1px solid #2a3348;background:#151c2c;color:#ede6d6}
button{cursor:pointer}button.go{background:#5cffb5;color:#0b0f1a;border:0;font-weight:700}
table{width:100%;border-collapse:collapse;margin-top:10px}th,td{padding:7px 9px;border-bottom:1px solid #2a3348;text-align:left;font-size:14px}
th{color:#8a93a8;font-weight:600;font-size:12px;letter-spacing:1px;text-transform:uppercase}
.pill{padding:3px 10px;border-radius:99px;font-size:12px;background:#2a3348}.live{background:#1d5b4f;color:#9ff0e2}
.err{color:#e5675b;margin-top:10px}.row{display:flex;gap:10px;align-items:center;flex-wrap:wrap}
.mono{font-family:Consolas,monospace}.dim{color:#8a93a8}.bad{color:#e5675b}.ok{color:#5cffb5}
details{margin-top:8px}summary{cursor:pointer;color:#e8b64c}
</style>
<h1>Ghost Signal - Round 8 console</h1>
<p>Open the round, print the stickers, watch every team's next place, and reset a team if needed.</p>
<div class=row><input id=key type=password placeholder="Organiser key" size=26>
<button class=go onclick="save()">Connect</button>
<span id=st class=pill>unknown</span>
<button onclick="setRound('live')">Open round 8</button><button onclick="setRound('closed')">Close round 8</button>
<span id=free class=dim></span></div>
<div id=err class=err></div>

<h2>Print stickers</h2>
<div class=row>Address in the QR codes: <input id=base size=46>
<label class=dim><input type=checkbox id=showcode checked> 4-letter code under each QR</label>
<button onclick="stickers()">Open sticker sheet</button><button class=go onclick="pdf()">Download PDF</button></div>
<p class=dim style="margin-top:6px">Use the public tunnel address (https://….trycloudflare.com). It is filled in from the address you opened this console with.</p>

<h2>Teams</h2>
<table><thead><tr><th>Team</th><th>Route</th><th>Progress</th><th>Heading to</th><th>Score</th><th>Penalties</th><th>Hints</th><th>Last scan</th><th></th></tr></thead><tbody id=rows></tbody></table>

<h2>Live scans</h2>
<table><tbody id=feed></tbody></table>

<h2>Answer key</h2>
<details><summary>Show every route (organisers only)</summary><div id=keybox class=dim>loading…</div></details>
<script>
const $=id=>document.getElementById(id);
let key=localStorage.getItem('wc_key')||'';$('key').value=key;$('base').value='https://treasurehunt.xarvis.online';
function save(){key=$('key').value.trim();localStorage.setItem('wc_key',key);load();loadKey()}
async function call(path,method='GET',body,raw){
  const r=await fetch(path,{method,headers:{'X-Admin-Key':key,'Content-Type':'application/json'},body:body?JSON.stringify(body):undefined});
  if(!r.ok){let m='Error '+r.status;try{m=(await r.json()).detail||m}catch(e){}throw new Error(m)}
  return raw?r.text():r.json();
}
async function setRound(s){try{await call('/api/admin/rounds/8','PUT',{status:s});load()}catch(e){$('err').textContent=e.message}}
async function reset(c){if(!confirm('Reset '+c+' and free its route?'))return;try{await call('/api/admin/ghost/reset/'+c,'POST');load()}catch(e){$('err').textContent=e.message}}
async function stickers(){
  const w=window.open('','_blank');
  try{const h=await call('/api/admin/ghost/stickers?base='+encodeURIComponent($('base').value.trim())+'&show_code='+($('showcode').checked?1:0),'GET',null,true);
      w.document.open();w.document.write(h);w.document.close()}catch(e){w.close();$('err').textContent=e.message}
}
async function pdf(){
  try{const r=await fetch('/api/admin/ghost/stickers.pdf?base='+encodeURIComponent($('base').value.trim())+'&show_code='+($('showcode').checked?1:0),{headers:{'X-Admin-Key':key}});
    if(!r.ok){let m='Error '+r.status;try{m=(await r.json()).detail||m}catch(e){}throw new Error(m)}
    const a=document.createElement('a');a.href=URL.createObjectURL(await r.blob());a.download='ghost-signal-stickers.pdf';a.click()}
  catch(e){$('err').textContent=e.message}
}
function prog(t){if(!t.set)return '<span class=dim>not started</span>';
  if(t.phase==='done')return '<span class=ok>finished</span>';
  if(t.phase==='final')return 'ordering the message';
  if(t.phase==='ghost')return '8/8 · looking for the Ghost Room';
  return 'beacon '+(t.step+1)+' / 8'}
function ago(s){if(!s)return '';const d=Math.round((Date.now()-Date.parse(s))/1000);return d<60?d+'s ago':Math.round(d/60)+'m ago'}
async function load(){
  if(!key)return;
  try{
    const d=await call('/api/admin/ghost/overview');$('err').textContent='';
    $('st').textContent='round 8: '+d.round_status;$('st').className='pill '+(d.round_status==='live'?'live':'');
    $('free').textContent=d.sets_free+' of '+d.sets_total+' routes still free';
    $('rows').innerHTML=d.teams.map(t=>'<tr><td>'+esc(t.team_name)+'</td><td>'+(t.set?'#'+t.set:'-')+'</td><td>'+prog(t)+
      (t.jam?' <span class=bad>(jammed '+t.jam+'s)</span>':'')+'</td><td>'+esc(t.next||'')+'</td><td>'+(t.score??'')+'</td><td>'+(t.penalties??'')+
      '</td><td>'+(t.hints??'')+'</td><td class=dim>'+(t.last?('<span class=mono>'+t.last.code+'</span> '+t.last.result+' · '+ago(t.last.at)):'')+
      '</td><td>'+(t.set?'<button onclick="reset(\\''+t.code+'\\')">Reset</button>':'')+'</td></tr>').join('');
    $('feed').innerHTML=d.feed.map(f=>'<tr><td class=dim>'+ago(f.at)+'</td><td>'+esc(f.team)+'</td><td class=mono>'+f.code+
      '</td><td class="'+(/found|ghost|decoded/.test(f.result)?'ok':/decoy|wrong|unknown/.test(f.result)?'bad':'dim')+'">'+f.result+'</td></tr>').join('')||'<tr><td class=dim>no scans yet</td></tr>';
  }catch(e){$('err').textContent=e.message}
}
async function loadKey(){
  if(!key)return;
  try{const k=await call('/api/admin/ghost/key');
    $('keybox').innerHTML=k.sets.map(s=>'<p><b style="color:#ede6d6">Route #'+s.set+'</b> · '+esc(s.message)+'<br>'+
      s.route.map(r=>r.k+'. '+esc(r.place)+' <span class=mono>'+r.code+'</span> ('+r.cipher+' → '+r.word+')').join('<br>')+'</p>').join('')+
      '<p><b style="color:#ede6d6">Stickers</b><br>'+k.stickers.map(s=>'<span class=mono>'+s.code+'</span> '+s.id+' '+esc(s.name)).join('<br>')+'</p>';
  }catch(e){$('keybox').textContent=e.message}
}
function esc(s){return String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
load();loadKey();setInterval(load,4000);
</script>"""
