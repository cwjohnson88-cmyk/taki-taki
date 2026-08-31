"""Build-time i18n: machine-translate assets/i18n/en.json into every supported
language, writing assets/i18n/<lang>.json. Zero runtime cost (bundled).

Placeholders like {pct} and brand terms (Taki·Taki) are protected from the
translator with sentinels and restored afterward. Keys starting with "_" are
skipped (comments).

Usage:
  GOOGLE_TRANSLATE_KEY=... python tools/build_i18n.py
The key is read from the env only, never written to disk or printed.
"""
import json
import os
import re
import sys
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
I18N_DIR = os.path.normpath(os.path.join(HERE, '..', 'assets', 'i18n'))
EN = os.path.join(I18N_DIR, 'en.json')
OVERRIDES = os.path.join(HERE, 'i18n_overrides.json')


def load_overrides():
    """Human-reviewed corrections: {key: {lang: text}}."""
    try:
        o = json.load(open(OVERRIDES, encoding='utf-8'))
        return {k: v for k, v in o.items() if not k.startswith('_')}
    except FileNotFoundError:
        return {}

# bundle-name -> Google Translate target code
TARGETS = {
    'ar': 'ar', 'zh': 'zh-CN', 'fr': 'fr', 'de': 'de', 'hi': 'hi',
    'id': 'id', 'it': 'it', 'ja': 'ja', 'ko': 'ko', 'pt': 'pt',
    'ru': 'ru', 'es': 'es', 'th': 'th', 'tr': 'tr', 'vi': 'vi',
    'nl': 'nl', 'sv': 'sv', 'pl': 'pl', 'tl': 'tl',
    'no': 'no', 'da': 'da', 'fa': 'fa',
    'fi': 'fi', 'uk': 'uk', 'cs': 'cs',
    'ms': 'ms', 'ur': 'ur', 'sw': 'sw',
    'he': 'he', 'el': 'el', 'bn': 'bn',
    'ro': 'ro', 'pa': 'pa', 'ta': 'ta', 'yue': 'yue',
}

# Terms that must survive translation verbatim.
KEEP = ['Taki·Taki', 'ครับ', 'ค่ะ', '$19.99', 'Google', 'Gemini', 'QR', 'API']

PLACEHOLDER = re.compile(r'\{[a-zA-Z0-9_]+\}')


def protect(text):
    """Replace placeholders + keep-terms with sentinels; return (masked, restore-map)."""
    restore = {}
    i = 0
    for term in KEEP:
        if term in text:
            tok = f'ZQZ{i}ZQZ'
            text = text.replace(term, tok)
            restore[tok] = term
            i += 1
    for m in set(PLACEHOLDER.findall(text)):
        tok = f'ZQZ{i}ZQZ'
        text = text.replace(m, tok)
        restore[tok] = m
        i += 1
    return text, restore


def unprotect(text, restore):
    for tok, orig in restore.items():
        # translators sometimes lowercase/space the sentinel — be forgiving
        text = re.sub(re.escape(tok), orig, text, flags=re.IGNORECASE)
        text = text.replace(tok.replace('ZQZ', 'zqz'), orig)
    return text


def translate_batch(strings, target, key):
    url = 'https://translation.googleapis.com/language/translate/v2?key=' + key
    data = json.dumps({
        'q': strings, 'source': 'en', 'target': target, 'format': 'text',
    }).encode('utf-8')
    req = urllib.request.Request(
        url, data=data, headers={'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=60) as r:
        out = json.loads(r.read().decode('utf-8'))
    return [t['translatedText'] for t in out['data']['translations']]


def main():
    key = os.environ.get('GOOGLE_TRANSLATE_KEY', '').strip()
    if not key:
        print('ERROR: set GOOGLE_TRANSLATE_KEY', file=sys.stderr)
        sys.exit(2)

    with open(EN, encoding='utf-8') as f:
        en = json.load(f)
    keys = [k for k in en if not k.startswith('_')]

    masked, restores = [], []
    for k in keys:
        m, r = protect(en[k])
        masked.append(m)
        restores.append(r)

    overrides = load_overrides()
    only = sys.argv[1:]  # optional: build just these bundle codes
    for bundle, target in TARGETS.items():
        if only and bundle not in only:
            continue
        translated = []
        for i in range(0, len(masked), 100):  # API batch limit
            translated += translate_batch(masked[i:i + 100], target, key)
        out = {}
        for k, t, r in zip(keys, translated, restores):
            out[k] = unprotect(t, r)
        # Human-reviewed corrections win over MT.
        for k, per in overrides.items():
            if bundle in per and k in out:
                out[k] = per[bundle]
        path = os.path.join(I18N_DIR, f'{bundle}.json')
        with open(path, 'w', encoding='utf-8') as f:
            json.dump(out, f, ensure_ascii=False, indent=2)
        print(f'wrote {bundle}.json ({len(out)} strings)')


if __name__ == '__main__':
    main()
