"""Incremental i18n: translate ONLY the keys in en.json that are missing from each
<lang>.json, and merge them in — WITHOUT touching the existing (human-reviewed)
translations. Use this after adding a few new strings to en.json so you don't
re-machine-translate (and degrade) the whole bundle with build_i18n.py.

Placeholders like {name} and brand terms (Taki·Taki) are protected with sentinels
and restored afterward, same as build_i18n.py.

Usage:
  GOOGLE_TRANSLATE_KEY=... python tools/i18n_add_keys.py
Optionally pass bundle codes to limit: python tools/i18n_add_keys.py th ja
"""
import json
import os
import re
import sys
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
I18N_DIR = os.path.normpath(os.path.join(HERE, '..', 'assets', 'i18n'))
EN = os.path.join(I18N_DIR, 'en.json')

# bundle-name -> Google Translate target code (mirrors build_i18n.py)
TARGETS = {
    'ar': 'ar', 'zh': 'zh-CN', 'fr': 'fr', 'de': 'de', 'hi': 'hi',
    'id': 'id', 'it': 'it', 'ja': 'ja', 'ko': 'ko', 'pt': 'pt',
    'ru': 'ru', 'es': 'es', 'th': 'th', 'tr': 'tr', 'vi': 'vi',
    'nl': 'nl', 'sv': 'sv', 'pl': 'pl', 'tl': 'tl',
    'no': 'no', 'da': 'da', 'fa': 'fa',
    'fi': 'fi', 'uk': 'uk', 'cs': 'cs',
    'ms': 'ms', 'ur': 'ur', 'sw': 'sw',
    'he': 'iw', 'el': 'el', 'bn': 'bn', 'km': 'km',
    # 2026-07 expansion — must stay in sync with i18n.dart kI18nBundleCodes.
    'ro': 'ro', 'pa': 'pa', 'ta': 'ta', 'yue': 'yue',
}

BRAND = 'Taki·Taki'
PLACE = re.compile(r'\{[^}]+\}')


def protect(s):
    restores = {}
    def repl(m):
        tok = f'⁣{len(restores)}⁣'  # invisible separator sentinel
        restores[tok] = m.group(0)
        return tok
    s = PLACE.sub(repl, s)
    if BRAND in s:
        tok = '⁣B⁣'
        restores[tok] = BRAND
        s = s.replace(BRAND, tok)
    return s, restores


def unprotect(s, restores):
    for tok, orig in restores.items():
        s = s.replace(tok, orig)
    return s


def translate_batch(texts, target, key):
    data = urllib.parse.urlencode(
        [('q', t) for t in texts] + [('target', target), ('format', 'text')]
    ).encode()
    req = urllib.request.Request(
        f'https://translation.googleapis.com/language/translate/v2?key={key}',
        data=data)
    with urllib.request.urlopen(req) as r:
        out = json.loads(r.read().decode('utf-8'))
    return [t['translatedText'] for t in out['data']['translations']]


def main():
    key = os.environ.get('GOOGLE_TRANSLATE_KEY', '').strip()
    if not key:
        print('ERROR: set GOOGLE_TRANSLATE_KEY', file=sys.stderr)
        sys.exit(2)

    with open(EN, encoding='utf-8') as f:
        en = json.load(f)
    only = sys.argv[1:]

    for bundle, target in TARGETS.items():
        if only and bundle not in only:
            continue
        path = os.path.join(I18N_DIR, f'{bundle}.json')
        try:
            with open(path, encoding='utf-8') as f:
                cur = json.load(f)
        except FileNotFoundError:
            print(f'skip {bundle}: no existing file', file=sys.stderr)
            continue
        missing = [k for k in en
                   if not k.startswith('_') and k not in cur]
        if not missing:
            continue
        masked, restores = [], []
        for k in missing:
            m, r = protect(en[k])
            masked.append(m)
            restores.append(r)
        translated = []
        for i in range(0, len(masked), 100):
            translated += translate_batch(masked[i:i + 100], target, key)
        for k, t, r in zip(missing, translated, restores):
            cur[k] = unprotect(t, r)
        # Re-emit in en.json key order so files stay tidy/diffable.
        ordered = {k: cur[k] for k in en if k in cur}
        for k in cur:  # keep any extra keys not in en (shouldn't be any)
            ordered.setdefault(k, cur[k])
        with open(path, 'w', encoding='utf-8') as f:
            json.dump(ordered, f, ensure_ascii=False, indent=2)
        print(f'{bundle}: +{len(missing)} keys ({", ".join(missing)})')


if __name__ == '__main__':
    main()
