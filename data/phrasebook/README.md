# Verified Thai phrasebook — data & pipeline

The phrasebook is the app's **verified-first** translation layer: for travel
phrases a human has checked, the app returns the guaranteed-correct translation
instead of machine translation. Everything else falls back to ML Kit (and cloud
later). This is how we beat general MT on the phrases that actually matter —
especially for Thai, where on-device MT is weak.

## Files

- **`phrases.csv`** — the source of truth. One row per phrase. Edit here.
- **`../../tools/build_phrasebook.py`** — validates the CSV and compiles it to
  `app/assets/phrasebook/phrasebook.json` (the bundled app asset).
- App side: `app/lib/phrasebook/` (loader + fuzzy matcher) and
  `app/lib/pipeline/adapters/phrasebook_translator.dart` (verified-first decorator).

## CSV columns

| column | meaning |
|---|---|
| `id` | unique slug (e.g. `dine-menu`) |
| `category` | greetings / dining / directions / shopping / emergency / health / numbers / … |
| `status` | `verified` (used confidently) or `review` (ignored until checked) |
| `en` | English text |
| `th` | Thai text |
| `th_roman` | approximate romanization (display aid) |
| `notes` | context, gender particles, safety flags |

Only `status: verified` rows are used by the app. New/scraped/AI-suggested rows
should start as `review` until a Thai speaker confirms them.

## Workflow

1. **Collect** candidates → append rows to `phrases.csv` (`status: review`).
2. **Verify** with a native speaker. Two ways:
   - quick: edit `phrases.csv` directly and flip `status` to `verified`; or
   - **native-speaker spreadsheet** (recommended for a batch):
     1. `py tools/export_verification_xlsx.py` → `data/phrasebook/thai_verification.xlsx`
        (purple header, yellow fill-in columns).
     2. Send it to a Thai speaker. They fill **Correct? (y/n)**, **Corrected Thai**
        (only if wrong), and **Comments**.
     3. `py tools/import_verification.py` → merges their answers back into
        `phrases.csv` (marks rows verified, applies corrections, appends comments).
   - SAFETY: medical/allergy phrases must be verified before relying on them.
3. **Build**: `py tools/build_phrasebook.py` → regenerates the asset.
4. **Ship**: rebuild the app; verified phrases now take priority over MT.

## Where to source candidates (free)

- **Tatoeba** (CC-BY) — sentence pairs, many EN-TH.
- **OPUS** corpora (OpenSubtitles, TED, etc.) — large, noisy; good for mining
  common phrases, must be cleaned/verified.
- **Travel phrasebooks / curated lists** — high quality, smaller.
- **Scraped modern usage** (YouTube Thai-teaching captions, social) — the
  long-term differentiator: current slang + real usage. Always mark `review`.

## Notes / future

- Thai politeness particles are **gendered** (ครับ male / ค่ะ female). Seed data
  uses the male form (`kráp`); a per-user gender setting is a future refinement.
- Multi-language: the format already keys text by language, so adding more
  languages (es, etc.) is a matter of new columns/rows + book languages.
