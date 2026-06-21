"""Compile the human-curated phrasebook CSV into the app-bundled JSON asset.

Source of truth: data/phrasebook/phrases.csv (edit in a spreadsheet or text
editor; scraping/collection appends rows here).
Output: app/assets/phrasebook/phrasebook.json (loaded by the Flutter app).

Run from the repo root:  py tools/build_phrasebook.py
"""
import csv
import json
import os
import sys

SRC = os.path.join("data", "phrasebook", "phrases.csv")
OUT = os.path.join("app", "assets", "phrasebook", "phrasebook.json")

REQUIRED = ["id", "category", "status", "en", "th"]


def main() -> int:
    if not os.path.exists(SRC):
        print(f"ERROR: missing {SRC}")
        return 1

    phrases = []
    ids = set()
    errors = []
    with open(SRC, encoding="utf-8-sig", newline="") as f:
        reader = csv.DictReader(f)
        for i, row in enumerate(reader, start=2):  # row 1 is the header
            row = {k: (v or "").strip() for k, v in row.items()}
            for col in REQUIRED:
                if not row.get(col):
                    errors.append(f"row {i}: empty required column '{col}'")
            pid = row.get("id", "")
            if pid in ids:
                errors.append(f"row {i}: duplicate id '{pid}'")
            ids.add(pid)
            status = row.get("status", "review")
            if status not in ("verified", "review"):
                errors.append(f"row {i}: status must be verified|review, got '{status}'")

            en = row.get("en", "")
            phrases.append({
                "id": pid,
                "category": row.get("category", ""),
                "verified": status == "verified",
                "en": en,
                "th": row.get("th", ""),           # canonical MALE Thai
                "th_female": row.get("th_female", ""),  # optional override
                "question": en.strip().endswith("?"),
                "roman": row.get("th_roman", ""),
                "notes": row.get("notes", ""),
            })

    if errors:
        print("VALIDATION FAILED:")
        for e in errors:
            print("  -", e)
        return 1

    payload = {
        "version": 1,
        "languages": ["en", "th"],
        "count": len(phrases),
        "verifiedCount": sum(1 for p in phrases if p["verified"]),
        "phrases": phrases,
    }

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as f:
        json.dump(payload, f, ensure_ascii=False, indent=2)

    print(f"OK: {len(phrases)} phrases "
          f"({payload['verifiedCount']} verified) -> {OUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
