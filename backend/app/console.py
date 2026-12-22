"""In-app organiser console: answer keys for every round, one set at a time.

Each answer key is a list of items: {"label", "answer", "detail"}. The
teams table for a round is built in main.py (it needs the round list and the
inner-progress counter that live there).
"""
from __future__ import annotations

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


def _whisper(n: int) -> list[dict]:
    s = whisper._sets()[n]
    return [_item(f"Clue {c['k']}  ·  Morse", c["answer"].upper(), f"Theme: {s['theme']}") for c in s["clues"]]


def _spot(n: int) -> list[dict]:
    s = spot._sets()[n]
    p1 = s["plate1"]
    letters = [d for d in p1["diffs"] if d.get("letter")]
    letters.sort(key=lambda d: d["slot"])
    diffs = ", ".join(f"{d['letter']}={d['obj']}" for d in letters)
    decoys = ", ".join(d["obj"] for d in p1["diffs"] if not d.get("letter"))
    return [
        _item("Plate 1  ·  Spot the differences", p1["word"], f"Letter spots: {diffs}. Decoys: {decoys}."),
        _item("Plate 2  ·  Hidden Vigenere", s["plate2"]["answer"],
              f"Cipher {s['plate2']['cipher']}, key = {p1['word']}"),
        _item("Plate 3  ·  Triangle count", s["plate3"]["code"], "Colour order: " + ", ".join(s["plate3"]["order"])),
    ]


def _vault(n: int) -> list[dict]:
    out = []
    for k, st in vault.SETS[n]["steps"].items():
        ans, detail = st["answer"], st.get("text", "")
        if st["kind"] == "cipher":
            detail = f"Shown: {st['cipher']}"
        elif st["kind"] == "symbols":
            ans = " ".join(st["symbols"][int(i)] for i in st["answer"].split(","))
            detail = "Tap in this order. " + st["text"]
        out.append(_item(st["title"], ans, detail))
    return out


def _maze(n: int) -> list[dict]:
    out = []
    for k, lv in maze.SETS[n].items():
        path = maze.solve(lv, *lv["start"], 0, False) or []
        key = f", key at row {lv['key'][0] + 1} col {lv['key'][1] + 1}" if lv["key"] else ""
        out.append(_item(f"Maze {k}  ·  {lv['size']}x{lv['size']}", f"par {lv['par']} moves",
                         f"Shortest route{key}: " + " ".join(path)))
    return out


def _rapid(n: int) -> list[dict]:
    out = []
    for q in rapid.SETS[n]:
        ans = q["answer"]
        if q["type"] == "odd":
            chars = q["data"].get("chars") or []
            pos = int(ans)
            ans = f"tile {pos + 1}" + (f" ({chars[pos]})" if pos < len(chars) else "")
        shown = f"  ·  shown: {q['show']}" if q.get("show") else ""
        out.append(_item(f"Q{q['idx'] + 1}  ·  {q['title']}", ans, q["prompt"] + shown))
    return out


def _shadow(n: int) -> list[dict]:
    return [_item(f"Q{q['idx'] + 1}  ·  Tier {q['tier']}  ·  {q['title']}", q["answer"], q["prompt"])
            for q in shadow.SETS[n]]


def _ghost(n: int) -> list[dict]:
    places = ghost.load_places()
    s = ghost.SETS[n]
    out = []
    for k, b in enumerate(s["route"]):
        p = places["beacons"][b - 1]
        out.append(_item(f"Beacon {k + 1}  ·  {s['ciphers'][k]}", f"{p['name']}  ({p['code']})",
                         f"Fragment word: {s['words'][s['order'][k]]}. Riddle: {p['riddle']} Spot: {p.get('spot', '')}"))
    g = places["ghost"]
    out.append(_item("Final  ·  Ghost Room", " ".join(s["words"]), f"Go to {g['name']} ({g['code']})"))
    return out


KEYS = {1: _whisper, 2: _spot, 3: _vault, 4: _maze, 5: _rapid, 6: _shadow, 8: _ghost, 9: keys.answer_key, 10: guardian.answer_key}


def answer_key(rnd: int, set_no: int) -> list[dict]:
    if rnd == 7:
        return []  # Black Market jobs are random: live answers come with the teams table
    if rnd not in KEYS:
        raise HTTPException(404, "No such round")
    if not 1 <= set_no <= sets_total(rnd):
        raise HTTPException(404, "No such set")
    return KEYS[rnd](set_no)
