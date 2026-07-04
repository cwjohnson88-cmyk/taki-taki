"""Higher-quality gloss localization for the NUANCED flashcard categories
(grammar, tone/pronunciation, culture, classifiers). Literal MT mangles these —
technical grammar terms, tone names, cultural idioms — so we re-translate them
with Gemini using CONTEXT ("these are language-learning flashcard notes"), which
is dramatically more accurate. Overwrites the gl/gl2 maps for these categories in
every pack (vocab/expressions/questions stay on the fast literal MT).

Usage:
  GEMINI_KEY=... python tools/gemini_gloss_qa.py [pack_codes...]
Key read from env only; never written to disk or printed.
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
# gemini-flash-latest: flash-family quality with its OWN free-tier daily quota
# bucket (as of 2026-07-01 gemini-2.5-flash's 250/day bucket is drained; the
# alias has a fresh one). Env-overridable when a bucket resets.
MODEL = os.environ.get('GEMINI_MODEL', 'gemini-flash-latest')
# Seconds between calls to stay under the free-tier ~10 req/min ceiling.
PACE = float(os.environ.get('GEMINI_PACE', '7'))


class DailyQuotaExhausted(Exception):
    """Raised when the per-day free-tier quota is hit — fatal for this run."""

# bundle-code -> full language name for the prompt
LANGS = {
    # Not-yet-Gemini'd languages FIRST (still on literal Google-MT glosses) so the
    # limited daily free quota buys the biggest quality gain before we re-touch
    # already-Gemini'd languages (ar/zh/fr/de) for their few new strings.
    'id': 'Indonesian', 'it': 'Italian', 'ja': 'Japanese', 'ko': 'Korean',
    'pt': 'Portuguese', 'ru': 'Russian', 'es': 'Spanish', 'th': 'Thai',
    'tr': 'Turkish', 'vi': 'Vietnamese',
    # the 16 languages added in the expansion (currently on Google-MT glosses):
    'nl': 'Dutch', 'sv': 'Swedish', 'pl': 'Polish', 'tl': 'Tagalog',
    'no': 'Norwegian', 'da': 'Danish', 'fa': 'Persian', 'fi': 'Finnish',
    'uk': 'Ukrainian', 'cs': 'Czech', 'ms': 'Malay', 'ur': 'Urdu',
    'sw': 'Swahili', 'he': 'Hebrew', 'el': 'Greek', 'bn': 'Bengali',
    'km': 'Khmer (Central Khmer)',
    'hi': 'Hindi',
    # already Gemini-QA'd (only need the handful of new expansion strings):
    'ar': 'Arabic', 'zh': 'Simplified Chinese', 'fr': 'French', 'de': 'German',
}

# (section, field, gl-key) — every gloss/meaning shown to the learner.
FIELDS = [
    ('vocab', 'en', 'gl'),
    ('expressions', 'en', 'gl'),
    ('questions', 'en', 'gl'),
    ('pronunciation', 'desc', 'gl'),
    ('grammar', 'topic', 'gl'),
    ('grammar', 'detail', 'gl2'),
    ('culture', 'topic', 'gl'),
    ('culture', 'tip', 'gl2'),
    ('classifiers', 'use', 'gl'),
    ('classifiers', 'exEn', 'gl2'),
]

# 100 short strings/call keeps the run under the free-tier requests-per-day cap
# (1314 strings / 100 * 15 langs ~= 210 calls). flash handles large JSON reliably.
BATCH = 100


def alpha_meaning(card):
    ex = card.get('ex')
    return ex.get('m', '') if isinstance(ex, dict) else ''


def gemini(strings, lang_name, key):
    prompt = (
        f'Translate each English string in the JSON array into {lang_name}. '
        'These are short glosses and notes from a language-LEARNING flashcard app '
        '(grammar rules, tone/pronunciation descriptions, cultural tips, '
        'measure-word/classifier uses). Translate naturally, concisely, and clearly '
        'for a learner — not word-for-word. Keep proper nouns, numbers, and any '
        '{curly_placeholders} intact; keep language-specific particles (e.g. Thai '
        'ครับ/ค่ะ) as-is. Return ONLY a JSON array of the translated strings, the '
        'same length and order.\nInput:\n' + json.dumps(strings, ensure_ascii=False)
    )
    body = {
        'contents': [{'parts': [{'text': prompt}]}],
        'generationConfig': {
            'temperature': 0.2,
            'responseMimeType': 'application/json',
        },
    }
    url = (f'https://generativelanguage.googleapis.com/v1beta/models/'
           f'{MODEL}:generateContent?key={key}')
    data = json.dumps(body).encode('utf-8')
    tries = 4
    for attempt in range(tries):
        try:
            req = urllib.request.Request(
                url, data=data, headers={'Content-Type': 'application/json'})
            with urllib.request.urlopen(req, timeout=120) as r:
                out = json.loads(r.read().decode('utf-8'))
            txt = out['candidates'][0]['content']['parts'][0]['text']
            arr = json.loads(_strip(txt))
            if isinstance(arr, list) and len(arr) == len(strings):
                return [str(x) for x in arr]
            raise ValueError(f'bad array len {len(arr)} != {len(strings)}')
        except urllib.error.HTTPError as e:
            detail = ''
            try:
                detail = e.read().decode('utf-8', 'replace')
            except Exception:  # noqa: BLE001
                pass
            # A per-DAY quota 429 is fatal — retrying only burns more of the
            # tiny daily allowance. Abort the whole run so we switch model/wait.
            if e.code == 429 and 'PerDay' in detail:
                raise DailyQuotaExhausted(MODEL)
            # Per-minute 429 / 5xx overload — short backoff, few retries.
            if e.code in (429, 500, 502, 503, 504) and attempt < tries - 1:
                time.sleep(min(20 * (attempt + 1), 45))
                continue
            raise
        except (urllib.error.URLError, TimeoutError):
            if attempt < tries - 1:
                time.sleep(min(20 * (attempt + 1), 45))
                continue
            raise
        except (ValueError, KeyError, json.JSONDecodeError):
            if attempt < tries - 1:
                time.sleep(5)
                continue
            raise
    raise RuntimeError('gemini failed')


def _strip(t):
    t = t.strip()
    m = re.search(r'\[.*\]', t, re.DOTALL)
    return m.group(0) if m else t


def main():
    key = os.environ.get('GEMINI_KEY', '').strip()
    if not key:
        print('ERROR: set GEMINI_KEY', file=sys.stderr)
        sys.exit(2)

    only = set(sys.argv[1:])
    files = sorted(glob.glob(os.path.join(PACKS, '*.pack.json')))
    if only:
        files = [f for f in files
                 if os.path.basename(f).split('.')[0] in only]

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
        # alphabet example meanings live in nested ex.m
        for c in p.get('alphabet', []) or []:
            v = alpha_meaning(c).strip()
            if v:
                uniq.add(v)
        # deck headers live in the deckGl map's keys (English deck names)
        for deck in (p.get('deckGl') or {}):
            if deck.strip():
                uniq.add(deck.strip())
    strings = sorted(uniq)
    print(f'{len(files)} packs, {len(strings)} glosses -> Gemini', flush=True)

    # Resumable checkpoint: {string: {lang: translation}}. Survives 503s so a
    # re-run only requests what's still missing. Not committed (scratchpad).
    cache = os.environ.get('GLOSS_CACHE') or os.path.join(HERE, '.gloss_cache.json')
    table = {s: {} for s in strings}
    if os.path.exists(cache):
        try:
            saved = json.load(open(cache, encoding='utf-8'))
            for s in strings:
                if s in saved:
                    table[s].update(saved[s])
        except (ValueError, OSError):
            pass

    def save():
        tmp = cache + '.tmp'
        json.dump(table, open(tmp, 'w', encoding='utf-8'), ensure_ascii=False)
        os.replace(tmp, cache)

    write_only = bool(os.environ.get('WRITE_ONLY'))
    failed = 0
    quota_hit = False
    for bundle, lang_name in ({} if write_only else LANGS).items():
        if quota_hit:
            break
        todo = [s for s in strings if bundle not in table[s]]
        if not todo:
            print(f'  {bundle} cached', flush=True)
            continue
        got = 0
        for i in range(0, len(todo), BATCH):
            chunk = todo[i:i + BATCH]
            try:
                out = gemini(chunk, lang_name, key)
            except DailyQuotaExhausted as e:
                # Daily free-tier cap reached — stop now, keep the checkpoint,
                # resume tomorrow or with a fresh model. Don't burn more calls.
                print(f'  DAILY QUOTA EXHAUSTED on {e} — stopping. '
                      f'Resume when it resets (checkpoint saved).', flush=True)
                quota_hit = True
                break
            except Exception as e:  # noqa: BLE001 — one bad batch must not
                failed += len(chunk)  # kill the run; resume fills the gap.
                print(f'  {bundle} batch skipped ({len(chunk)}): '
                      f'{repr(e)[:80]}', flush=True)
                continue
            for s, t in zip(chunk, out):
                table[s][bundle] = t
            got += len(chunk)
            save()
            if PACE:
                time.sleep(PACE)
        print(f'  {bundle} done ({got}/{len(todo)})', flush=True)

    # Report remaining gaps so a resume run can be scheduled if needed.
    missing = sum(1 for s in strings for L in LANGS if L not in table[s])
    print(f'coverage gaps remaining: {missing} (skipped this run: {failed})',
          flush=True)

    # MERGE (never replace) — overlay the Gemini translations onto whatever
    # glosses the pack already has (e.g. the earlier Google-MT pass), so
    # languages not covered this run keep their existing meanings.
    def merge(existing, new):
        m = dict(existing) if isinstance(existing, dict) else {}
        m.update({k: v for k, v in new.items() if v})
        return m

    for f, p in packs.items():
        for sect, field, glkey in FIELDS:
            for c in p.get(sect, []) or []:
                v = (c.get(field) or '').strip()
                if v and table.get(v):
                    c[glkey] = merge(c.get(glkey), table[v])
        # alphabet example meanings (nested ex.m -> gl)
        for c in p.get('alphabet', []) or []:
            v = alpha_meaning(c).strip()
            if v and table.get(v):
                c['gl'] = merge(c.get('gl'), table[v])
        # deck headers (deckGl map: English name -> per-lang)
        dg = p.get('deckGl')
        if isinstance(dg, dict):
            for deck in list(dg.keys()):
                if table.get(deck.strip()):
                    dg[deck] = merge(dg.get(deck), table[deck.strip()])
        json.dump(p, open(f, 'w', encoding='utf-8'),
                  ensure_ascii=False, indent=2)
        print(f'  wrote {os.path.basename(f)}', flush=True)


if __name__ == '__main__':
    main()
