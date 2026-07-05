#!/usr/bin/env python3
"""Localize NUMBER pronunciations into each non-Latin UI language's own script.

For every bundled pack, take each number's romanized pronunciation and, via Gemini,
rewrite it PHONETICALLY in Arabic/Persian/Hebrew/Greek/Bengali/Devanagari/Thai/
Khmer/Cyrillic/katakana/Hangul so a reader of that script can sound the number out.
Attaches a `pl` map (ui-lang -> pronunciation) to each number card. The Flashcards
Numbers screen shows pl[uiLang] under the word, falling back to the Latin `pron`.

Latin-script UI languages keep the existing Latin pron (no entry needed).

Usage: GEMINI_KEY=... GEMINI_MODEL=gemini-2.5-flash python app/tools/gen_number_soundings.py
Resumable: a number that already has every target script is skipped.
"""
import glob
import json
import os
import re
import sys
import time
import urllib.error
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
PACKS = os.path.normpath(os.path.join(HERE, '..', 'assets', 'lang_packs'))
MODEL = os.environ.get('GEMINI_MODEL', 'gemini-2.5-flash')
KEY = os.environ.get('GEMINI_KEY', '').strip()
PACE = float(os.environ.get('GEMINI_PACE', '6'))

# UI languages whose script is NOT Latin — they need a localized pronunciation.
SCRIPTS = {
    'ar': 'Arabic', 'fa': 'Persian (Perso-Arabic)', 'ur': 'Urdu (Perso-Arabic)',
    'he': 'Hebrew', 'el': 'Greek', 'bn': 'Bengali', 'hi': 'Hindi (Devanagari)',
    'th': 'Thai', 'km': 'Khmer', 'ru': 'Russian (Cyrillic)',
    'ja': 'Japanese katakana', 'ko': 'Korean Hangul',
    # Chinese: approximate the sound with Chinese characters chosen for their
    # sound (the way Chinese transliterates foreign words, e.g. 万 = "wan").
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
            with urllib.request.urlopen(req, timeout=90) as r:
                out = json.loads(r.read())
            txt = out['candidates'][0]['content']['parts'][0]['text']
            return json.loads(txt)
        except urllib.error.HTTPError as e:
            detail = e.read().decode()
            if e.code == 429 and 'PerDay' in detail:
                raise DailyQuota()
            if e.code in (429, 500, 502, 503, 504) and attempt < 5:
                time.sleep(min(15 * (attempt + 1), 45))
                continue
            raise
        except (json.JSONDecodeError, KeyError, IndexError):
            time.sleep(3)
    raise RuntimeError('gemini failed')


def main():
    if not KEY:
        sys.exit('set GEMINI_KEY')
    lang_name = {}
    for f in glob.glob(os.path.join(PACKS, '*.pack.json')):
        p = json.load(open(f, encoding='utf-8'))
        lang_name[p.get('mtCode') or os.path.basename(f).split('.')[0]] = p.get('name', '?')

    files = sorted(glob.glob(os.path.join(PACKS, '*.pack.json')))
    only = set(sys.argv[1:])  # optional: only these pack codes (e.g. th ru)
    if only:
        files = [f for f in files
                 if os.path.basename(f).split('.')[0] in only]
    total_new = 0
    try:
        for f in files:
            p = json.load(open(f, encoding='utf-8'))
            code = p.get('mtCode') or os.path.basename(f).split('.')[0]
            nums = p.get('numbers') or []
            # Which numbers still miss at least one target script?
            todo = []
            for n in nums:
                have = n.get('pl') or {}
                if any(s not in have for s in SCRIPTS):
                    src = (n.get('pron') or '').strip() or (n.get('w') or '').strip()
                    if src:
                        todo.append((str(n.get('v')), src))
            if not todo:
                continue
            listing = '\n'.join(f'{v} = {s}' for v, s in todo)
            prompt = (
                f"These are numbers in {p.get('name','the target language')} with a "
                f"romanized pronunciation. For EACH, rewrite the PRONUNCIATION "
                f"phonetically in every script below, so a native reader of that "
                f"script can sound out the word. Output only the sounds (no extra "
                f"words). Scripts (code = script): "
                + ', '.join(f'{k}={v}' for k, v in SCRIPTS.items())
                + ".\n\nNumbers:\n" + listing
                + '\n\nReturn ONLY JSON mapping each number to an object of '
                  '{scriptCode: transliteration}, e.g. '
                  '{"1": {"ar":"...","fa":"...","ru":"..."}}.')
            try:
                res = gemini(prompt)
            except DailyQuota:
                print(f'  DAILY QUOTA hit at {code} — stopping (progress saved).', flush=True)
                raise
            except Exception as e:
                print(f'  {code}: skipped ({str(e)[:60]})', flush=True)
                continue
            added = 0
            for n in nums:
                v = str(n.get('v'))
                loc = res.get(v)
                if not isinstance(loc, dict):
                    continue
                pl = n.get('pl') or {}
                for s in SCRIPTS:
                    val = loc.get(s)
                    if isinstance(val, str) and val.strip():
                        pl[s] = val.strip()
                        added += 1
                if pl:
                    n['pl'] = pl
            json.dump(p, open(f, 'w', encoding='utf-8'), ensure_ascii=False, indent=2)
            total_new += added
            print(f'  {code}: +{added} localized number prons', flush=True)
            if PACE:
                time.sleep(PACE)
    except DailyQuota:
        pass
    print(f'DONE. localized prons added: {total_new}')


if __name__ == '__main__':
    main()
