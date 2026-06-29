# Flashcard / pack audio pipeline (READ BEFORE ADDING A LANGUAGE)

How Kalam's flashcard audio works, the exact steps to add a new language, and the
hard-won gotchas that cost a lot of debugging. Follow this and a new language will have
the same instant, offline, single-voice playback as Thai/Spanish/Russian.

## The model

Flashcard text is **fixed and finite**, so we PRE-RENDER every clip once at build time and
**bundle the MP3s** in the app. At runtime `GoogleCloudTts.speak()` resolves audio in this
order:

1. **Bundled MP3** — `assets/lang_packs/audio/<mtCode>/<hash>.mp3`. Instant, fully offline,
   needs no key/cloud, build-validated loud. This is the normal path for flashcards.
2. **On-device cache** — a clip synthesized + cached earlier (`files/tts_cache/<hash>.wav`).
3. **Live cloud synth** — only if not bundled/cached and online (then cached).
4. **Device TTS (flutter_tts)** — last resort when offline + not bundled. ⚠️ Its default
   voice is usually FEMALE — if you hear a female voice offline, a clip ISN'T bundled
   (almost always a hash/coverage bug, see gotchas).

`<hash>` = FNV-1a 64-bit of `"<mtCode>|<g>|<rate>|<cleanedText>"` where g is `m`/`f`,
rate is `1.0`. The app (`GoogleCloudTts._stableHash` / `_loadBundled`) and the renderer
(`tools/render_pack_audio.py`) MUST compute the identical string + hash, or the bundle
never matches.

## Adding a new language `<code>` (full checklist)

1. **Content**: create `data/lang_packs/<code>/` CSVs + `meta.json` (with `pronLabel` and,
   if the language has a gendered/cases quirk, `grammarLabel`). See `language-pack-spec.md`.
2. **Bulk translation**: `python tools/import_corpus.py <code>` (OPUS-Tatoeba pairs).
3. **Build the pack**: `python tools/build_lang_pack.py <code>` → `<code>.pack.json`
   (mirrored to `E:\Language Packs`). Copy it to `app/assets/lang_packs/<code>.pack.json`.
4. **Add to pubspec** (`app/pubspec.yaml`): the pack file line
   `- assets/lang_packs/<code>.pack.json` AND the audio dir `- assets/lang_packs/audio/<mt>/`.
5. **Render audio**: `python tools/render_pack_audio.py <code>` (needs the Google key —
   see "key" below). Adds the language to `LANGS` (mtCode + ttsLocale) first.
6. **Build + verify** (see verification). `flutter clean` if you changed/added assets.

The Google key for rendering: pull it transiently from the device, NEVER commit/print it:
`adb -s <serial> exec-out run-as co.translationapp.translation_app cat
shared_prefs/FlutterSharedPreferences.xml` → extract `flutter.google_api_key` → pass via
`KALAM_TTS_KEY` env. Delete the temp file after.

## Gotchas (each of these cost real debugging — don't relearn them)

1. **Unsigned hash.** Dart ints are signed; `toRadixString(16)` on a high-bit-set value
   yields `"-1905..."` which never matches the renderer's unsigned filename. `_stableHash`
   emits unsigned hex via a hi/lo split to match Python's `format(h,'x')`. If you touch
   either hash, keep them byte-identical. Symptom of breaking it: ~half of clips play the
   device (female) voice offline / cloud-synth online.
2. **Text cleaning must match.** Dart `_clean` and Python `clean` must be identical:
   strip `(parentheticals)`, turn `/` into a comma-pause (never read "slash"), and for
   NON-Latin scripts strip stray Latin — EXCEPT alphabet names are spoken verbatim
   (`stripLatin:false`). A mismatch → different hash → bundle miss.
3. **ONE voice per language, NO cross-voice fallback.** The renderer uses `voices[0]` and
   RETRIES THE SAME VOICE (patient backoff) instead of falling to a different voice — a
   fallback mixes two speakers in one alphabet ("different people on some cards"). Rate-
   limited silence is transient; retry rides it out.
4. **Chirp3-HD can't voice bare vowels** (Russian а/и/ы/э come back near-silent on every
   Chirp3 voice). Fix: `DOUBLE_TRIM` synthesizes the DOUBLED form (which voices) on the
   SAME Chirp3 voice, then trims to the first single vowel. Keeps the language on one voice.
   Add a language's problem letters to `DOUBLE_TRIM` if you hear silent vowels.
5. **Rate-limiting returns near-silent audio.** The renderer measures peak and rejects
   anything below `MIN_PEAK` (1500), retrying; it throttles between calls. The app likewise
   never caches a silent synth and re-synths a silent cached clip. Don't bulk-prefetch at
   runtime — it trips the rate limit (we removed it; the bundle replaces it).
6. **Flutter asset staleness.** New files in an already-globbed asset dir aren't always
   picked up incrementally, and `AssetManifest.bin` can go stale (a bundled file fails to
   load). When you change/add audio, do `flutter clean` before the release build.
7. **`adb install -r` doesn't restart a running app** — you'll test stale code. Always
   `adb shell am force-stop co.translationapp.translation_app` before relaunching to test.
8. **Short clips & rapid taps.** Play via the normal MediaPlayer (NOT SoundPool — it played
   silently here). A play-generation token makes the newest tap win; a temp-file rotation
   avoids overwriting the file being played.

## Verifying a language

- **Coverage**: every spoken text (both genders) has a bundled mp3 (compare the app's
  cleaned texts → hashes → files).
- **In the APK**: `unzip -l app-debug.apk | grep "audio/<mt>/.*mp3"` count == disk count.
- **On device, OFFLINE** (airplane mode, force-stop first): tap through every section and
  confirm logcat shows `BUNDLED` for each tap (never `DEVICE path` / "not cached").
- Pitch (F0) is a weak check — autocorrelation octave-errors on these tiny clips. The
  render log ("zero voice fallbacks") + on-device `BUNDLED` logs are the ground truth.

## Voice choice per language

Default is Chirp3-HD (newest, most uniform/natural). Keep one voice per gender per
language. `PREFER_TIER` can force a tier; `DOUBLE_TRIM` handles a voice's bare-vowel gaps.
Both genders are rendered so the app can follow the user's gender setting.
