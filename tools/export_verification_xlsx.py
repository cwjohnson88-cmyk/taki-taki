"""Export the phrasebook to a friend-friendly verification spreadsheet, showing
BOTH the male and female Thai forms (female auto-derived from the male) so a
native speaker can check each.

They fill the yellow columns:
  - 'Male OK?'    -> y / n
  - 'Female OK?'  -> y / n
  - 'Corrected male' / 'Corrected female' -> only if wrong
  - 'Comments'    -> politeness, naturalness, exceptions

Then tools/import_verification.py merges the answers back into phrases.csv.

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
    ("id", 16), ("category", 12), ("English", 30),
    ("Thai — male (ครับ)", 26), ("Thai — female (ค่ะ/คะ)", 26),
    ("Romanization", 24), ("Notes", 22),
    ("Male OK? (y/n)", 12), ("Female OK? (y/n)", 12),
    ("Corrected male", 24), ("Corrected female", 24), ("Comments", 28),
]
FILL_IN_COLS = {8, 9, 10, 11, 12}
THAI_COLS = {4, 5, 10, 11}


def genderize_thai(male: str, is_question: bool) -> str:
    """Mirror of app lib/phrasebook/thai_gender.dart."""
    s = male.replace("ผม", "ฉัน")
    s = s.replace("ครับ", "คะ" if is_question else "ค่ะ")
    return s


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
    thai_font = Font(name="Leelawadee UI", size=14)

    for col, (name, width) in enumerate(HEADERS, start=1):
        c = ws.cell(row=1, column=col, value=name)
        c.fill = header_fill
        c.font = header_font
        c.alignment = Alignment(vertical="center", wrap_text=True)
        ws.column_dimensions[get_column_letter(col)].width = width
    ws.row_dimensions[1].height = 30
    ws.freeze_panes = "D2"

    for i, r in enumerate(rows, start=2):
        en = r.get("en", "")
        male = r.get("th", "")
        female = r.get("th_female", "") or genderize_thai(male, en.strip().endswith("?"))
        values = [
            r.get("id", ""), r.get("category", ""), en,
            male, female, r.get("th_roman", ""), r.get("notes", ""),
            "", "", "", "", "",
        ]
        for col, val in enumerate(values, start=1):
            c = ws.cell(row=i, column=col, value=val)
            c.alignment = Alignment(vertical="center", wrap_text=True)
            if col in THAI_COLS:
                c.font = thai_font
            if col in FILL_IN_COLS:
                c.fill = verify_fill

    wb.save(OUT)
    print(f"OK: {len(rows)} rows -> {OUT}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
