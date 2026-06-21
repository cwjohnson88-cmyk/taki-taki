"""Merge a friend's filled-in verification spreadsheet back into phrases.csv.

Per row (keyed by id):
  - 'Male OK?' == y                 -> status=verified (male unchanged)
  - 'Male OK?' == n + 'Corrected male'   -> replace male Thai, status=verified
  - 'Female OK?' == n + 'Corrected female' -> store explicit th_female override
  - 'Comments' -> appended to notes
Blank rows are left untouched.

Run from the repo root:  py tools/import_verification.py
Then rebuild:            py tools/build_phrasebook.py
"""
import csv
import os
import sys

from openpyxl import load_workbook

CSV = os.path.join("data", "phrasebook", "phrases.csv")
XLSX = os.path.join("data", "phrasebook", "thai_verification.xlsx")
FIELDS = ["id", "category", "status", "en", "th", "th_female", "th_roman", "notes"]


def cell(headers, vals, name):
    try:
        return str(vals[headers.index(name)] or "").strip()
    except ValueError:
        return ""


def main() -> int:
    if not os.path.exists(XLSX):
        print(f"ERROR: missing {XLSX} (have your friend fill it in first)")
        return 1

    wb = load_workbook(XLSX)
    ws = wb.active
    headers = [str(c.value).strip() if c.value else "" for c in ws[1]]

    edits = {}
    for row in ws.iter_rows(min_row=2):
        vals = [c.value for c in row]
        pid = cell(headers, vals, "id")
        if not pid:
            continue
        e = {
            "male_ok": cell(headers, vals, "Male OK? (y/n)").lower(),
            "female_ok": cell(headers, vals, "Female OK? (y/n)").lower(),
            "male_fix": cell(headers, vals, "Corrected male"),
            "female_fix": cell(headers, vals, "Corrected female"),
            "comments": cell(headers, vals, "Comments"),
        }
        if any(e.values()):
            edits[pid] = e

    if not edits:
        print("No filled-in rows found — nothing to merge.")
        return 0

    with open(CSV, encoding="utf-8-sig", newline="") as f:
        rows = list(csv.DictReader(f))

    changed = 0
    for r in rows:
        e = edits.get(r["id"])
        if not e:
            continue
        if e["male_ok"].startswith("y"):
            r["status"] = "verified"
            changed += 1
        elif e["male_ok"].startswith("n") and e["male_fix"]:
            r["th"] = e["male_fix"]
            r["status"] = "verified"
            changed += 1
        if e["female_ok"].startswith("n") and e["female_fix"]:
            r["th_female"] = e["female_fix"]  # explicit override
        if e["comments"]:
            r["notes"] = (r.get("notes", "") + " | " + e["comments"]).strip(" |")

    with open(CSV, "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, fieldnames=FIELDS)
        w.writeheader()
        w.writerows(rows)

    print(f"Merged {len(edits)} reviewed rows ({changed} verified/corrected) -> {CSV}")
    print("Next: py tools/build_phrasebook.py")
    return 0


if __name__ == "__main__":
    sys.exit(main())
