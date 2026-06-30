#!/usr/bin/env python3
"""Compile a language pack's authoring CSVs into one <code>.pack.json the app loads.

Usage:  python tools/build_lang_pack.py th
Reads:  data/lang_packs/<code>/{meta.json, phrases.csv, numbers.csv, alphabet.csv,
        vocab.csv, culture.csv, pronunciation.csv}
Writes: data/lang_packs/<code>/<code>.pack.json

Only phrases with status=verified ship (same rule as the existing phrasebook).
CSV is UTF-8; headers are the first row. Missing files are skipped (a pack can grow).
See docs/language-pack-spec.md.
"""
import csv
import json
import os
import sys


def _rows(path):
    if not os.path.exists(path):
        return []
    with open(path, encoding="utf-8-sig", newline="") as f:
        return [
            {k.strip(): (v or "").strip()
             for k, v in row.items() if k is not None}  # ignore stray extra cols
            for row in csv.DictReader(f)
        ]


def build(code):
    base = os.path.join("data", "lang_packs", code)
    if not os.path.isdir(base):
        sys.exit(f"No pack folder: {base}")

    meta_path = os.path.join(base, "meta.json")
    meta = json.load(open(meta_path, encoding="utf-8")) if os.path.exists(meta_path) else {}

    # Carry ALL phrases with their status + register so the content is preserved
    # and reviewable. The app prefers status=verified for live translation; drafts
    # are available for browsing/Learn (flag them "needs review" in the UI).
    phrases = []
    survival = []
    phrase_rows = _rows(os.path.join(base, "phrases.csv")) + \
        _rows(os.path.join(base, "corpus.csv"))  # curated + bulk corpus
    for r in phrase_rows:
        entry = {
            "cat": r.get("category", ""),
            "en": r["en"],
            "t": r["target"],
            "pron": r.get("pronunciation", ""),
            "reg": r.get("formality", ""),
            "st": r.get("status", "draft"),
        }
        if r.get("gender"):
            entry["g"] = r["gender"]
        phrases.append(entry)
        if r.get("survival", "") in ("1", "true", "yes"):
            survival.append(entry)

    numbers = [
        {"v": int(r["value"]), "w": r["word"], "pron": r.get("pronunciation", ""),
         **({"note": r["note"]} if r.get("note") else {})}
        for r in _rows(os.path.join(base, "numbers.csv"))
    ]
    alphabet = [
        {"c": r["glyph"], "name": r.get("name", ""), "pron": r.get("pronunciation", ""),
         "snd": r.get("sound", ""),
         "ex": {"w": r.get("example_word", ""), "m": r.get("example_meaning", "")}}
        for r in _rows(os.path.join(base, "alphabet.csv"))
    ]
    vocab = [
        {"deck": r["deck"], "en": r["en"], "t": r["target"],
         "pron": r.get("pronunciation", ""), "ex": r.get("example", "")}
        for r in _rows(os.path.join(base, "vocab.csv"))
    ]
    culture = [
        {"topic": r["topic"], "tip": r["tip"]}
        for r in _rows(os.path.join(base, "culture.csv"))
    ]
    pronunciation = [
        {"sound": r["sound"], "desc": r.get("description", ""),
         "ex": r.get("example_word", ""), "exPron": r.get("example_pron", "")}
        for r in _rows(os.path.join(base, "pronunciation.csv"))
    ]
    classifiers = [
        {"c": r["classifier"], "pron": r.get("pronunciation", ""),
         "use": r.get("used_for", ""), "ex": r.get("example", ""),
         "exEn": r.get("example_en", "")}
        for r in _rows(os.path.join(base, "classifiers.csv"))
    ]
    grammar = [
        {"topic": r["topic"], "detail": r.get("detail", ""),
         "ex": r.get("example", ""), "exPron": r.get("example_pron", "")}
        for r in _rows(os.path.join(base, "grammar.csv"))
    ]
    expressions = [
        {"en": r["en"], "t": r["target"], "pron": r.get("pronunciation", ""),
         "st": r.get("status", "draft")}
        for r in _rows(os.path.join(base, "expressions.csv"))
    ]
    questions = [
        {"en": r["en"], "t": r["target"], "pron": r.get("pronunciation", ""),
         "st": r.get("status", "draft")}
        for r in _rows(os.path.join(base, "questions.csv"))
    ]

    pack = {
        "code": code,
        "name": meta.get("name", code),
        "nativeName": meta.get("nativeName", code),
        "script": meta.get("script", ""),
        "mtCode": meta.get("mtCode", code.split("-")[0]),
        "version": meta.get("version", 1),
        "pronLabel": meta.get("pronLabel", "Pronunciation"),
        "grammarLabel": meta.get("grammarLabel", "Grammar"),
        "audio": meta.get("audio", True),  # False = no bundled/TTS audio (e.g. Khmer)
        "needsReview": meta.get("needsReview", False),
        "asr": meta.get("asr", {}),
        "phrasebook": phrases,
        "survival": survival,
        "numbers": numbers,
        "alphabet": alphabet,
        "vocab": vocab,
        "culture": culture,
        "pronunciation": pronunciation,
        "classifiers": classifiers,
        "grammar": grammar,
        "expressions": expressions,
        "questions": questions,
    }

    out = os.path.join(base, f"{code}.pack.json")
    with open(out, "w", encoding="utf-8") as f:
        json.dump(pack, f, ensure_ascii=False, indent=2)
    counts = {k: len(v) for k, v in pack.items() if isinstance(v, list)}
    print(f"Built {out}")
    print("  " + ", ".join(f"{k}={n}" for k, n in counts.items()))

    # Mirror to the master disk (2TB E:) when present: the built pack + a copy of
    # the authoring sources, so we have an authoritative reference/backup off the PC.
    master_root = os.environ.get("KALAM_PACK_MASTER", r"E:\Language Packs")
    if os.path.isdir(master_root):
        import shutil
        dst = os.path.join(master_root, code)
        os.makedirs(dst, exist_ok=True)
        for name in os.listdir(base):
            if name.endswith(".csv") or name in ("meta.json", f"{code}.pack.json"):
                shutil.copy2(os.path.join(base, name), os.path.join(dst, name))
        print(f"Mirrored master -> {dst}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: python tools/build_lang_pack.py <code>")
    build(sys.argv[1])
