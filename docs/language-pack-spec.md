# Language Pack — structure, contents, and build pipeline

How a "language pack" is defined, what it contains, how it's built, downloaded, and
used. Design first (this doc), then build the infrastructure, then scale the list of
languages. Drafted 2026-06-28.

> **Adding a language? Also read [flashcard-audio-pipeline.md](flashcard-audio-pipeline.md)** —
> the full per-language audio recipe (pre-rendered bundled MP3s) + the hard-won gotchas
> (unsigned hash, one-voice-no-fallback, bare-vowel doubling, offline verification).

---

## What a pack is

A **language pack** is everything needed to use one language **fully offline** plus the
learning content for it. Packs are the unit of the free/paid model
([[project_kalam_brand_design]] monetization): on first run the user gets their HOME
language + ONE other free; more are purchased. Cloud (online) features are the separate
full-version/subscription unlock.

Two roles (same format, different required parts):
- **Home pack** (the user's own language, free): TTS voice + UI localization + the
  SOURCE side of the phrasebook. Does NOT need alphabet/number flashcards (they know it).
- **Target pack** (a language they're learning/traveling with — 1 free, rest paid): the
  FULL kit below.

---

## Contents of a target pack

1. **Speech recognition (ASR)** — a dedicated offline model for that language
   (sherpa-onnx). Dedicated > multilingual: more accurate + smaller (~80–160 MB).
2. **Translation (MT)** — Google ML Kit on-device model (downloaded via ML Kit, ~30–50 MB).
3. **Text-to-speech (TTS)** — offline voice (device now; sherpa-onnx neural VITS later)
   + online Chirp3-HD when the cloud is unlocked.
4. **Phrasebook** — curated, traveler/expat-focused: greetings, courtesy, emergencies,
   directions, transport, food & restaurant, **money & shopping**, accommodation,
   health/pharmacy, social/small-talk, and **slang/colloquialisms**. Verified, gendered,
   with pronunciation (romanization). This is the quality differentiator.
5. **Alphabet flashcards** — EVERY letter/character: the glyph, its name, how to say it
   (romanization), audio, and an example word + meaning. (User requirement.)
6. **Number flashcards** — enough to count and handle money: 0–20, tens (30…90), 100,
   1,000, 10,000 (+ language-appropriate units, e.g. Thai หมื่น/แสน/ล้าน), each with the
   word, pronunciation, audio; plus core money phrases ("how much?", "too expensive",
   "the bill", currency).
7. **Core vocab decks** — themed word flashcards beyond set phrases: food, places,
   time/days, family, body, colors, common verbs, common adjectives. Builds real
   vocabulary. Same card shape as alphabet/numbers (word + pronunciation + audio + example).
8. **Survival / emergency mini-kit** — an always-offline, one-tap set of the
   highest-stakes lines: medical & allergies, police/embassy, "I'm lost", dietary
   needs, "call a doctor", basic directions. Curated subset flagged from the phrasebook
   so it's instantly reachable.
9. **Culture & etiquette notes** — short per-language tips: greetings/bowing/tipping,
   taboos, formality levels, gestures — so users communicate appropriately, not just
   literally.
10. **Pronunciation / tones guide** — a short guide to the sound system (e.g. Thai's 5
    tones, Spanish rolled R) with audio drills, so users are actually understood.
11. **Language-specific sections** — features unique to a language. For **Thai**:
    **classifiers** (ลักษณนาม / measure words) — Thai requires a specific classifier when
    counting a noun (noun + number + classifier, e.g. น้ำ สอง ขวด = "two bottles of water").
    A strong list of the most common ones (`classifiers.csv`: classifier, pronunciation,
    used_for, example, example_en) ships in the Thai pack. Other languages add their own
    (e.g. CJK counters, gendered articles) as needed.
12. **Manifest/metadata** — code, name, native name, script, version, byte sizes, and
    which parts are included, for the download UI + updates.

---

## Data formats (source → built)

Authoring is human-friendly CSV per language under `data/lang_packs/<code>/`; a build
script compiles to one JSON pack the app downloads.

```
data/lang_packs/th/
  phrases.csv      # category, en, target, pronunciation, gender, formality, status, survival
  alphabet.csv     # glyph, name, pronunciation, example_word, example_meaning
  numbers.csv      # value, word, pronunciation, note
  vocab.csv        # deck, en, target, pronunciation, example   (themed word decks)
  culture.csv      # topic, tip                                  (etiquette notes)
  pronunciation.csv# sound, description, example_word, example_pron  (+ tones)
  meta.yaml        # name, nativeName, script, asrModelId, mtCode, version
  # Survival kit = phrases.csv rows flagged survival=1 (no separate file).
```

Built pack JSON (`<code>.pack.json`):
```jsonc
{
  "code": "th", "name": "Thai", "nativeName": "ไทย", "script": "thai", "version": 1,
  "mtCode": "th",
  "asr": { "id": "zipformer-thai-2024-06-20", "files": [{ "name": "...", "url": "...", "bytes": 0, "sha256": "..." }] },
  "phrasebook": [ { "cat": "money", "en": "How much is this?", "t": "อันนี้เท่าไหร่", "pron": "an-née tâo-rài", "g": "n" } ],
  "alphabet": [ { "c": "ก", "name": "ก ไก่", "pron": "gɔɔ gài", "ex": { "w": "ไก่", "m": "chicken" } } ],
  "numbers": [ { "v": 1, "w": "หนึ่ง", "pron": "nèung" } ]
}
```

Pronunciation/audio: pronunciation is authored (romanization); audio is generated by the
app's TTS at view time (no need to ship audio files), so packs stay text-light apart from
the ASR model.

---

## Build pipeline

1. Author CSVs per language (seed from Tatoeba/OPUS/wiktionary + human review; slang from
   curated lists). `status: verified` rows only ship (existing phrasebook rule).
2. `tools/build_lang_pack.py <code>` → validates + emits `<code>.pack.json`.
3. Host the small JSON (bundled or CDN) + reference the ASR model files (k2-fsa/HF URLs)
   in the manifest. MT model is pulled by ML Kit on demand.
4. App: download manifest → ASR model files + JSON data → store under app support →
   register the pack as installed.

---

## App integration (infrastructure to build)

- `LanguagePack` model + `LanguagePackStore` (generalizes today's `OfflineModelStore`):
  list available / installed, download w/ progress, verify, delete, version-check.
- ASR: per-language dedicated model selected by the recognizer worker (Whisper stays as
  the fallback for languages without a dedicated model yet).
- Phrasebook: loader reads the installed pack's phrasebook (replaces the single bundled
  en/th seed); verified-first translation already wired.
- **Learn → Flashcards**: new alphabet + numbers card decks driven by the pack data
  (tap a card → glyph/number + name + pronunciation + "hear it" via TTS + example).
- Entitlements (later): home + 1 free; others gated to purchased. Cloud = separate unlock.

---

## Build order

1. **Pack format + infra** (LanguagePack/Store, manifest, download/install/registry).
2. **Flesh out ONE pack as the template** — Thai: rich traveler phrasebook + slang +
   full alphabet + numbers — get it ACCURATE; this proves the format end-to-end.
3. **Flashcards UI** (alphabet + numbers decks) in Learn.
4. **Dedicated ASR per language** (Thai first — accuracy), Whisper fallback otherwise.
5. **Scale**: replicate the CSV→pack pipeline across the language list.

Sizing reminder: a user downloads only their packs (~80–160 MB ASR + ~40 MB MT + tiny
JSON each), NOT everything. The 320 MB on the dev phone is all-languages-at-once testing.
