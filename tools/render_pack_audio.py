#!/usr/bin/env python3
"""Pre-render a language pack's flashcard audio to bundled MP3s (build-time).

Why: synthesizing fixed flashcard text at runtime is unreliable — the cloud returns
near-silent audio under load/rate-limiting, which then gets cached and replayed as a
"wisp". Rendering once here (validated loud, retried) and bundling the MP3s means the
app plays local files: instant, fully offline, no runtime cloud, no rate limits, ever.

Usage:  python tools/render_pack_audio.py th        (also es-MX, ru)
        KALAM_TTS_KEY env var OR a key file path as 2nd arg.

Files land in app/assets/lang_packs/audio/<mtCode>/<hash>.mp3 where <hash> matches the
app's GoogleCloudTts cache key: FNV-1a of "<mtCode>|<g>|1.0|<cleaned_text>" for g in m,f.
Requires ffmpeg on PATH (WAV->MP3 + loudness check). License/quality: validated >= peak.
"""
import array
import json
import os
import re
import subprocess
import sys
import time
import wave
import base64
import urllib.request

# A LOG LINE MUST NEVER KILL A RENDER. Windows' console defaults to cp1252, so
# printing a Romanian 'ă' inside an error message raised UnicodeEncodeError and
# aborted the whole run mid-language — 14 clips were lost to a print statement,
# and the summary still said the earlier languages were fine, so it looked clean.
for _s in (sys.stdout, sys.stderr):
    try:
        _s.reconfigure(encoding="utf-8", errors="replace")
    except Exception:
        pass

GENDERS = ["m", "f"]
RATE = "1.0"
MIN_PEAK = 1500          # below this = degraded/silent synth -> retry
MAX_TRIES = 5
THROTTLE = 0.4           # seconds between cloud calls (stay under rate limits)
# lang code -> (mtCode, ttsLocale)
LANGS = {"th": ("th", "th-TH"), "ru": ("ru", "ru-RU"), "es-MX": ("es", "es-US"),
         "fr": ("fr", "fr-FR"), "it": ("it", "it-IT"), "pt": ("pt", "pt-BR"),
         "de": ("de", "de-DE"), "tr": ("tr", "tr-TR"), "id": ("id", "id-ID"),
         "vi": ("vi", "vi-VN"), "ko": ("ko", "ko-KR"), "ja": ("ja", "ja-JP"),
         "hi": ("hi", "hi-IN"), "zh": ("zh", "cmn-CN"), "ar": ("ar", "ar-XA"),
         "en": ("en", "en-US"), "nl": ("nl", "nl-NL"), "sv": ("sv", "sv-SE"),
         "pl": ("pl", "pl-PL"), "tl": ("tl", "fil-PH"),
         "no": ("no", "nb-NO"), "da": ("da", "da-DK"),
         "fi": ("fi", "fi-FI"), "uk": ("uk", "uk-UA"), "cs": ("cs", "cs-CZ"),
         "ms": ("ms", "ms-MY"), "ur": ("ur", "ur-IN"), "sw": ("sw", "sw-KE"),
         "he": ("he", "he-IL"), "el": ("el", "el-GR"), "bn": ("bn", "bn-IN"),
         # 2026-07 expansion. fa + km are deliberately ABSENT: Google Cloud has
         # no voice for either, so their flashcards fall back to the on-device
         # MMS voice at runtime instead of pre-rendered clips.
         "ro": ("ro", "ro-RO"), "pa": ("pa", "pa-IN"),
         "ta": ("ta", "ta-IN"), "yue": ("yue", "yue-HK")}
# Force ONE voice tier for a language (consistency). Default = Chirp3-HD (newest,
# most uniform). Empty = no override.
PREFER_TIER = {}
# Texts a Chirp3-HD voice renders SILENT (bare vowels) — synth the DOUBLED form
# (which voices) then trim to the first single vowel, so the whole language stays
# on ONE consistent Chirp3-HD voice instead of mixing in a 2nd voice.
DOUBLE_TRIM = {"ru": {"а", "и", "ы", "э"},
               # Letter-names Chirp3-HD renders near-silent when very short.
               # "meuf" is a WORD, not a letter — measured peak 102 plain vs
               # 22040 doubled-and-trimmed. Short slang words hit the same
               # under-voicing as bare letters, so they belong here too.
               "fr": {"a", "qu", "ka", "meuf"},
               "it": {"a", "e", "ti"},
               "pt": {"á", "bê", "cá", "quê"},
               "de": {"e"},
               "tr": {"a", "e", "be", "ge", "he", "ke", "pe", "et"},
               "id": {"e"},
               "nl": {"a", "e", "i", "o", "u"},
               "sv": {"a", "e", "i", "o", "u", "y", "å", "ä", "ö"},
               "pl": {"a", "ą", "e", "ę", "i", "o", "u"},
               "tl": {"i", "o"},
               "no": {"a", "e", "i", "o", "u", "y", "æ", "ø", "å"},
               "da": {"a", "e", "i", "o", "u", "y", "æ", "ø", "å"},
               "uk": {"а", "е", "и", "о", "у", "ю", "я", "є", "і", "ї"},
               "cs": {"á", "é", "í", "ó", "ú"},
               "ms": {"a", "e", "i", "o", "u"},
               "sw": {"a", "e", "i", "o", "u"},
               "vi": {"a"},
               "ko": {"아", "음"},
               "ja": {"い", "く", "き"},
               "hi": {"अ", "आ", "ह", "हाँ"},
               # Romanian shipped with NO entry here — every other Latin-script
               # language lists its bare letters and this table was simply never
               # updated when ro was added, so its alphabet cards synth silent.
               "ro": {"a", "ă", "țe"},
               "ta": {"e"}}
# Synthesize a louder phonetic spelling but FILE it under the real text's hash, for
# letters a voice renders near-silent even when doubled (e.g. French "e" = a faint schwa).
PHONETIC = {"fr": {"e": "euh"},
            # Short consonant+vowel syllables Chirp3-HD renders too quiet: respell
            # with a longer vowel so they clear the loudness gate (filed under real hash).
            "sv": {"ha": "haa", "ji": "jii"},
            "pl": {"ha": "haa"},
            "da": {"e": "eee"},
            "cs": {"ef": "eef", "es": "ees", "eš": "eeš", "el": "eel"},
            "sw": {"e": "eee", "ka": "kaa", "ku": "kuu", "pe": "pee",
                   "ch": "chee", "th": "thee"},
            "hi": {"ह": "हा"},  # bare ह is breathy/silent on Chirp3 → add a vowel
            "bn": {"হ": "হা"}}  # same for Bengali হ
# Texts to speak as individual letters (SSML say-as characters) so a single letter is
# read by its proper letter-NAME in the voice's accent. English single letters need this
# (American R="arr" rhotic, Z="zee") — plain word-spellings like "ar" drift British.
SAYAS_CHARS = {"en": set("ABCDEFGHIJKLMNOPQRSTUVWXYZ")}
# Force exact IPA for letters where say-as picks the wrong sound. English "A" say-as
# renders the open vowel "ah"; force the letter name /eɪ/ ("ay"). Takes precedence over say-as.
PHONEME_IPA = {"en": {"A": "eɪ"}}


def fnv1a(s: str) -> str:
    h = 0xcbf29ce484222325
    for b in s.encode("utf-8"):
        h = (h ^ b) & 0xFFFFFFFFFFFFFFFF
        h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF
    return format(h, "x")


def clean(s: str, strip_latin: bool) -> str:
    s = re.sub(r"\([^)]*\)", " ", s)
    s = re.sub(r"\s*[/|]\s*", ", ", s)
    if strip_latin:
        s = re.sub(r"[A-Za-z]+", " ", s)
    s = re.sub(r"(,\s*)+,", ", ", s)
    s = re.sub(r"\s+", " ", s).strip()
    s = re.sub(r"^[\s,]+|[\s,]+$", "", s)
    return s


def spoken_texts(pack: dict, non_latin: bool):
    """(cleaned_text) set mirroring the app's per-section onTap + _clean."""
    out = set()

    def add(raw, strip_latin):
        c = clean(raw or "", strip_latin)
        if c:
            out.add(c)

    for a in pack.get("alphabet", []):
        add(a.get("name", ""), False)            # alphabet: never strip latin
    for n in pack.get("numbers", []):
        add(n.get("w", ""), non_latin)
    for v in pack.get("vocab", []):
        add(v.get("t", ""), non_latin)
    for x in pack.get("expressions", []):
        add(x.get("t", ""), non_latin)
    for x in pack.get("questions", []):
        add(x.get("t", ""), non_latin)
    for g in pack.get("grammar", []):
        add(g.get("ex") or g.get("topic", ""), non_latin)
    for c in pack.get("classifiers", []):
        add(c.get("ex") or c.get("c", ""), non_latin)
    for t in pack.get("pronunciation", []):
        add(t.get("ex") or t.get("sound", ""), non_latin)
    return sorted(out)


def http_json(url, body=None):
    data = json.dumps(body).encode("utf-8") if body is not None else None
    req = urllib.request.Request(
        url, data=data, headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.loads(r.read())


_voice_cache = {}


def pick_voices(mt, locale, gender, key, prefer=None):
    """Ranked list of (name, langCode) for this gender — best/preferred tier first.
    The caller falls through to the next voice when one renders silent (some
    Chirp3-HD voices return near-silence for bare vowels like Russian а/и/ы/э).
    [prefer] forces a tier to the front for whole-language voice consistency."""
    ck = (mt, gender, prefer)
    if ck in _voice_cache:
        return _voice_cache[ck]
    body = http_json(
        f"https://texttospeech.googleapis.com/v1/voices?key={key}&languageCode={locale}")
    want = "FEMALE" if gender == "f" else "MALE"
    voices = [v for v in body.get("voices", []) if v.get("ssmlGender") == want]

    def tier(name):
        n = name.lower()
        for i, t in enumerate(["chirp3", "studio", "neural2", "wavenet", "standard"]):
            if t in n:
                return -1 if (prefer and t == prefer) else i
        return 9
    voices.sort(key=lambda v: (
        0 if v["languageCodes"][0].lower() == locale.lower() else 1,
        tier(v["name"]), v["name"]))
    if not voices:
        raise RuntimeError(f"no {want} voice for {mt}")
    # One voice per TIER (best Chirp3, then Wavenet, Neural2, Standard...) so the
    # fallback actually changes voice TYPE — some Chirp3-HD voices won't speak bare
    # vowels (Russian а/и/ы/э) but Wavenet/Standard do.
    by_tier = {}
    for v in voices:
        t = tier(v["name"])
        if t not in by_tier:
            by_tier[t] = (v["name"], v["languageCodes"][0])
    ranked = [by_tier[t] for t in sorted(by_tier)]
    _voice_cache[ck] = ranked
    return ranked


def synth_wav(text, voice_name, voice_lang, key, as_chars=False, ipa=None):
    # ipa: force an exact pronunciation via SSML <phoneme> (e.g. English letter A = /eɪ/,
    # because say-as renders it as the open vowel "ah" on this voice).
    # as_chars: speak the text as individual letters (SSML say-as characters) so a
    # single letter is read by its proper letter-NAME in the voice's accent — e.g.
    # English "R" -> American "arr" (rhotic), not British "ah".
    if ipa:
        inp = {"ssml": f'<speak><phoneme alphabet="ipa" ph="{ipa}">{text}</phoneme></speak>'}
    elif as_chars:
        inp = {"ssml": f'<speak><say-as interpret-as="characters">{text}</say-as></speak>'}
    else:
        inp = {"text": text}
    body = {
        "input": inp,
        "voice": {"languageCode": voice_lang, "name": voice_name},
        "audioConfig": {"audioEncoding": "LINEAR16", "sampleRateHertz": 24000},
    }
    resp = http_json(
        f"https://texttospeech.googleapis.com/v1/text:synthesize?key={key}", body)
    return base64.b64decode(resp["audioContent"])


def wav_peak(wav_bytes, tmp):
    with open(tmp, "wb") as f:
        f.write(wav_bytes)
    try:
        with wave.open(tmp, "rb") as w:
            frames = w.readframes(w.getnframes())
        import array
        a = array.array("h")
        a.frombytes(frames[: len(frames) // 2 * 2])
        return max((abs(x) for x in a), default=0)
    except Exception:
        return 0


def trim_first_vowel(wav_bytes, tmp):
    """Keep only the first voiced segment of a WAV (cuts a doubled vowel down to a
    single one). Returns trimmed WAV bytes."""
    with open(tmp, "wb") as f:
        f.write(wav_bytes)
    w = wave.open(tmp, "rb")
    ch, sw, sr = w.getnchannels(), w.getsampwidth(), w.getframerate()
    fr = w.readframes(w.getnframes())
    w.close()
    a = array.array("h")
    a.frombytes(fr[: len(fr) // 2 * 2])
    F = int(0.02 * sr)

    def rms(i):
        s = a[i:i + F]
        return (sum(x * x for x in s) / max(1, len(s))) ** 0.5

    peak = max((rms(i) for i in range(0, max(1, len(a) - F), F)), default=0)
    thr = peak * 0.18
    start = next((i for i in range(0, max(1, len(a) - F), F) if rms(i) > thr), 0)
    end, low, i = len(a), 0, start
    while i < len(a) - F:
        if rms(i) < thr:
            low += 1
            if low >= 4:
                end = i - 2 * F
                break
        else:
            low = 0
        i += F
    out = a[max(0, start - F):min(len(a), end + F)]
    w2 = wave.open(tmp, "wb")
    w2.setnchannels(ch)
    w2.setsampwidth(sw)
    w2.setframerate(sr)
    w2.writeframes(out.tobytes())
    w2.close()
    with open(tmp, "rb") as f:
        return f.read()


def to_mp3(wav_path, mp3_path):
    subprocess.run(["ffmpeg", "-y", "-loglevel", "error", "-i", wav_path,
                    "-codec:a", "libmp3lame", "-b:a", "48k", mp3_path], check=True)


def main():
    lang = sys.argv[1]
    key = os.environ.get("KALAM_TTS_KEY")
    if not key and len(sys.argv) > 2:
        key = open(sys.argv[2]).read().strip()
    if not key:
        sys.exit("Need KALAM_TTS_KEY env or key file path arg")
    if lang not in LANGS:
        sys.exit(f"Unknown lang {lang}; add to LANGS")
    mt, locale = LANGS[lang]
    base = os.path.join("data", "lang_packs", lang)
    pack = json.load(open(os.path.join(base, f"{lang}.pack.json"), encoding="utf-8"))
    non_latin = pack.get("script", "").lower() != "latin"
    texts = spoken_texts(pack, non_latin)
    out_dir = os.path.join("app", "assets", "lang_packs", "audio", mt)
    os.makedirs(out_dir, exist_ok=True)
    tmp_wav = os.path.join(out_dir, "_tmp.wav")
    print(f"{lang}: {len(texts)} unique phrases x {len(GENDERS)} genders -> {out_dir}")

    prefer = PREFER_TIER.get(lang)
    dbl = DOUBLE_TRIM.get(lang, set())
    phon = PHONETIC.get(lang, {})
    sayas = SAYAS_CHARS.get(lang, set())
    ipa_map = PHONEME_IPA.get(lang, {})
    done = skipped = failed = 0
    for g in GENDERS:
        voices = pick_voices(mt, locale, g, key, prefer)[:4]  # best 4 tiers to try
        print(f"  [{g}] voices={[v[0] for v in voices]}")
        for t in texts:
            h = fnv1a(f"{mt}|{g}|{RATE}|{t}")
            mp3 = os.path.join(out_dir, f"{h}.mp3")
            if os.path.exists(mp3):
                skipped += 1
                continue
            # Bare vowels Chirp3 won't voice: synth the doubled form (which voices)
            # and trim to one vowel — keeps the whole language on ONE voice.
            if t in phon:
                synth_text = phon[t]      # louder phonetic spelling, real-text hash
            elif t in dbl:
                synth_text = t + t        # doubled so a short clip voices, then trimmed
            else:
                synth_text = t
            as_chars = t in sayas  # speak single letters by their proper letter-name
            ipa = ipa_map.get(t)   # exact IPA override (takes precedence over say-as)
            # ONE voice for the whole language (uniformity). NEVER fall to another
            # voice — instead retry the same voice patiently to ride out the cloud's
            # rate-limited near-silence (build-time, so we can wait).
            vname, vlang = voices[0]
            best, bestpk = None, -1
            for attempt in range(8):
                try:
                    wav = synth_wav(synth_text, vname, vlang, key, as_chars=as_chars, ipa=ipa)
                    pk = wav_peak(wav, tmp_wav)
                except Exception as e:
                    print(f"    ERR {t!r}: {e}")
                    time.sleep(1.5)
                    continue
                if pk > bestpk:
                    best, bestpk = wav, pk
                if pk >= MIN_PEAK:
                    break
                time.sleep(min(0.6 * (attempt + 1), 4.0))  # backoff
            time.sleep(THROTTLE)
            if best is None or bestpk < MIN_PEAK:
                failed += 1
                print(f"    FAILED loud synth: {t!r} (peak {bestpk})")
                continue
            if t in dbl and t not in phon:
                best = trim_first_vowel(best, tmp_wav)  # doubled -> single vowel
            with open(tmp_wav, "wb") as f:
                f.write(best)
            to_mp3(tmp_wav, mp3)
            done += 1
            if done % 25 == 0:
                print(f"    ...{done} rendered")
    if os.path.exists(tmp_wav):
        os.remove(tmp_wav)
    print(f"DONE {lang}: rendered={done} skipped={skipped} failed={failed}")


if __name__ == "__main__":
    main()
