"""Whisper Chain (Round 1) content + audio builder - MORSE ONLY.

Defines the 10 unique clue sets (5 Morse words each), renders every clue to
mp3 and writes sets.json (answers + hints, SERVER-SIDE ONLY). Then copies both
into the backend's data folder so the API can serve them.

Run:  python whisper_chain/build_whisper.py
Needs: ffmpeg on PATH, Python 3. (No speech voices needed any more.)
"""
from __future__ import annotations

import json
import math
import shutil
import struct
import subprocess
import sys
import wave
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT = HERE / "out"
TMP = HERE / "tmp"
# Backend lives in WSL; reach it through the Windows share.
BACKEND_DATA = Path(r"\\wsl.localhost\Ubuntu-22.04\home\satya\treasure-hunt-2026\backend\data\whisper")

SR = 22050

# 10 sets x 5 words. Every word is unique across ALL sets, so no two teams can
# ever share an answer. Words are 4-7 letters so the Morse stays listenable.
SETS = [
    ("Ocean",    ["anchor", "lagoon", "harbor", "coral", "current"]),
    ("Forest",   ["willow", "timber", "acorn", "canopy", "maple"]),
    ("Space",    ["comet", "orbit", "galaxy", "nebula", "rocket"]),
    ("Desert",   ["mirage", "cactus", "oasis", "canyon", "dune"]),
    ("Mountain", ["summit", "glacier", "ridge", "boulder", "valley"]),
    ("City",     ["subway", "tower", "bridge", "lantern", "plaza"]),
    ("Kitchen",  ["pepper", "butter", "ginger", "muffin", "garlic"]),
    ("Music",    ["guitar", "melody", "rhythm", "violin", "piano"]),
    ("Sports",   ["stadium", "cricket", "tennis", "hockey", "soccer"]),
    ("Jungle",   ["parrot", "jaguar", "bamboo", "python", "monkey"]),
]

# Gets faster as the chain goes on: unit = length of one dot, in seconds.
UNITS = [0.16, 0.14, 0.12, 0.105, 0.09]
# Each set beeps at its own pitch so sets sound different from each other.
PITCHES = [520, 560, 600, 640, 680, 720, 760, 540, 620, 700]

HINT1 = ("Short beeps are dots, long beeps are dashes. A longer gap separates letters. "
         "Try the 0.5x speed button.")

MORSE = {
    "a": ".-", "b": "-...", "c": "-.-.", "d": "-..", "e": ".", "f": "..-.", "g": "--.",
    "h": "....", "i": "..", "j": ".---", "k": "-.-", "l": ".-..", "m": "--", "n": "-.",
    "o": "---", "p": ".--.", "q": "--.-", "r": ".-.", "s": "...", "t": "-", "u": "..-",
    "v": "...-", "w": ".--", "x": "-..-", "y": "-.--", "z": "--..",
}
LOUD = "loudnorm=I=-16:TP=-1.5:LRA=11"


# ------------------------------------------------------------ synthesis
def _write_wav(path: Path, samples: list[float]) -> None:
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s)) * 32000)) for s in samples))


def _tone(freq: float, dur: float, vol: float = 0.45) -> list[float]:
    n = int(SR * dur)
    fade = int(SR * 0.006)
    return [
        math.sin(2 * math.pi * freq * i / SR) * vol * min(1.0, i / fade, (n - 1 - i) / fade)
        for i in range(n)
    ]


def _silence(dur: float) -> list[float]:
    return [0.0] * int(SR * dur)


def synth_morse(word: str, unit: float, pitch: float, path: Path) -> None:
    s: list[float] = _silence(0.4)
    for _ in range(2):                         # the word is sent twice
        for li, ch in enumerate(word):
            code = MORSE[ch]
            for si, sym in enumerate(code):
                s += _tone(pitch, unit if sym == "." else unit * 3)
                if si < len(code) - 1:
                    s += _silence(unit)        # gap inside a letter
            if li < len(word) - 1:
                s += _silence(unit * 4)        # gap between letters
        s += _silence(1.8)                     # gap between the two sends
    _write_wav(path, s)


def run(cmd: list[str]) -> None:
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        sys.exit(f"command failed: {' '.join(cmd)}\n{r.stderr[-1500:]}")


def to_mp3(src: Path, dst: Path) -> None:
    run(["ffmpeg", "-y", "-v", "error", "-i", str(src), "-ac", "1", "-ar", str(SR), "-af", LOUD,
         "-codec:a", "libmp3lame", "-b:a", "56k", str(dst)])


# ------------------------------------------------------------ build
def main() -> None:
    all_words = [w for _, ws in SETS for w in ws]
    assert len(SETS) == 10 and all(len(ws) == 5 for _, ws in SETS)
    assert len(set(all_words)) == len(all_words) == 50, "words must be unique"
    assert all(w.isalpha() and w.islower() and 4 <= len(w) <= 7 for w in all_words)

    OUT.mkdir(exist_ok=True)
    TMP.mkdir(exist_ok=True)
    for f in OUT.glob("*"):
        f.unlink()

    sets_json = []
    for si, (theme, words) in enumerate(SETS, start=1):
        clues = []
        for k, word in enumerate(words, start=1):
            wav = TMP / f"s{si:02d}_c{k}.wav"
            synth_morse(word, UNITS[k - 1], PITCHES[si - 1], wav)
            to_mp3(wav, OUT / f"s{si:02d}_c{k}.mp3")
            clues.append({
                "k": k, "type": "morse", "answer": word, "hint1": HINT1,
                "hint2": f"{len(word)} letters, starting with {word[0].upper()}.",
            })
        sets_json.append({"set": si, "theme": theme, "clues": clues})

    (OUT / "sets.json").write_text(json.dumps({"sets": sets_json}, indent=2), encoding="utf-8")

    BACKEND_DATA.mkdir(parents=True, exist_ok=True)
    for f in BACKEND_DATA.glob("*"):
        f.unlink()
    for f in OUT.iterdir():
        shutil.copy2(f, BACKEND_DATA / f.name)
    shutil.rmtree(TMP, ignore_errors=True)
    print(f"Built {len(sets_json)} sets, {sum(len(s['clues']) for s in sets_json)} Morse clips -> {BACKEND_DATA}")
    for s in sets_json:
        print(f"  set {s['set']:02d} {s['theme']:<9}", " > ".join(c["answer"] for c in s["clues"]))


if __name__ == "__main__":
    main()
