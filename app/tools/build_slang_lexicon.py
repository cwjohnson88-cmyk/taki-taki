#!/usr/bin/env python3
"""Build assets/slang_lexicon.json — the live-comprehension slang dictionary.

The SlangGlossTranslator (a wrapper around the normal MT engine) uses this to
recognize slang in INCOMING speech/text and return what it actually MEANS instead
of a literal translation. Source of truth = the per-language CSVs (which carry the
deck/register + note) enriched with the localized `gl` meanings from the built
pack.json.

Output shape:
  { "<sourceLang>": {
      "<normalized slang term>": {"m": "<English meaning>",
                                   "reg": "casual|vulgar",
                                   "gl": {"<uiLang>": "<meaning>", ...}} } }

Keyed by the pack's mtCode (spoken-language code the recognizer emits), so an
overheard Spanish "no manches" hits lexicon["es"]["no manches"].
"""
import csv
import glob
import io
import json
import os
import re
import unicodedata

HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.normpath(os.path.join(HERE, '..', '..', 'data', 'lang_packs'))
PACKS = os.path.normpath(os.path.join(HERE, '..', 'assets', 'lang_packs'))
OUT = os.path.normpath(os.path.join(HERE, '..', 'assets', 'slang_lexicon.json'))

# Strip surrounding punctuation but keep internal letters/marks/spaces.
_EDGE = '¿¡!?.,:;"\'()[]…—-–«»।•*'


def norm(s):
    s = unicodedata.normalize('NFC', (s or '')).strip().lower()
    s = s.strip(_EDGE).strip()
    s = re.sub(r'\s+', ' ', s)
    return s


def rows(path):
    if not os.path.exists(path):
        return []
    with io.open(path, encoding='utf-8') as f:
        return list(csv.DictReader(f))


def main():
    lex = {}
    for pack_path in sorted(glob.glob(os.path.join(PACKS, '*.pack.json'))):
        code = os.path.basename(pack_path).split('.')[0]
        pack = json.load(open(pack_path, encoding='utf-8'))
        src = pack.get('mtCode') or code
        base = os.path.join(DATA, code)

        # gl lookup from the built pack: (target-string) -> gl map
        gl_by_t = {}
        for c in (pack.get('vocab') or []) + (pack.get('expressions') or []):
            if c.get('t') and c.get('gl'):
                gl_by_t[norm(c['t'])] = c['gl']

        entries = {}

        # 1) Slang vocab words (deck marks them + the register).
        for r in rows(os.path.join(base, 'vocab.csv')):
            deck = r.get('deck', '')
            if 'Slang' not in deck:
                continue
            term, meaning = r.get('target', ''), r.get('en', '')
            if not term or not meaning:
                continue
            reg = 'vulgar' if 'Vulgar' in deck else 'casual'
            entries[norm(term)] = {'m': meaning, 'reg': reg,
                                   'gl': gl_by_t.get(norm(term), {})}

        # 2) Slang expressions (note column flags them; note is CSV-only).
        for r in rows(os.path.join(base, 'expressions.csv')):
            note = (r.get('note', '') or '').lower()
            if 'slang' not in note:
                continue
            term, meaning = r.get('target', ''), r.get('en', '')
            if not term or not meaning:
                continue
            reg = 'vulgar' if 'vulgar' in note else 'casual'
            entries[norm(term)] = {'m': meaning, 'reg': reg,
                                   'gl': gl_by_t.get(norm(term), {})}

        # 3) Phrasebook slang (category=slang), e.g. the classic ¡Qué chido!,
        #    Güey, La neta… some targets carry "A / B" alternates -> split them.
        for r in rows(os.path.join(base, 'phrases.csv')):
            if 'slang' not in (r.get('category', '') or '').lower():
                continue
            meaning = r.get('en', '')
            reg = 'vulgar' if (r.get('formality', '') or '').lower() in (
                'vulgar', 'street') else 'casual'
            for term in re.split(r'\s*/\s*', r.get('target', '')):
                if term.strip() and meaning:
                    entries[norm(term)] = {'m': meaning, 'reg': reg,
                                           'gl': gl_by_t.get(norm(term.strip()), {})}

        if entries:
            lex.setdefault(src, {}).update(entries)

    json.dump(lex, open(OUT, 'w', encoding='utf-8'),
              ensure_ascii=False, separators=(',', ':'))
    n_terms = sum(len(v) for v in lex.values())
    print(f'wrote {OUT}: {len(lex)} languages, {n_terms} slang terms')


if __name__ == '__main__':
    main()
