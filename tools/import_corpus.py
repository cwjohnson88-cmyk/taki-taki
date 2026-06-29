#!/usr/bin/env python3
"""Import bulk English<->target sentence pairs from OPUS-Tatoeba (CC-BY 2.0).

Usage:  python tools/import_corpus.py th
Downloads the OPUS-Tatoeba moses pair (en-<code>), keeps clean short traveler-useful
pairs, de-dupes against the curated phrasebook, and writes them to
data/lang_packs/<code>/corpus.csv as status=draft (no pronunciation — corpora don't
carry it; review/video-harvest adds pronunciation later).

License note: OPUS-Tatoeba is CC-BY 2.0 — attribute Tatoeba/OPUS where shipped.
See docs/language-pack-spec.md.
"""
import csv
import io
import os
import sys
import urllib.request
import zipfile

OPUS_VER = "v2023-04-12"
MAX_PAIRS = 1500          # cap so the pack stays lean
MIN_EN, MAX_EN = 2, 70    # english length window (chars) — short, useful lines


def _opus_url(code):
    pair = "-".join(sorted(["en", code.split("-")[0]]))  # OPUS orders alphabetically
    return pair, f"https://object.pouta.csc.fi/OPUS-Tatoeba/{OPUS_VER}/moses/{pair}.txt.zip"


def _has_thai_or_target(s):
    # Accept lines that contain non-Latin script OR any letters (covers all targets).
    return any(ord(c) > 0x0250 for c in s) or any(c.isalpha() for c in s)


def build(code):
    base = os.path.join("data", "lang_packs", code)
    if not os.path.isdir(base):
        sys.exit(f"No pack folder: {base}")
    pair, url = _opus_url(code)
    print(f"Downloading {url}")
    data = urllib.request.urlopen(url, timeout=120).read()
    zf = zipfile.ZipFile(io.BytesIO(data))
    names = zf.namelist()
    en_name = next(n for n in names if n.endswith(".en"))
    tg_name = next(n for n in names if n.endswith("." + code.split("-")[0]))
    en_lines = zf.read(en_name).decode("utf-8").splitlines()
    tg_lines = zf.read(tg_name).decode("utf-8").splitlines()
    print(f"  {pair}: {len(en_lines)} aligned lines")

    # Skip pairs already in the curated phrasebook (avoid dupes).
    existing = set()
    pf = os.path.join(base, "phrases.csv")
    if os.path.exists(pf):
        with open(pf, encoding="utf-8-sig", newline="") as f:
            for r in csv.DictReader(f):
                existing.add((r.get("en", "").strip().lower(), r.get("target", "").strip()))

    seen = set()
    rows = []
    for en, tg in zip(en_lines, tg_lines):
        en, tg = en.strip(), tg.strip()
        if not en or not tg:
            continue
        if not (MIN_EN <= len(en) <= MAX_EN):
            continue
        if not _has_thai_or_target(tg):
            continue
        key = (en.lower(), tg)
        if key in seen or key in existing:
            continue
        seen.add(key)
        rows.append((en, tg))
        if len(rows) >= MAX_PAIRS:
            break

    out = os.path.join(base, "corpus.csv")
    with open(out, "w", encoding="utf-8", newline="") as f:
        w = csv.writer(f)
        w.writerow(["category", "en", "target", "pronunciation",
                    "gender", "formality", "status", "survival", "source"])
        for en, tg in rows:
            w.writerow(["corpus", en, tg, "", "n", "neutral", "draft", "0",
                        "opus-tatoeba"])
    print(f"Wrote {out}: {len(rows)} pairs (status=draft, no pronunciation)")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit("Usage: python tools/import_corpus.py <code>")
    build(sys.argv[1])
