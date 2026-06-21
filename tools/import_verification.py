"""Merge a friend's filled-in verification spreadsheet back into phrases.csv.

For each row keyed by id:
  - 'Correct?' == y           -> mark status=verified (Thai unchanged)
  - 'Correct?' == n + a value in 'Corrected Thai' -> replace Thai, status=verified
  - 'Comments' -> appended to notes
Rows left blank are untouched.

Run from the repo root:  py tools/import_verification.py
Then rebuild:            py tools/build_phrasebook.py
"""
import csv
import os
import sys

from openpyxl import load_workbook

CSV = os.path.join("data", "phrasebook", "phrases.csv")
XLSX = os.path.join("data", "phrasebook", "thai_verification.xlsx")
FIELDS = ["id", "category", "status", "en", "th", "th_roman", "notes"]


def main() -> int:
    if not os.path.exists(XLSX):
        print(f"ERROR: missing {XLSX} (have your friend fill it in first)")
        return 1

    wb = load_workbook(XLSX)
    ws = wb.active
    head = [str(c.value).strip() if c.value else "" for c in ws[1]]

    def idx(name):
        return head.index(name)

    edits = {}
    for row in ws.iter_rows(min_row=2):
        vals = [c.value for c in row]
        if not vals or not vals[idx("id")]:
            continue
        pid = str(vals[idx("id")]).strip()
        correct = str(vals[idx("Correct? (y/n)")] or "").strip().lower()
        corrected = str(vals[idx("Corrected Thai")] or "").strip()
        comments = str(vals[idx("Comments")] or "").strip()
        if correct or corrected or comments:
            edits[pid] = {"correct": correct, "corrected": corrected, "comments": comments}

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
        if e["correct"].startswith("y"):
            r["status"] = "verified"
            changed += 1
        elif e["correct"].startswith("n") and e["corrected"]:
            r["th"] = e["corrected"]
            r["status"] = "verified"
            changed += 1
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
