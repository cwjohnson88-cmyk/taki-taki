#!/usr/bin/env python3
"""Pre-render flashcard audio for a language GOOGLE CLOUD HAS NO VOICE FOR, using
the same Meta MMS on-device model the app falls back to at runtime.

WHY THIS EXISTS: render_pack_audio.py speaks through Google Cloud TTS, which has
no voice for Khmer (km) or Persian (fa) — so those languages shipped with
`audio: false` and their flashcards were silent, a card you could read but never
hear. But the app ALREADY carries an MMS voice for them (sherpa-onnx, the
`mms_tts_store` models). Rendering those same clips at build time means the audio
travels in the downloadable pack — instant, offline, no 114 MB model download on
the user's phone just to hear a flashcard.

The output is byte-compatible with the Google renderer: MP3s named
<fnv1a(mtCode|gender|1.0|text)>.mp3 in app/assets/lang_packs/audio/<mtCode>/, so
GoogleCloudTts._loadBundled finds them by the exact same lookup. MMS has ONE
voice (no gender), so each clip is written under BOTH the m and f hash — whichever
the speaker's gender asks for, the file is there.

Usage:
    python tools/render_pack_audio_mms.py km
    python tools/render_pack_audio_mms.py fa

Requires: sherpa-onnx (pip), ffmpeg on PATH, and the MMS model downloaded to the
scratchpad (the script fetches it once if absent).
"""
import importlib.util
import json
import os
import subprocess
import sys
import wave

# Reuse the Google renderer's text selection and hash so the clip filenames and
# the set of phrases match EXACTLY — a divergence here means the app looks up a
# hash this script never wrote, and the card is silent again.
_spec = importlib.util.spec_from_file_location(
    "rg", os.path.join(os.path.dirname(__file__), "render_pack_audio.py"))
_rg = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_rg)

# lang code -> (mtCode, MMS iso code). Mirrors mms_tts_store.dart's _isoFor.
LANGS = {"km": ("km", "khm"), "fa": ("fa", "fas")}

MMS_BASE = ("https://huggingface.co/willwade/"
            "mms-tts-multilingual-models-onnx/resolve/main")
MIN_PEAK = 0.05  # MMS is float [-1,1]; below this = a dud synth, skip it


def _model_dir(iso):
    d = os.path.join(os.environ.get("MMS_CACHE", ".mms_cache"), iso)
    os.makedirs(d, exist_ok=True)
    return d


def _fetch(iso):
    """Download model.onnx + tokens.txt once."""
    import urllib.request
    d = _model_dir(iso)
    for name in ("model.onnx", "tokens.txt"):
        dest = os.path.join(d, name)
        if os.path.exists(dest) and os.path.getsize(dest) > 0:
            continue
        url = f"{MMS_BASE}/{iso}/{name}"
        print(f"  fetching {name} …")
        urllib.request.urlretrieve(url, dest)
    return d


def _tts(iso):
    import sherpa_onnx
    d = _fetch(iso)
    cfg = sherpa_onnx.OfflineTtsConfig(
        model=sherpa_onnx.OfflineTtsModelConfig(
            vits=sherpa_onnx.OfflineTtsVitsModelConfig(
                model=os.path.join(d, "model.onnx"),
                tokens=os.path.join(d, "tokens.txt"),
            ),
            num_threads=2,
        ),
    )
    return sherpa_onnx.OfflineTts(cfg)


def _write_wav(samples, rate, path):
    import array
    ints = array.array(
        "h", (max(-32768, min(32767, int(s * 32767))) for s in samples))
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(ints.tobytes())


def _to_mp3(wav_path, mp3_path):
    subprocess.run(
        ["ffmpeg", "-y", "-loglevel", "error", "-i", wav_path, "-codec:a",
         "libmp3lame", "-qscale:a", "4", mp3_path],
        check=True)


def main():
    if len(sys.argv) < 2 or sys.argv[1] not in LANGS:
        sys.exit(f"usage: {sys.argv[0]} <{'|'.join(LANGS)}>")
    lang = sys.argv[1]
    mt, iso = LANGS[lang]

    pack = json.load(open(f"data/lang_packs/{lang}/{lang}.pack.json",
                          encoding="utf-8"))
    non_latin = pack.get("script", "").lower() != "latin"
    texts = sorted(_rg.spoken_texts(pack, non_latin))

    out_dir = os.path.join("app", "assets", "lang_packs", "audio", mt)
    os.makedirs(out_dir, exist_ok=True)
    tmp_wav = os.path.join(out_dir, "_mms_tmp.wav")

    print(f"{lang}: {len(texts)} phrases via MMS '{iso}' -> {out_dir}")
    tts = _tts(iso)

    done = skipped = failed = 0
    for t in texts:
        # One voice, but the app may ask for either gender — write both hashes.
        hashes = [_rg.fnv1a(f"{mt}|{g}|{_rg.RATE}|{t}") for g in _rg.GENDERS]
        mp3s = [os.path.join(out_dir, f"{h}.mp3") for h in hashes]
        if all(os.path.exists(m) for m in mp3s):
            skipped += 1
            continue
        try:
            a = tts.generate(t, sid=0, speed=1.0)
            peak = max((abs(x) for x in a.samples), default=0.0)
            if peak < MIN_PEAK:
                failed += 1
                print(f"    SILENT (peak {peak:.3f}): {t!r}")
                continue
            _write_wav(a.samples, a.sample_rate, tmp_wav)
            # Render once, copy to the second gender's filename — identical audio.
            _to_mp3(tmp_wav, mp3s[0])
            if len(mp3s) > 1:
                import shutil
                shutil.copyfile(mp3s[0], mp3s[1])
            done += 1
            if done % 25 == 0:
                print(f"    …{done} rendered")
        except Exception as e:
            failed += 1
            print(f"    ERR {t!r}: {e}")

    if os.path.exists(tmp_wav):
        os.remove(tmp_wav)
    print(f"DONE {lang}: rendered={done} skipped={skipped} failed={failed}")
    if done and failed == 0:
        print("  -> now flip \"audio\": true in "
              f"data/lang_packs/{lang}/{lang}.pack.json and rebuild the pack.")


if __name__ == "__main__":
    main()
