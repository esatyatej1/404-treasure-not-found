"""Round 8 - Ghost Signal (real-world QR hunt).

25 small QR stickers are hidden around the venue: 20 beacons, 4 decoys and the
Ghost Room. Every team visits 4 places: 3 beacons from its own route, then the
Ghost Room. No two routes meet the same beacon at the same step, and no two
routes share more than one beacon.

Every place is locked behind three seals, opened one after another:

  1. the lights: a ghost light wanders over a letter grid. Only the solid lights
     tell the truth, and how to read them changes from place to place -> word 1
  2. the locked word: one word, encrypted with the help of word 1 -> word 2
  3. the riddle: encrypted twice, the inner lock is Vigenere keyed by word 2

A sticker code only counts once the riddle (seal 3) of that place is showing, so
sending codes at random does not get around the riddles. The team then works out
which place the riddle means, scans the sticker there (the phone opens /G/CODE,
which only shows the code) and types that code on the laptop. The 3 beacons give
the 8 words of the team's hidden message, out of order; after the Ghost Room the
team puts them in the right order.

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
from datetime import datetime, timedelta
from pathlib import Path
from typing import Callable

from fastapi import APIRouter, Depends, HTTPException
from fastapi.responses import HTMLResponse, Response
from pydantic import BaseModel, Field

from . import gameclock, sequence

ROUND_NO = 8
DATA_DIR = Path(__file__).resolve().parent.parent / "data" / "ghost"
AL = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"

N_STEPS = 3                        # beacons on a route
N_PLACES = N_STEPS + 1             # and the Ghost Room
WORDS_PER_BEACON = (3, 3, 2)       # how the 8 message words are handed out
N_WORDS = sum(WORDS_PER_BEACON)
PLACE_POINTS = 60
PLACE_MIN = 5
# Hints per seal: the light's word | how the word is locked, the word itself |
# how the riddle is locked, the plain riddle, the exact spot.
HINT_COST = ((5,), (5, 10), (10, 10, 15))
HINT_NAMES = (("The light's word",), ("How this word is locked", "The word itself"),
              ("How the riddle is locked", "The plain riddle", "The exact spot"))
N_SEALS = 3
WRONG_WORD_PENALTY = 3
FINAL_POINTS = 80
FINAL_MIN = 20
FINAL_WRONG = 10
FINAL_HINT_COST = (10, 20)         # first+last word, every position
WRONG_SCAN_PENALTY = 10
DECOY_PENALTY = 15
JAM_AFTER = 3                      # wrong words or codes in a row
JAM_SECONDS = 45
BAD_CODE_JAM = 5                   # unknown typed codes in a row
FINAL_LOCK_AFTER = 3
FINAL_LOCK_SECONDS = 30
BONUS_MAX = 80
BONUS_FULL_SECONDS = 25 * 60
BONUS_ZERO_SECONDS = 60 * 60
MAX_SCORE = N_PLACES * PLACE_POINTS + FINAL_POINTS + BONUS_MAX

# ------------------------------------------------------------------ sets
# Beacon numbers 1..20 in visiting order. Found by search: no two routes share a
# beacon at the same step or more than one beacon in all, every beacon is used,
# and each route crosses three different areas of the office.
ROUTES = [
    [15, 20, 6], [14, 4, 1], [17, 2, 7], [3, 7, 15], [13, 5, 18],
    [19, 10, 8], [20, 14, 16], [8, 6, 11], [10, 17, 3], [12, 9, 19],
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
# Eight words a set: (light's word, locked word) for each of its 4 places. No J.
SEAL_WORDS = [
    "LANTERN MARBLE COPPER WINDOW FALCON TEMPLE HARBOR VIOLET",
    "PIRATE SADDLE MEADOW CANDLE BRONZE THUNDER ISLAND PEPPER",
    "ANCHOR WHISTLE GARDEN MUSTARD MONKEY PLANET RIBBON CASTLE",
    "DESERT PICKLE HAMMER ORCHID COMPASS TURTLE VELVET BASKET",
    "SAILOR MAGNET TUNNEL CHERRY PARROT BLANKET WINTER GOBLET",
    "FEATHER LADDER COBALT PUPPET SPIDER MIRROR RAIDER NUTMEG",
    "BUTTON GLACIER ROCKET SAFFRON PILLOW DAGGER CANYON TROPHY",
    "KETTLE PARADE DRAGON HONEST SCARLET BISCUIT GUITAR MUSEUM",
    "COTTON VOLCANO TICKET EMERALD FOREST PENCIL WALNUT CIRCUS",
    "BANDIT TEAPOT CAMERA LOBSTER OYSTER HELMET MARKET THIRST",
]
LIGHT_KINDS = ["plain", "back", "left", "above"]
WORD_KINDS = ["square", "numbers", "morse", "vigenere"]
OUTER_KINDS = ["mirror", "backward", "rail", "stairs"]


def _build_set(n: int) -> dict:
    words = MESSAGES[n - 1].split()
    order = list(range(N_WORDS))
    random.Random(n * 97 + 13).shuffle(order)       # which words each beacon gives
    given, at = [], 0
    for size in WORDS_PER_BEACON:
        given.append([words[i] for i in order[at:at + size]])
        at += size
    w = SEAL_WORDS[n - 1].split()
    seals = [{"light": w[2 * k], "word": w[2 * k + 1], "light_kind": LIGHT_KINDS[(n // 2 + k) % 4],
              "word_kind": WORD_KINDS[(n * 3 + k) % 4], "outer": OUTER_KINDS[(n + 2 * k + k // 2) % 4]}
             for k in range(N_PLACES)]
    return {"set": n, "route": ROUTES[n - 1], "words": words, "given": given, "seals": seals}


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


# ----------------------------------------------------------------- seals
def light_seal(kind: str, word: str, seed: int) -> dict:
    """Seal 1: a 5x5 letter grid and the lights that wander over it."""
    rnd = random.Random(seed * 7919 + 5)
    grid = [c for c in AL if c != "J"]
    rnd.shuffle(grid)
    frames = []
    for c in (word[::-1] if kind == "back" else word):
        row, col = divmod(grid.index(c), 5)
        if kind == "left":          # the light is one step left of the letter
            col = (col - 1) % 5
        elif kind == "above":       # the light is one step above the letter
            row = (row - 1) % 5
        frames.append({"cell": row * 5 + col, "solid": True})
    for _ in range(5):              # hollow lights lie
        frames.insert(rnd.randrange(len(frames) + 1), {"cell": rnd.randrange(25), "solid": False})
    cue, how = {
        "plain": ("Hollow lights lie. Solid lights speak plainly.",
                  "Read the letter under every solid light, in order."),
        "back": ("Hollow lights lie. Solid lights speak from the last breath to the first.",
                 "Read the letter under every solid light, then turn the word around."),
        "left": ("Hollow lights lie. A solid light always stops one step short of the truth, walking as you read.",
                 "Take the letter just right of every solid light (from the right edge, go to the start of the same row)."),
        "above": ("Hollow lights lie. A solid light floats, and the truth lies right beneath it.",
                  "Take the letter just below every solid light (from the bottom row, go to the top of the same column)."),
    }[kind]
    return {"grid": "".join(grid), "frames": frames, "cue": cue, "how": how}


def key_square(word: str) -> str:
    return "".join(dict.fromkeys(word + AL.replace("J", "")))


def word_seal(kind: str, word: str, light: str) -> tuple[str, str, str]:
    """Seal 2 -> (locked word, cue, how to open it)."""
    if kind == "square":
        sq = key_square(light)
        return (" ".join(f"{sq.index(c) // 5 + 1}{sq.index(c) % 5 + 1}" for c in word),
                "The light's word moves into the square first and never says a letter twice. "
                "The rest of the alphabet follows in line. J was not invited.",
                f"Draw a 5×5 square. Fill it row by row with {light} (skip repeated letters), then the other letters "
                "A to Z without J. Each pair is row, then column.")
    if kind == "numbers":
        add = AL.index(light[0]) + 1
        return ("-".join(str(26 - AL.index(c) + add) for c in word),
                "This alphabet is counted from its far end, and every number has swallowed the first letter of the light's word.",
                f"{light[0]} is letter {add}, so take {add} away from every number. Then count from the end: Z=1, Y=2 … A=26.")
    if kind == "morse":
        swap = str.maketrans(".-", "-.")
        return ("   ".join(MORSE[c].translate(swap) for c in _shift(word, len(light))),
                "Every dot is a dash and every dash is a dot. What you hear has run ahead, "
                "as many steps as the light's word has letters.",
                f"Swap dots and dashes, read the Morse code, then move every letter back by {len(light)}.")
    if kind == "vigenere":
        return (_vig(word, light)[::-1],
                "Turn it around first. Then every letter of the light's word pulls one letter back.",
                f"Reverse the letters, then undo a Vigenère cipher with the key {light}.")
    raise ValueError(kind)


def riddle_seal(outer: str, riddle: str, word: str) -> tuple[str, str, str]:
    """Seal 3 -> (riddle locked twice, cue, how to open it)."""
    t = _vig(plain(riddle), word)
    text, cue, how = {
        "mirror": (lambda: (_atbash(t), "a mirror, where the first letter of the alphabet stares at the last",
                            "swap every letter with its mirror (A↔Z, B↔Y …)")),
        "backward": (lambda: (" ".join(w[::-1] for w in t.split()), "each word walks backwards, but keeps its place in line",
                              "write every word backwards")),
        "rail": (lambda: (_rail(t), "the letters ran down and up three stairs, and were swept up stair by stair. "
                                    "The gaps mean nothing",
                          "it is a rail fence with 3 rails. Ignore the gaps, write the letters back in a zig-zag over "
                          "3 rows and read along the zig-zag")),
        "stairs": (lambda: (" ".join(_shift(w, i) for i, w in enumerate(t.split(), 1)),
                            "the first word took one step forward, the second took two, and nobody stopped climbing",
                            "move the letters of word 1 back by 1, word 2 back by 2, word 3 back by 3, and so on")),
    }[outer]()
    return (text, f"Two locks. The outer one: {cue}. The inner one: the word you just won pulls the letters back, "
                  "one by one, and gaps do not count.",
            f"First {how}. Then undo a Vigenère cipher with the key {word}, skipping the spaces.")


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
    return gameclock.now()


class ScanReq(BaseModel):
    code: str = Field(min_length=1, max_length=12)


class SealReq(BaseModel):
    word: str = Field(min_length=0, max_length=20)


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

    def _fragments(gt) -> list[str]:
        return [w for given in SETS[gt["set_no"]]["given"][:gt["step"]] for w in given]

    def _clue(gt, row, places) -> dict:
        """The one seal this team is working on. Later seals are never sent."""
        k, seal = gt["step"], row["seal"]
        x = SETS[gt["set_no"]]["seals"][k]
        tgt = _target(gt, places)
        out = {"n": k + 1, "is_ghost": k == N_STEPS, "seal": seal + 1, "seals_total": N_SEALS,
               "won": [x["light"], x["word"]][:seal], "grid": "", "frames": [], "text": ""}
        if seal == 0:
            li = light_seal(x["light_kind"], x["light"], gt["set_no"] * 10 + k)
            out.update(title="The wandering light", cue=li["cue"], grid=li["grid"], frames=li["frames"])
            hints = [f"{x['light']}. {li['how']}"]
        elif seal == 1:
            text, cue, how = word_seal(x["word_kind"], x["word"], x["light"])
            out.update(title="The locked word", cue=cue, text=text)
            hints = [how, x["word"]]
        else:
            text, cue, how = riddle_seal(x["outer"], tgt["riddle"], x["word"])
            out.update(title="The riddle", cue=cue, text=text)
            hints = [how, "“" + tgt["riddle"] + "”", f"{tgt['name']}: {tgt['spot']}"]
        used = row[f"h{seal}"]
        left = len(hints) - used
        out.update(hints=[{"name": HINT_NAMES[seal][i], "text": hints[i]} for i in range(used)], hints_left=left,
                   next_hint_cost=HINT_COST[seal][used] if left else 0,
                   next_hint_name=HINT_NAMES[seal][used] if left else "")
        return out

    def _state(conn, code: str) -> dict:
        status = _round_status(conn, code)
        gt = conn.execute("SELECT * FROM ghost_teams WHERE team_code=?", (code,)).fetchone()
        admin = _is_admin(conn, code)
        base = {
            "round_status": status, "started": gt is not None, "finished": False, "phase": "intro",
            "step": 0, "total": N_PLACES, "words_total": N_WORDS, "score": 0, "bonus": 0, "penalties": 0, "max_score": MAX_SCORE,
            "elapsed_seconds": 0, "jam_seconds": 0, "is_admin": admin, "set_no": None,
            "sets_total": len(SETS), "clue": None, "fragments": [], "final": None, "steps": [],
            "beacon_points": PLACE_POINTS, "final_points_max": FINAL_POINTS,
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
        found = gt["step"] + gt["at_ghost"]          # places reached, the Ghost Room included
        out = {**base, "finished": phase == "done", "phase": phase, "step": found,
               "score": _score(conn, gt), "bonus": gt["bonus"], "penalties": gt["penalties"],
               "elapsed_seconds": int((end - start).total_seconds()), "jam_seconds": _jam_left(gt),
               "fragments": _fragments(gt),
               "steps": [{"k": k + 1, "points": rows[k]["points"] if k in rows and k < found else 0,
                          "status": "found" if k < found else "current" if k == found else "locked"}
                         for k in range(N_PLACES)]}
        if phase in ("hunt", "ghost"):
            out["clue"] = _clue(gt, rows[gt["step"]], places)
        if phase == "final":
            fh = gt["final_hints"]
            reveal = []
            if fh >= 1:
                reveal = [0, N_WORDS - 1]
            if fh >= 2:
                reveal = list(range(N_WORDS))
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

    def _strike(conn, gt, penalty: int) -> bool:
        """Book a wrong word or code. True when it was one too many and the signal is now jammed."""
        streak = gt["wrong_streak"] + 1
        jam = (_now() + timedelta(seconds=JAM_SECONDS)).isoformat() if streak >= JAM_AFTER else None
        conn.execute("UPDATE ghost_teams SET penalties=penalties+?, wrong_streak=?, jam_until=COALESCE(?, jam_until) "
                     "WHERE team_code=?", (penalty, 0 if jam else streak, jam, gt["team_code"]))
        return jam is not None

    def _do_seal(conn, team_code: str, raw: str) -> dict:
        gt = _get(conn, team_code)
        if _round_status(conn, team_code) == "closed" and not _is_admin(conn, team_code):
            raise HTTPException(409, "Round 8 is closed")
        if _phase(gt) not in ("hunt", "ghost"):
            raise HTTPException(409, "No seal is waiting for a word")
        left = _jam_left(gt)
        if left > 0:
            raise HTTPException(429, f"Signal jammed. It comes back in {left} seconds.")
        k = gt["step"]
        seal = conn.execute("SELECT seal FROM ghost_steps WHERE team_code=? AND k=?", (team_code, k)).fetchone()["seal"]
        if seal >= N_SEALS - 1:
            raise HTTPException(409, "The last seal has no word. Solve the riddle, go there and send the sticker's code.")
        x = SETS[gt["set_no"]]["seals"][k]
        want = x["light"] if seal == 0 else x["word"]
        given = re.sub(r"[^A-Z]", "", raw.upper())
        if not given and not _is_admin(conn, team_code):
            raise HTTPException(422, "Type the word first")
        if given != want and not _is_admin(conn, team_code):      # TESTING: admin opens any seal
            msg = f"The seal holds. That is not the word. −{WRONG_WORD_PENALTY} gold coins."
            if _strike(conn, gt, WRONG_WORD_PENALTY):
                msg += f" Three misses in a row: signal jammed for {JAM_SECONDS} seconds."
            return {"result": "garbled", "message": msg, "points": -WRONG_WORD_PENALTY}
        conn.execute("UPDATE ghost_steps SET seal=seal+1 WHERE team_code=? AND k=?", (team_code, k))
        conn.execute("UPDATE ghost_teams SET wrong_streak=0 WHERE team_code=?", (team_code,))
        nxt = "It locks the next word." if seal == 0 else "It opens the riddle's inner lock."
        return {"result": "seal", "message": f"Seal {seal + 1} broken: {want}. {nxt}", "points": 0}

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
        row = conn.execute("SELECT * FROM ghost_steps WHERE team_code=? AND k=?", (team_code, gt["step"])).fetchone()
        if not gt["at_ghost"] and row["seal"] < N_SEALS - 1:
            # Same answer for every code, so it says nothing about the sticker.
            return {"result": "sealed", "message": "The riddle is still sealed. Break its seals before you send a code. "
                    "No penalty.", "points": 0}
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
            k = gt["step"]
            pts = max(PLACE_MIN, PLACE_POINTS - sum(sum(HINT_COST[i][:row[f"h{i}"]]) for i in range(N_SEALS)))
            if place["kind"] == "ghost" and gt["at_ghost"]:
                return {"result": "repeat", "message": "You are already in the Ghost Room. No penalty.", "points": 0}
            conn.execute("UPDATE ghost_steps SET points=?, found_at=? WHERE team_code=? AND k=?",
                         (pts, _now().isoformat(), team_code, k))
            if place["kind"] == "ghost":
                conn.execute("UPDATE ghost_teams SET at_ghost=1, wrong_streak=0 WHERE team_code=?", (team_code,))
                _log(conn, team_code, sticker, "ghost")
                return {"result": "ghost", "message": f"You found the Ghost Room. Now put its {N_WORDS} words in order.",
                        "points": pts}
            conn.execute("UPDATE ghost_teams SET step=step+1, wrong_streak=0 WHERE team_code=?", (team_code,))
            conn.execute("INSERT OR IGNORE INTO ghost_steps (team_code, k) VALUES (?, ?)", (team_code, k + 1))
            words = s["given"][k]
            _log(conn, team_code, sticker, f"found {k + 1}")
            nxt = ("Next riddle unlocked." if k + 1 < N_STEPS
                   else f"All {N_WORDS} words found. Now find the Ghost Room.")
            return {"result": "found", "message": f"Signal locked. New words: {', '.join(words)}. {nxt}",
                    "points": pts, "fragments": words}
        # Not the one this team needs.
        route_done = [places["beacons"][n - 1]["code"] for n in s["route"][:gt["step"]]]
        if place["code"] in route_done or (place["kind"] == "ghost" and gt["at_ghost"]):
            _log(conn, team_code, sticker, "repeat")
            return {"result": "repeat", "message": "You already took this signal. No penalty.", "points": 0}
        if place["kind"] == "ghost":
            _log(conn, team_code, sticker, "ghost-early")
            return {"result": "weak", "message": f"The Ghost Room is silent. Find all {N_STEPS} beacons first "
                    f"({gt['step']}/{N_STEPS}). No penalty.", "points": 0}
        penalty = DECOY_PENALTY if place["kind"] == "decoy" else WRONG_SCAN_PENALTY
        jam = _strike(conn, gt, penalty)
        _log(conn, team_code, sticker, "decoy" if place["kind"] == "decoy" else "wrong")
        if place["kind"] == "decoy":
            msg = f"STATIC! That sticker is a decoy. −{DECOY_PENALTY} gold coins."
            result = "decoy"
        else:
            msg = f"Signal too weak. A real beacon, but not your next one. −{WRONG_SCAN_PENALTY} gold coins."
            result = "weak"
        if jam:
            msg += f" Three misses in a row: signal jammed for {JAM_SECONDS} seconds."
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
            msg = f"Garbled. That is not the ghost's message. −{FINAL_WRONG} gold coins."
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

    @router.post("/api/ghost/seal")
    def seal(req: SealReq, team=Depends(current_team)) -> dict:
        with closing(db()) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if _get(conn, team.code) is None:
                raise HTTPException(409, "Start Round 8 first")
            r = _do_seal(conn, team.code, req.word)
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
                row = conn.execute("SELECT * FROM ghost_steps WHERE team_code=? AND k=?", (team.code, k)).fetchone()
                col = f"h{row['seal']}"
                if row[col] >= len(HINT_COST[row["seal"]]):
                    raise HTTPException(409, "No hints left for this seal")
                conn.execute(f"UPDATE ghost_steps SET hints=hints+1, {col}={col}+1 WHERE team_code=? AND k=?",
                             (team.code, k))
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
                conn.execute("UPDATE ghost_steps SET seal=? WHERE team_code=? AND k=?",
                             (N_SEALS - 1, team.code, gt["step"]))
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
                seal = conn.execute("SELECT seal FROM ghost_steps WHERE team_code=? AND k=?",
                                    (r["code"], r["step"])).fetchone()
                teams.append({
                    "code": r["code"], "team_name": r["name"], "set": r["set_no"], "phase": _phase(r),
                    "step": r["step"], "seal": seal["seal"] + 1 if seal else 1, "score": _score(conn, r), "penalties": r["penalties"], "hints": hints,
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
            stops = [places["beacons"][b - 1] for b in s["route"]] + [places["ghost"]]
            sets.append({"set": n, "message": " ".join(s["words"]), "route": [
                {"k": k + 1, "place": p["name"], "code": p["code"],
                 "seals": f"{s['seals'][k]['light']} → {s['seals'][k]['word']}",
                 "words": " ".join(s["given"][k]) if k < N_STEPS else ""} for k, p in enumerate(stops)]})
        stickers = [{"id": p["id"], "kind": p["kind"], "name": p["name"], "spot": p.get("spot", ""), "code": p["code"]}
                    for p in [*places["beacons"], *places["decoys"], places["ghost"]]]
        return {"sets": sets, "stickers": stickers}

    @router.get("/api/admin/ghost/stickers", response_class=HTMLResponse, dependencies=[Depends(require_admin)])
    def stickers(base: str, size_mm: int = 30, show_code: int = 0) -> str:
        return sticker_sheet(load_places(), base, size_mm, bool(show_code))

    @router.get("/api/admin/ghost/stickers.pdf", dependencies=[Depends(require_admin)])
    def stickers_pdf(base: str, size_mm: int = 30, show_code: int = 0) -> Response:
        pdf = sticker_pdf(load_places(), base, size_mm, bool(show_code))
        return Response(pdf, media_type="application/pdf",
                        headers={"Content-Disposition": 'attachment; filename="ghost-signal-stickers.pdf"'})

    @router.get("/api/admin/ghost/place-stickers.pdf", dependencies=[Depends(require_admin)])
    def place_stickers_pdf(base: str) -> Response:
        return Response(place_sticker_pdf(load_places(), base), media_type="application/pdf",
                        headers={"Content-Disposition": 'attachment; filename="round8-qr-and-place.pdf"'})

    @router.get("/api/admin/ghost/qr-list.pdf", dependencies=[Depends(require_admin)])
    def qr_list(base: str) -> Response:
        return Response(qr_list_pdf(load_places(), base), media_type="application/pdf",
                        headers={"Content-Disposition": 'attachment; filename="round8-qr-list.pdf"'})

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
    """(team, places reached) for the TV, out of N_PLACES. The last one counts once the message is solved."""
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
    have = {r[1] for r in conn.execute("PRAGMA table_info(ghost_steps)")}
    for col in ("seal", "h0", "h1", "h2"):       # seals opened, hints bought on each seal
        if col not in have:
            conn.execute(f"ALTER TABLE ghost_steps ADD COLUMN {col} INTEGER NOT NULL DEFAULT 0")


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
<small>Stick each code at its place. Tick when done. Then scan every sticker once: the phone must show the code in this list.</small>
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


def _qr_base(base: str) -> str:
    base = base.strip().rstrip("/")
    if not re.match(r"^https?://[A-Za-z0-9.\-:]+$", base):
        raise HTTPException(422, "Base address must look like https://name.trycloudflare.com")
    return base


def sticker_pdf(places: dict, base: str, size_mm: int = 30, show_code: bool = False) -> bytes:
    """A4 PDF: page 1 = every sticker at true size with cut lines, page 2 = placement list."""
    base = _qr_base(base)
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
    p2.text(10, 19.5, "Stick each code at its place and tick the box. Then scan every sticker once: "
                      "the phone must show the code in this list.", 8)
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


# Letter widths (1/1000 of the font size) for characters 32..126.
_WIDTHS = {
    "F1": [
        278, 278, 355, 556, 556, 889, 667, 191, 333, 333, 389, 584, 278, 333, 278, 278, 556, 556, 556, 556, 556, 556, 556, 556,
        556, 556, 278, 278, 584, 584, 584, 556, 1015, 667, 667, 722, 722, 667, 611, 778, 722, 278, 500, 667, 556, 833, 722, 778,
        667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 278, 278, 278, 469, 556, 333, 556, 556, 500, 556, 556, 278, 556,
        556, 222, 222, 500, 222, 833, 556, 556, 556, 556, 333, 500, 278, 556, 500, 722, 500, 500, 500, 334, 260, 334, 584],
    "F2": [
        278, 333, 474, 556, 556, 889, 722, 238, 333, 333, 389, 584, 278, 333, 278, 278, 556, 556, 556, 556, 556, 556, 556, 556,
        556, 556, 333, 333, 584, 584, 584, 611, 975, 722, 722, 722, 722, 667, 611, 778, 722, 278, 556, 722, 611, 833, 722, 778,
        667, 778, 722, 667, 611, 722, 667, 944, 667, 667, 611, 333, 278, 333, 584, 556, 333, 556, 611, 556, 611, 556, 333, 611,
        611, 278, 278, 556, 278, 889, 611, 611, 611, 611, 389, 556, 333, 611, 556, 778, 556, 556, 500, 389, 280, 389, 584],
}


def _width(t: str, size: float, font: str) -> float:
    """Width in mm."""
    w = _WIDTHS[font]
    return sum(w[ord(ch) - 32] if 32 <= ord(ch) < 127 else 600 for ch in t) * size / 1000 / _MM


def _wrap(t: str, room: float, size: float, font: str = "F1") -> list[str]:
    lines = [""]
    for word in t.split():
        longer = f"{lines[-1]} {word}".strip()
        if lines[-1] and _width(longer, size, font) > room:
            lines.append(word)
        else:
            lines[-1] = longer
    return lines


def place_sticker_pdf(places: dict, base: str) -> bytes:
    """One A4 page to cut out: each 3 cm QR with the name of its place under it, nothing else.
    Decoys are not marked."""
    base = _qr_base(base)
    pg = _Page()
    pg.text(10, 12, "Round 8 stickers", 12, "F2")
    pg.text(10, 17, f"QR address: {base}     Print at 100% / Actual size. Cut along the dashed lines.", 8)
    size, w, h, gap = 30.0, 36.0, 46.0, 2.0
    for i, pl in enumerate([*places["beacons"], *places["decoys"], places["ghost"]]):
        r, c = divmod(i, 5)
        x, y = 11 + c * (w + gap), 22 + r * (h + gap)
        pg.rect(x, y, w, h, dash=True)
        pg.qr(x + 3, y + 2, size, f"{base.upper()}/G/{pl['code']}")
        for k, ln in enumerate(_wrap(pl["name"], w - 3, 8.5, "F2")):
            pg.text(x + (w - _width(ln, 8.5, "F2")) / 2, y + 36 + k * 3.8, ln, 8.5, "F2")
    pg.line(11, 270, 61, 270)
    pg.line(11, 268.5, 11, 271.5)
    pg.line(61, 268.5, 61, 271.5)
    pg.text(64, 271.2, "Print check: this bar must measure exactly 5 cm.", 8)
    return _pdf([pg])


def qr_list_pdf(places: dict, base: str) -> bytes:
    """Organisers' list: every QR with its code, place, exact spot, riddle and the sets that use it."""
    base = _qr_base(base)
    nth = ("1st", "2nd", "3rd")
    rows = [*places["beacons"], places["ghost"], *places["decoys"]]
    per, row_h, pages = 6, 43.0, []
    total = -(-len(rows) // per)
    for i, pl in enumerate(rows):
        if i % per == 0:
            pg = _Page()
            pages.append(pg)
            pg.text(12, 13, "Round 8: QR codes and details", 14, "F2")
            pg.text(12, 18, f"Organisers only: this list has the answers.   QR address: {base}", 8.5)
            pg.text(181, 13, f"Page {len(pages)} of {total}", 8.5)
        top = 21 + (i % per) * row_h
        pg.line(12, top, 198, top, 0.3)
        pg.qr(13, top + 3, 30, f"{base.upper()}/G/{pl['code']}")
        pg.text(21.5, top + 38.5, pl["code"], 13, "F3", 1)
        if pl["kind"] == "beacon":
            kind = f"PLACE {pl['n']}"
            used = ", ".join(f"Set {n} ({nth[s['route'].index(pl['n'])]} place)"
                             for n, s in SETS.items() if pl["n"] in s["route"])
        elif pl["kind"] == "ghost":
            kind, used = "GHOST ROOM", f"Every set, as the last place ({N_PLACES}th)."
        else:
            kind, used = f"DECOY {pl['id'][1:]}", f"No set. A team that sends this code loses {DECOY_PENALTY} gold coins."
        y = top + 7
        pg.text(50, y, pl["name"], 12, "F2")
        pg.text(198 - _width(kind, 8.5, "F2"), y, kind, 8.5, "F2")
        y += 6
        for label, value in (("Stick it", pl.get("spot") or "Your choice, no exact spot is set: ____________________"),
                             ("Riddle", pl.get("riddle") or "None"), ("Used by", used),
                             ("Opens", f"{base}/G/{pl['code']}")):
            pg.text(50, y, label, 9, "F2")
            for ln in _wrap(value, 131, 9.5):
                pg.text(67, y, ln, 9.5)
                y += 4.4
            y += 1.6
    return _pdf(pages)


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
<label class=dim><input type=checkbox id=showcode> print the code under each QR</label>
<button onclick="stickers()">Open sticker sheet</button><button class=go onclick="pdf()">Download PDF</button></div>
<p class=dim style="margin-top:6px">Use the public tunnel address (https://….trycloudflare.com). It is filled in from the address you opened this console with.</p>

<h2>Teams</h2>
<table><thead><tr><th>Team</th><th>Route</th><th>Progress</th><th>Heading to</th><th>Gold</th><th>Penalties</th><th>Hints</th><th>Last scan</th><th></th></tr></thead><tbody id=rows></tbody></table>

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
  if(t.phase==='ghost')return '3 of 3 beacons · Ghost Room, seal '+t.seal+' of 3';
  return 'beacon '+(t.step+1)+' of 3, seal '+t.seal+' of 3'}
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
      s.route.map(r=>r.k+'. '+esc(r.place)+' <span class=mono>'+r.code+'</span> ('+r.seals+(r.words?' · gives '+r.words:'')+')').join('<br>')+'</p>').join('')+
      '<p><b style="color:#ede6d6">Stickers</b><br>'+k.stickers.map(s=>'<span class=mono>'+s.code+'</span> '+s.id+' '+esc(s.name)).join('<br>')+'</p>';
  }catch(e){$('keybox').textContent=e.message}
}
function esc(s){return String(s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c]))}
load();loadKey();setInterval(load,4000);
</script>"""
