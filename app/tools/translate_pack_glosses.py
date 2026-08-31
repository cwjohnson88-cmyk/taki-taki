"""Build-time flashcard-gloss localization (i18n Part B). For every bundled pack
(assets/lang_packs/*.pack.json), translate each card's English gloss into all
supported languages and attach it as `gl` (and `gl2`) maps keyed by language
code. The Flashcards UI then shows the meaning in the learner's own language.

Strings are deduped GLOBALLY across packs (huge overlap — "water", "hello", …)
so the translator is called once per unique string. Zero runtime cost (bundled).

Usage:
  GOOGLE_TRANSLATE_KEY=... python tools/translate_pack_glosses.py [pack_codes...]
The key is read from the env only, never written to disk or printed.
"""
import glob
import json
import os
import re
import sys
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
PACKS = os.path.normpath(os.path.join(HERE, '..', 'assets', 'lang_packs'))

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

# (section, field, gl-key) — which English gloss goes into which card map.
FIELDS = [
    ('vocab', 'en', 'gl'),
    ('expressions', 'en', 'gl'),
    ('questions', 'en', 'gl'),
    ('pronunciation', 'desc', 'gl'),
    ('classifiers', 'use', 'gl'),
    ('classifiers', 'exEn', 'gl2'),
    ('culture', 'topic', 'gl'),
    ('culture', 'tip', 'gl2'),
    ('grammar', 'topic', 'gl'),
    ('grammar', 'detail', 'gl2'),
]

KEEP = ['Taki·Taki', 'ครับ', 'ค่ะ']
PLACEHOLDER = re.compile(r'\{[a-zA-Z0-9_]+\}')


def protect(text):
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
        text = re.sub(re.escape(tok), orig, text, flags=re.IGNORECASE)
    return text


def translate_batch(strings, target, key):
    url = 'https://translation.googleapis.com/language/translate/v2?key=' + key
    data = json.dumps({
        'q': strings, 'source': 'en', 'target': target, 'format': 'text',
    }).encode('utf-8')
    req = urllib.request.Request(
        url, data=data, headers={'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=90) as r:
        out = json.loads(r.read().decode('utf-8'))
    return [t['translatedText'] for t in out['data']['translations']]


def alpha_meaning(card):
    ex = card.get('ex')
    return ex.get('m', '') if isinstance(ex, dict) else ''


def main():
    key = os.environ.get('GOOGLE_TRANSLATE_KEY', '').strip()
    if not key:
        print('ERROR: set GOOGLE_TRANSLATE_KEY', file=sys.stderr)
        sys.exit(2)

    only = set(sys.argv[1:])
    files = sorted(glob.glob(os.path.join(PACKS, '*.pack.json')))
    if only:
        files = [f for f in files
                 if os.path.basename(f).split('.')[0] in only]

    # 1) collect the global set of unique English glosses across all packs
    # (+ vocab deck names, so the Flashcards deck headers localize too).
    uniq = set()
    packs = {}
    for f in files:
        p = json.load(open(f, encoding='utf-8'))
        packs[f] = p
        for sect, field, _ in FIELDS:
            for c in p.get(sect, []) or []:
                v = (c.get(field) or '').strip()
                if v:
                    uniq.add(v)
        for c in p.get('alphabet', []) or []:
            m = alpha_meaning(c).strip()
            if m:
                uniq.add(m)
        for c in p.get('vocab', []) or []:
            dk = (c.get('deck') or '').strip()
            if dk:
                uniq.add(dk)
    strings = sorted(uniq)
    print(f'{len(files)} packs, {len(strings)} unique glosses to translate')

    # 2) translate the whole set into each language (batched), protecting terms.
    masked, restores = [], []
    for sset in strings:
        m, r = protect(sset)
        masked.append(m)
        restores.append(r)
    # table[english] = {lang: translated}
    table = {s: {} for s in strings}
    # Optional: restrict to specific target bundles (comma-separated) so an
    # incremental language add only fills the NEW languages and never re-translates
    # (and clobbers) glosses that were hand/Gemini-reviewed for other languages.
    only_targets = {t for t in os.environ.get('GLOSS_TARGETS', '').split(',') if t}
    for bundle, target in TARGETS.items():
        if only_targets and bundle not in only_targets:
            continue
        done = []
        for i in range(0, len(masked), 100):
            done += translate_batch(masked[i:i + 100], target, key)
        for s, t, r in zip(strings, done, restores):
            table[s][bundle] = unprotect(t, r)
        print(f'  translated → {bundle}')

    # 3) attach gl/gl2 to every card and write packs back. MERGE (never overwrite):
    # only the freshly-translated bundles are updated; existing gloss langs are kept.
    for f, p in packs.items():
        for sect, field, glkey in FIELDS:
            for c in p.get(sect, []) or []:
                v = (c.get(field) or '').strip()
                if v and v in table and table[v]:
                    c.setdefault(glkey, {}).update(table[v])
        for c in p.get('alphabet', []) or []:
            m = alpha_meaning(c).strip()
            if m and m in table and table[m]:
                c.setdefault('gl', {}).update(table[m])
        # pack-level deck-name translations for the Flashcards deck headers.
        for c in p.get('vocab', []) or []:
            dk = (c.get('deck') or '').strip()
            if dk and dk in table and table[dk]:
                p.setdefault('deckGl', {}).setdefault(dk, {}).update(table[dk])
        json.dump(p, open(f, 'w', encoding='utf-8'),
                  ensure_ascii=False, indent=2)
        print(f'  wrote {os.path.basename(f)}')


if __name__ == '__main__':
    main()
