"""In-app organiser console: answer keys for every round, one set at a time.

Each answer key is a list of items: {"label", "answer", "detail"}. The
teams table for a round is built in main.py (it needs the round list and the
inner-progress counter that live there).
"""
from __future__ import annotations

import json
from functools import lru_cache

from fastapi import HTTPException

from . import ghost, guardian, keys, maze, rapid, shadow, spot, vault, whisper

# Round -> (table holding each team's set, how many sets, reset URL slug)
SET_TABLES = {
    1: "whisper_teams", 2: "spot_teams", 3: "vault_teams", 4: "maze_teams",
    5: "rapid_teams", 6: "shadow_teams", 8: "ghost_teams", 9: "keys_teams", 10: "guard_teams",
}
SLUGS = {1: "whisper", 2: "spot", 3: "vault", 4: "maze", 5: "rapid", 6: "shadow", 7: "market", 8: "ghost", 9: "keys", 10: "guard"}


def sets_total(rnd: int) -> int:
    try:
        return {
            1: lambda: len(whisper._sets()), 2: lambda: len(spot._sets()), 3: lambda: len(vault.SETS),
            4: lambda: len(maze.SETS), 5: lambda: len(rapid.SETS), 6: lambda: len(shadow.SETS),
            7: lambda: 0, 8: lambda: len(ghost.SETS), 9: lambda: len(keys.SETS), 10: lambda: len(guardian.SETS),
        }[rnd]()
    except HTTPException:
        return 0


def _item(label: str, answer, detail: str = "") -> dict:
    return {"label": label, "answer": str(answer), "detail": detail}


def _morse(word: str) -> str:
    return "   ".join(ghost.MORSE.get(c, "") for c in word.upper())


def _whisper(n: int) -> list[dict]:
    s = whisper._sets()[n]
    return [_item(f"Clue {c['k']}  ·  Morse", c["answer"].upper(), f"They hear: {_morse(c['answer'])}")
            for c in s["clues"]]


def _spot(n: int) -> list[dict]:
    s = spot._sets()[n]
    p1, p3 = s["plate1"], s["plate3"]
    letters = [d for d in p1["diffs"] if d.get("letter")]
    letters.sort(key=lambda d: d["slot"])
    diffs = ", ".join(f"{d['letter']} on the {d['obj']}" for d in letters)
    decoys = ", ".join(d["obj"] for d in p1["diffs"] if not d.get("letter"))
    counts = ", ".join(f"{colour} {num}" for colour, num in zip(p3["order"], str(p3["code"])))
    return [
        _item("Plate 1  ·  Spot the differences", p1["word"],
              f"Changed things, left to right: {diffs}. No letter on: {decoys}."),
        _item("Plate 2  ·  Hidden message", s["plate2"]["answer"],
              f"They see {s['plate2']['cipher']}. Unlock it (Vigenere) with their Plate 1 word, {p1['word']}."),
        _item("Plate 3  ·  Count triangles", p3["code"], f"Triangles of each colour, in order: {counts}."),
    ]


def _vault(n: int) -> list[dict]:
    steps = vault.SETS[n]["steps"]
    ladder = {k: st["answer"] for k, st in steps.items() if st["kind"] == "cipher"}
    back = {k: (ord(steps[k]["cipher"][0]) - ord(ladder[k][0])) % 26 for k in (1, 5)}
    how = {
        1: f"Move every letter back {back[1]} places.",
        2: "Mirror the alphabet: A is Z, B is Y, C is X.",
        3: f"Vigenere. The key is their Rung 2 answer, {ladder[2]}.",
        4: "Write it as a zigzag over 3 rows, then read along the zigzag.",
        5: f"Move every letter back {back[5]} places ({ladder[4]} has {len(ladder[4])} letters).",
    }
    out = []
    for k, st in steps.items():
        ans, detail = st["answer"], st.get("text", "")
        if st["kind"] == "cipher":
            detail = f"They see {st['cipher']}. {how[k]}"
        elif st["kind"] == "digits":
            detail = "How many letters in Rungs 1 to 4: " + ", ".join(f"{ladder[r]} {len(ladder[r])}" for r in range(1, 5))
        elif st["kind"] == "word":
            detail = f"Riddle: {st['text']}"
        elif st["kind"] == "symbols":
            ans = " ".join(st["symbols"][int(i)] for i in st["answer"].split(","))
        elif st["kind"] == "master":
            digits = steps[6]["answer"]
            detail = f"First 3 letters of {steps[7]['answer']}, then {' + '.join(digits)} = {sum(map(int, digits))}."
        out.append(_item(st["title"], ans, detail))
    return out


ARROWS = {"N": "↑", "E": "→", "S": "↓", "W": "←"}


def route_text(path: list[str], per_line: int = 10) -> str:
    """Moves as arrows, ten to a line with their numbers, so they can be read out loud."""
    lines = []
    for i in range(0, len(path), per_line):
        part, words, j = path[i:i + per_line], [], 0
        while j < len(part):
            if part[j] == "WAIT":
                k = j
                while k < len(part) and part[k] == "WAIT":
                    k += 1
                words.append(f"wait×{k - j}" if k - j > 1 else "wait")
                j = k
            else:
                words.append(ARROWS[part[j]])
                j += 1
        lines.append(f"{i + 1}-{i + len(part)}:  " + "  ".join(words))
    return "\n".join(lines)


@lru_cache(maxsize=None)
def _maze_route(n: int, k: int) -> tuple[str, ...]:
    lv = maze.SETS[n][k]
    return tuple(maze.solve(lv, *lv["start"], 0, False) or ())


def _maze(n: int) -> list[dict]:
    out = []
    for k, lv in maze.SETS[n].items():
        key = f"Get the key first: row {lv['key'][0] + 1}, column {lv['key'][1] + 1}. " if lv["key"] else ""
        out.append(_item(f"Maze {k}  ·  {lv['size']} by {lv['size']}", f"{lv['par']} moves",
                         f"{key}Works only from the start square, before their first move:\n"
                         + route_text(list(_maze_route(n, k)))))
    return out


def maze_live(conn, code: str) -> dict | None:
    """The shortest way out from where this team stands right now."""
    mt = conn.execute("SELECT * FROM maze_teams WHERE team_code = ?", (code,)).fetchone()
    if mt is None or mt["finished_at"]:
        return None
    path = maze.solve(maze.SETS[mt["set_no"]][mt["level"]], mt["r"], mt["c"], mt["clock"], bool(mt["has_key"])) or []
    return _item(f"Maze {mt['level']}  ·  From where they stand now", f"{len(path)} moves left",
                 f"They are at row {mt['r'] + 1}, column {mt['c'] + 1}.\n" + route_text(path))


NTH = ("1st", "2nd", "3rd", "4th", "5th", "6th", "7th", "8th")


def rapid_how(q: dict) -> str:
    """What is on the team's screen for one quick question, in a few words."""
    data, kind = q.get("data") or {}, q["type"]
    if kind == "odd" and data.get("chars"):
        chars = data["chars"]
        return f"Tap the only {chars[int(q['answer'])]} among the {max(set(chars), key=chars.count)}s"
    if kind == "stroop":
        return f"The word says {data['word']}. The ink colour is what counts."
    if kind == "memory" and data.get("palette"):
        names = {v: k for k, v in data["palette"].items()}
        return q["prompt"] + " Flashed: " + ", ".join(names.get(c, "?") for c in data["flash"])
    if q.get("show"):
        return f"{q['show']}   ({q['prompt']})"
    return q["prompt"]


def rapid_answer(q: dict) -> str:
    data = q.get("data") or {}
    if q["type"] == "odd" and data.get("cols"):
        pos = int(q["answer"])
        return f"Row {pos // data['cols'] + 1}, column {pos % data['cols'] + 1}"
    return str(q["answer"])


def _rapid(n: int) -> list[dict]:
    return [_item(f"Q{q['idx'] + 1}  ·  {q['title']}", rapid_answer(q), rapid_how(q)) for q in rapid.SETS[n]]


def _shadow(n: int) -> list[dict]:
    return [_item(f"Q{q['idx'] + 1}  ·  {q['title']}",
                  f"Option {q['answer']}" if q["options"] else q["answer"], q["prompt"])
            for q in shadow.SETS[n]]


def _ghost(n: int) -> list[dict]:
    places = ghost.load_places()
    s = ghost.SETS[n]
    out = []
    stops = [places["beacons"][b - 1] for b in s["route"]] + [places["ghost"]]
    for k, p in enumerate(stops):
        x = s["seals"][k]
        light = ghost.light_seal(x["light_kind"], x["light"], n * 10 + k)["how"]
        word = ghost.word_seal(x["word_kind"], x["word"], x["light"])[2]
        how = ghost.riddle_seal(x["outer"], p["riddle"], x["word"])[2]
        gives = f"\nWords they win: {', '.join(s['given'][k])}" if k < ghost.N_STEPS else ""
        out.append(_item(f"Place {k + 1}  ·  {p['name']}", p["code"],
                         f"Sticker: {p.get('spot', '')}\nSeal 1: {x['light']}. {light}\nSeal 2: {x['word']}. {word}\n"
                         f"Seal 3, the riddle: {p['riddle']}\nTo read it: {how}{gives}"))
    out.append(_item("Final  ·  The ghost's message", " ".join(s["words"]),
                     "After the Ghost Room, tap the words on the laptop in this order."))
    return out


def _guard(n: int) -> list[dict]:
    out = []
    for k, w in enumerate(guardian.SETS[n]["words"]):
        clue = guardian.RIDDLES.get(w) or guardian.DESCR.get(w, "")
        out.append(_item(f"Guard {k + 1}  ·  {guardian.GUARDS[k]['name']}", w,
                         f"Trick: {guardian.HINTS[k]}\nClue you can give: {clue}"))
    return out


KEYS = {1: _whisper, 2: _spot, 3: _vault, 4: _maze, 5: _rapid, 6: _shadow, 8: _ghost, 9: keys.answer_key, 10: _guard}


def answer_key(rnd: int, set_no: int) -> list[dict]:
    if rnd == 7:
        return []  # Black Market jobs are random: live answers come with the teams table
    if rnd not in KEYS:
        raise HTTPException(404, "No such round")
    if not 1 <= set_no <= sets_total(rnd):
        raise HTTPException(404, "No such set")
    return KEYS[rnd](set_no)


def answer_book() -> list[dict]:
    """Every round's answers, every set, start to finish. A round whose files are missing says so."""
    out = []
    for rnd in SLUGS:
        sets, error = {}, None
        try:
            sets = {n: answer_key(rnd, n) for n in range(1, sets_total(rnd) + 1)}
        except HTTPException as e:
            error = str(e.detail)
        if not sets and rnd in SET_TABLES and not error:
            error = "The answers for this round are not installed on the server."
        out.append({"number": rnd, "sets": sets, "error": error})
    return out


def team_sets(conn) -> dict[tuple[int, str], int]:
    """(round, team) -> the set that team was given."""
    return {(rnd, r[0]): r[1] for rnd, table in SET_TABLES.items()
            for r in conn.execute(f"SELECT team_code, set_no FROM {table}")}


def live_job(row) -> dict | None:
    """Round 7: the job on a team's screen, as an answer item."""
    if not row or not row["job"] or row["finished_at"]:
        return None
    job = json.loads(row["job"])
    return _item(f"{job['tier'].capitalize()} job  ·  {job['title']}", rapid_answer(job), rapid_how(job))
