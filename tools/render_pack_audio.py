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
import json
import os
import re
import subprocess
import sys
import time
import wave
import base64
import urllib.request

GENDERS = ["m", "f"]
RATE = "1.0"
MIN_PEAK = 1500          # below this = degraded/silent synth -> retry
MAX_TRIES = 5
THROTTLE = 0.4           # seconds between cloud calls (stay under rate limits)
# lang code -> (mtCode, ttsLocale)
LANGS = {"th": ("th", "th-TH"), "ru": ("ru", "ru-RU"), "es-MX": ("es", "es-US")}
# Force ONE voice tier for a language (consistency). Russian: Chirp3-HD can't voice
# bare vowels а/и/ы/э, so mixing it with a Wavenet fallback sounds like two voices —
# use Wavenet for ALL of Russian so the whole alphabet is one consistent voice.
PREFER_TIER = {"ru": "wavenet"}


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
        f"https://texttospeech.googleapis.com/v1/voices?key={key}&languageCode={mt}")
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


def synth_wav(text, voice_name, voice_lang, key):
    body = {
        "input": {"text": text},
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
            best, bestpk, got = None, -1, False
            for (vname, vlang) in voices:  # fall to next voice if this one is silent
                for attempt in range(3):
                    try:
                        wav = synth_wav(t, vname, vlang, key)
                        pk = wav_peak(wav, tmp_wav)
                    except Exception as e:
                        print(f"    ERR {t!r}: {e}")
                        time.sleep(1.0)
                        continue
                    if pk > bestpk:
                        best, bestpk = wav, pk
                    if pk >= MIN_PEAK:
                        got = True
                        break
                    time.sleep(0.5)
                time.sleep(THROTTLE)
                if got:
                    break
                print(f"    voice {vname} silent for {t!r} (peak {bestpk}) -> next voice")
            if best is None or bestpk < MIN_PEAK:
                failed += 1
                print(f"    FAILED loud synth: {t!r} (peak {bestpk})")
                continue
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
