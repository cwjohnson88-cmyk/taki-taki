#!/usr/bin/env python3
"""Localize the romanized PRONUNCIATION of every flashcard (words, expressions,
questions, measure words, alphabet) into each non-Latin UI language's own script
— the same treatment gen_number_soundings.py gives numbers, for the rest of the
deck. Attaches a `pl` map (ui-lang -> pronunciation in that script) to each card;
the Flashcards rows show pl[uiLang] and fall back to the Latin `pron`.

Sections handled (each card's `pron` field): vocab, expressions, questions,
classifiers, alphabet. Latin-script UI languages keep the Latin pron.

Usage: GEMINI_KEY=... GEMINI_MODEL=gemini-2.5-flash python app/tools/gen_pron_soundings.py [pack_codes...]
Resumable: a card that already has every target script is skipped; runs stop
cleanly on the daily quota with progress saved.
"""
import glob
import json
import os
import sys
import time
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
PACKS = os.path.normpath(os.path.join(HERE, '..', 'assets', 'lang_packs'))
MODEL = os.environ.get('GEMINI_MODEL', 'gemini-2.5-flash')
KEY = os.environ.get('GEMINI_KEY', '').strip()
PACE = float(os.environ.get('GEMINI_PACE', '6'))
BATCH = int(os.environ.get('GEMINI_BATCH', '40'))

SECTIONS = ('vocab', 'expressions', 'questions', 'classifiers', 'alphabet')

# UI languages whose script is NOT Latin — they need a localized pronunciation.
SCRIPTS = {
    'ar': 'Arabic', 'fa': 'Persian (Perso-Arabic)', 'ur': 'Urdu (Perso-Arabic)',
    'he': 'Hebrew', 'el': 'Greek', 'bn': 'Bengali', 'hi': 'Hindi (Devanagari)',
    'th': 'Thai', 'km': 'Khmer', 'ru': 'Russian (Cyrillic)',
    'ja': 'Japanese katakana', 'ko': 'Korean Hangul',
    'zh': 'Chinese characters (phonetic approximation)',
}


class DailyQuota(Exception):
    pass


def gemini(prompt):
    url = (f'https://generativelanguage.googleapis.com/v1beta/models/'
           f'{MODEL}:generateContent?key={KEY}')
    body = json.dumps({
        'contents': [{'parts': [{'text': prompt}]}],
        'generationConfig': {'temperature': 0.2,
                             'responseMimeType': 'application/json'},
        'safetySettings': [{'category': c, 'threshold': 'BLOCK_NONE'} for c in (
            'HARM_CATEGORY_HARASSMENT', 'HARM_CATEGORY_HATE_SPEECH',
            'HARM_CATEGORY_SEXUALLY_EXPLICIT', 'HARM_CATEGORY_DANGEROUS_CONTENT')],
    }).encode('utf-8')
    for attempt in range(6):
        req = urllib.request.Request(
            url, data=body, headers={'Content-Type': 'application/json'})
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                out = json.loads(r.read())
            txt = out['candidates'][0]['content']['parts'][0]['text']
            return json.loads(txt)
        except urllib.error.HTTPError as e:
            detail = e.read().decode('utf-8', 'replace')
            if e.code == 429 and 'PerDay' in detail:
                raise DailyQuota()
            if e.code in (429, 500, 502, 503, 504) and attempt < 5:
                time.sleep(min(15 * (attempt + 1), 45))
                continue
            raise
        except (json.JSONDecodeError, KeyError, IndexError):
            time.sleep(3)
    raise RuntimeError('gemini failed')


def transliterate(source_lang, prons):
    """prons: list of romanized strings. -> {index: {script: translit}}."""
    listing = '\n'.join(f'{i}. {s}' for i, s in enumerate(prons))
    prompt = (
        f"These are words/phrases in {source_lang} given by their romanized "
        f"pronunciation. For EACH numbered item, rewrite the PRONUNCIATION "
        f"phonetically in every script below so a native reader of that script "
        f"can sound it out. Output only the sounds (keep it short; no extra "
        f"words, no translation). Scripts (code = script): "
        + ', '.join(f'{k}={v}' for k, v in SCRIPTS.items())
        + ".\n\nItems:\n" + listing
        + '\n\nReturn ONLY JSON mapping each item NUMBER (as a string) to an '
          'object of {scriptCode: transliteration}, e.g. '
          '{"0": {"ar":"...","zh":"..."}, "1": {...}}.')
    return gemini(prompt)


def main():
    if not KEY:
        sys.exit('set GEMINI_KEY')
    files = sorted(glob.glob(os.path.join(PACKS, '*.pack.json')))
    only = set(sys.argv[1:])
    if only:
        files = [f for f in files if os.path.basename(f).split('.')[0] in only]

    total = 0
    try:
        for f in files:
            p = json.load(open(f, encoding='utf-8'))
            code = p.get('mtCode') or os.path.basename(f).split('.')[0]
            name = p.get('name', 'the target language')
            # Collect cards still missing at least one script, deduped by pron.
            by_pron = {}  # pron -> list of card dicts
            for sect in SECTIONS:
                for c in p.get(sect) or []:
                    pron = (c.get('pron') or '').strip()
                    if not pron:
                        continue
                    have = c.get('pl') or {}
                    if any(s not in have for s in SCRIPTS):
                        by_pron.setdefault(pron, []).append(c)
            prons = list(by_pron)
            if not prons:
                continue
            added = 0
            for i in range(0, len(prons), BATCH):
                chunk = prons[i:i + BATCH]
                try:
                    res = transliterate(name, chunk)
                except DailyQuota:
                    json.dump(p, open(f, 'w', encoding='utf-8'),
                              ensure_ascii=False, indent=2)
                    print(f'  DAILY QUOTA at {code} ({i}/{len(prons)}) — saved & '
                          f'stopping.', flush=True)
                    raise
                except Exception as e:
                    print(f'  {code}: batch skipped ({str(e)[:50]})', flush=True)
                    continue
                for idx, pron in enumerate(chunk):
                    # Gemini usually returns an index-keyed object, but sometimes
                    # a bare JSON list — handle both instead of crashing.
                    if isinstance(res, list):
                        loc = res[idx] if idx < len(res) else None
                    elif isinstance(res, dict):
                        loc = res.get(str(idx))
                    else:
                        loc = None
                    if not isinstance(loc, dict):
                        continue
                    for card in by_pron[pron]:
                        pl = card.get('pl') or {}
                        for s in SCRIPTS:
                            val = loc.get(s)
                            if isinstance(val, str) and val.strip():
                                pl[s] = val.strip()
                        if pl:
                            card['pl'] = pl
                    added += 1
                if PACE:
                    time.sleep(PACE)
            json.dump(p, open(f, 'w', encoding='utf-8'),
                      ensure_ascii=False, indent=2)
            total += added
            print(f'  {code}: {added}/{len(prons)} unique prons localized', flush=True)
    except DailyQuota:
        pass
    print(f'DONE. cards touched (unique prons): {total}')


if __name__ == '__main__':
    main()
