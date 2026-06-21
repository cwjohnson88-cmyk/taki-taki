"""Export the phrasebook to a friend-friendly verification spreadsheet.

A native Thai speaker fills the right-hand columns:
  - 'Correct?'      -> y / n
  - 'Corrected Thai'-> the fixed Thai (only if not correct)
  - 'Comments'      -> notes (politeness, gender, more natural wording, ...)

Then `tools/import_verification.py` (later) merges their answers back into
data/phrasebook/phrases.csv.

Run from the repo root:  py tools/export_verification_xlsx.py
"""
import csv
import os
import sys

from openpyxl import Workbook
from openpyxl.styles import Alignment, Font, PatternFill
from openpyxl.utils import get_column_letter

SRC = os.path.join("data", "phrasebook", "phrases.csv")
OUT = os.path.join("data", "phrasebook", "thai_verification.xlsx")

HEADERS = [
    ("id", 16),
    ("category", 14),
    ("English", 34),
    ("Thai (current)", 30),
    ("Romanization", 26),
    ("Notes", 30),
    ("Correct? (y/n)", 14),
    ("Corrected Thai", 30),
    ("Comments", 30),
]


def main() -> int:
    if not os.path.exists(SRC):
        print(f"ERROR: missing {SRC}")
        return 1

    with open(SRC, encoding="utf-8-sig", newline="") as f:
        rows = list(csv.DictReader(f))

    wb = Workbook()
    ws = wb.active
    ws.title = "Thai verification"

    header_fill = PatternFill("solid", fgColor="9D7BFF")
    verify_fill = PatternFill("solid", fgColor="FFF3C4")
    header_font = Font(bold=True, color="FFFFFF")
    thai_font = Font(name="Leelawadee UI", size=14)  # renders Thai clearly

    # Header row
    for col, (name, width) in enumerate(HEADERS, start=1):
        c = ws.cell(row=1, column=col, value=name)
        c.fill = header_fill
        c.font = header_font
        c.alignment = Alignment(vertical="center", wrap_text=True)
        ws.column_dimensions[get_column_letter(col)].width = width
    ws.row_dimensions[1].height = 28
    ws.freeze_panes = "A2"

    # Intro note as a second header line via sheet comment is overkill; rely on
    # the colored "fill-in" columns (G,H,I) to signal what to edit.

    for i, r in enumerate(rows, start=2):
        values = [
            r.get("id", ""),
            r.get("category", ""),
            r.get("en", ""),
            r.get("th", ""),
            r.get("th_roman", ""),
            r.get("notes", ""),
            "",  # Correct?
            "",  # Corrected Thai
            "",  # Comments
        ]
        for col, val in enumerate(values, start=1):
            c = ws.cell(row=i, column=col, value=val)
            c.alignment = Alignment(vertical="center", wrap_text=True)
            if col in (4, 8):  # Thai columns
                c.font = thai_font
            if col in (7, 8, 9):  # the fill-in columns
                c.fill = verify_fill

    wb.save(OUT)
    print(f"OK: {len(rows)} rows -> {OUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
