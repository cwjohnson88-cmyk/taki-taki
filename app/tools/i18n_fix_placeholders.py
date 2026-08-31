"""Repair i18n strings whose {placeholder} was lost in machine translation.

WHY THIS EXISTS
  build_i18n.py / i18n_add_keys.py protect placeholders with a `ZQZ<n>ZQZ`
  sentinel and translate 100 strings per request. In a batch the translator
  sometimes mangles the sentinel — dropping it entirely ("翻訳には…" with no
  name) or leaving only the digit ("0 ต้องใช้…"). The result renders as a
  sentence with a hole in it, or a stray 0, in the user's own language.

  Sent ALONE the same sentinel survives reliably, so this tool re-translates only
  the damaged strings one at a time, VERIFIES the placeholder came back, and
  retries via `format=html` + <span translate="no"> before giving up. Nothing
  else in the bundle is touched.

USAGE
  GOOGLE_TRANSLATE_KEY=... python tools/i18n_fix_placeholders.py [--dry] [codes...]

Run it after adding any new string that contains a {placeholder}.
"""
import glob
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
I18N = os.path.normpath(os.path.join(HERE, '..', 'assets', 'i18n'))
PH = re.compile(r'\{[a-zA-Z0-9_]+\}')
API = 'https://translation.googleapis.com/language/translate/v2'

# Bundle code -> Google target code (regional variants share a base).
TARGET = {'zh': 'zh-CN', 'yue': 'yue', 'es': 'es', 'pt': 'pt'}


def translate(text, target, key, fmt='text'):
    data = urllib.parse.urlencode({
        'key': key, 'target': target, 'source': 'en', 'format': fmt, 'q': text,
    }).encode()
    for attempt in range(4):
        try:
            with urllib.request.urlopen(API, data=data, timeout=45) as r:
                out = json.load(r)['data']['translations'][0]['translatedText']
            return out
        except Exception as e:  # noqa: BLE001 - transient API/network
            if attempt == 3:
                raise
            time.sleep(1.5 * (attempt + 1))
    raise RuntimeError('unreachable')


def unescape(s):
    return (s.replace('&#39;', "'").replace('&quot;', '"')
             .replace('&amp;', '&').replace('&lt;', '<').replace('&gt;', '>')
             .replace('&nbsp;', ' '))


def repair(english, target, key):
    """Return a translation that still contains every placeholder, or None."""
    want = PH.findall(english)
    # Sentinel the placeholders so the translator treats them as opaque tokens.
    masked, restore = english, {}
    for i, m in enumerate(dict.fromkeys(want)):
        tok = f'ZQZ{i}ZQZ'
        masked = masked.replace(m, tok)
        restore[tok] = m

    for fmt, payload in (('text', masked),
                         ('html', re.sub(r'(ZQZ\d+ZQZ)',
                                         r'<span translate="no">\1</span>',
                                         masked))):
        got = translate(payload, target, key, fmt)
        if fmt == 'html':
            got = unescape(re.sub(r'</?span[^>]*>', '', got))
        for tok, orig in restore.items():
            got = re.sub(re.escape(tok), orig, got, flags=re.IGNORECASE)
        if all(p in got for p in want):
            return got.strip()
    return None


def main():
    key = os.environ.get('GOOGLE_TRANSLATE_KEY', '').strip()
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    dry = '--dry' in sys.argv
    if not key and not dry:
        sys.exit('ERROR: set GOOGLE_TRANSLATE_KEY')

    en = json.load(open(os.path.join(I18N, 'en.json'), encoding='utf-8'))
    with_ph = {k: PH.findall(v) for k, v in en.items() if PH.findall(v)}

    total_fixed = total_bad = 0
    for path in sorted(glob.glob(os.path.join(I18N, '*.json'))):
        code = os.path.basename(path)[:-5]
        if code == 'en' or (args and code not in args):
            continue
        d = json.load(open(path, encoding='utf-8'))
        damaged = [k for k, want in with_ph.items()
                   if k in d and not all(p in d[k] for p in want)]
        if not damaged:
            continue
        total_bad += len(damaged)
        print(f'{code}: {len(damaged)} damaged')
        if dry:
            for k in damaged:
                print(f'    {k}: {d[k]}')
            continue
        fixed = 0
        for k in damaged:
            out = repair(en[k], TARGET.get(code, code), key)
            if out:
                d[k] = out
                fixed += 1
            else:
                print(f'    ! could not preserve placeholder: {k}')
            time.sleep(0.12)
        if fixed:
            json.dump(d, open(path, 'w', encoding='utf-8'),
                      ensure_ascii=False, indent=2)
        total_fixed += fixed
        print(f'    fixed {fixed}/{len(damaged)}')

    print(f'\n{"would fix" if dry else "fixed"} {total_fixed}/{total_bad}')


if __name__ == '__main__':
    main()
