# Translation App — Project Context (CLAUDE.md)

Durable context for anyone (human or Claude) working in this repo. Read this first, then
the two specs in `docs/`. The specs are the **source of truth**; this file summarizes the
non-negotiables and points back to them.

- **`docs/tier-and-pipeline-build-spec.md`** — tiers (Free/Tourist/Pro), per-stage engine
  placement, slang gradient, packs, pre-trip loop, paired-app growth loop.
- **`docs/take-turns-core-build-spec.md`** — build-order step 1: the half-duplex
  take-turns conversation loop (turn state machine, streaming pipeline contract, audio
  routing, UI contract).

---

## What this is

A near-real-time **voice translation app**: speak in one language, the app recognizes →
translates → speaks the other person's language. Built as a hybrid online/offline pipeline
behind swappable provider adapters, with a Free/Tourist/Pro tier model layered on top.

**Framework: Flutter** (matches the Sounds Good app's stack — Flutter + native code for the
heavy audio/Bluetooth/ML layer). The Flutter project lives in `app/`. The native
audio/Bluetooth/ML layer is written natively per platform either way (see specs §8 open knobs).

---

## The five architecture principles (from the tier spec §1 — these constrain everything)

1. **Hybrid, auto-switched by connectivity.** Every pipeline stage has an online path and an
   offline path. The app picks per-turn based on connectivity + tier, transparently to the user.
2. **Provider abstraction layer.** Every engine (ASR, MT, slang-LLM, TTS, OCR) sits behind a
   stable interface. Vendors are config-selected and swappable. **No vendor SDK type leaks past
   its adapter.** The vendor landscape moves monthly — we must swap without touching call sites.
3. **Text is the privacy firewall.** Everything downstream of ASR operates on text. Where ASR
   runs on-device, raw audio never leaves the device. Prefer on-device ASR even when online for
   the privacy posture; fall back to cloud ASR only when configured.
4. **Tiers gate access, not model size.** All users run the *same* on-device engine. Tiers gate
   which language packs, conversation modes, and cloud capabilities unlock. **Do not ship
   different-sized on-device models per tier.**
5. **Offline tiers cost ~zero to serve.** Free and Tourist run entirely on-device and never call
   a cloud engine (connectivity is used only to refresh packs). Only Pro (cloud path) incurs
   marginal cost; price Pro to the cloud bill. Tourist is pure-margin content gating.

---

## Build order (do NOT jump ahead)

Step 1 is the foundation; everything else layers on **behind the same interfaces**:

1. **Take-turns core first** — prove the streaming `ASR → MT → TTS` half-duplex loop on
   any earbuds + phone. Online-first, behind the abstraction interfaces. (← current step)
2. **Then, behind those same interfaces, layer on:**
   - **Offline paths** — swap online adapters for on-device implementations (ML Kit MT,
     on-device ASR, platform/Kokoro TTS, ML Kit OCR). No call-site changes.
   - **The slang-LLM / register pass** — wraps the `Translator`/`RegisterEngine`. It is
     **NOT on the live critical path** (it adds seconds; belongs to Practice mode / optional
     polish, never the live turn loop).
   - **Other conversation modes** — split / device-split / ambient / paired — reuse this
     pipeline with different audio routing.
   - **Tier gating** — entitlements gate access to packs/modes/cloud; resolved at runtime as
     a flat capability set, not model-size inheritance.

If a task tempts you to put any of the above *inside* step 1's critical path, stop — it goes
behind an interface and layers on later.

---

## Guardrails (hard rules)

- **Never hardcode vendor model strings, prices, or SDK types outside an adapter.** Vendor
  names in the specs are *unvalidated defaults to validate at integration time*, not commitments.
  Anything vendor-specific lives inside that vendor's adapter and nowhere else.
- **Build online-first, but always behind the interfaces** so the offline implementation drops
  in later with zero call-site changes. The interface is the contract; impls are swappable.
- **ASK ME before selecting any vendor**, and **ASK ME before changing the framework.** Do not
  wire a real vendor SDK or switch frameworks on your own initiative.
- **Half-duplex is correct, not a limitation.** Do not engineer simultaneous (full-duplex)
  interpretation in the take-turns core. Exactly one audio route is live at a time.
- **Recording indicator is a compliance requirement** — it must be visible whenever the mic is
  capturing. Not optional, not cosmetic.
- **Nothing is persisted by default** beyond the on-screen session transcript. Saved transcripts
  / cloud sync are later, consented features. Voice cloning is biometric data → explicit logged
  consent flow (GDPR / Illinois BIPA); defer to v2.

---

## Repo layout

```
translation-app/
├── CLAUDE.md                 # this file
├── .gitignore
├── docs/                     # source-of-truth specs
│   ├── tier-and-pipeline-build-spec.md
│   └── take-turns-core-build-spec.md
└── app/                      # Flutter project
    └── lib/
        ├── pipeline/         # provider abstraction interfaces (stage contracts)
        │   └── adapters/     # online-first adapter STUBS (no real vendor wired yet)
        ├── audio/            # AudioRoute controller — enforces half-duplex invariant
        ├── turn/             # turn state machine (IDLE→CAPTURING→TRANSLATING→SPEAKING)
        └── ui/               # take-turns UI shell
```

---

## Chosen engines (free path — user decision 2026-06-20)

All free, no API keys, no bill — also the Free/Tourist-tier foundation. Each lives ONLY
inside its adapter; the cloud path drops in behind the same interfaces later.
- **ASR:** **platform speech recognizer** via `speech_to_text` (DEFAULT). Free, real-time,
  gives live partials, owns the OS mic itself. `onDevice:false` for now so it works out of
  the box (free but may use network); TODO prefer `onDevice:true` once the on-device model
  is detected. The `SpeechRecognizer` interface is now `start(lang)`+`finish()`+`cancel()`
  — the recognizer owns its audio source (no audio stream threaded through the app).
  - ⛔ **On-device Whisper (`whisper_ggml_plus`) SHELVED:** accurate but ran **~100s for a
    ~5s clip** on the user's Redmi (prebuilt native lib far too slow; `tiny` ≈ `base`). Kept
    as `offline_speech_recognizer.dart` behind the same interface for capable hardware /
    future use, but NOT the default.
- **MT:** Google ML Kit on-device (`google_mlkit_translation`). ⚠️ Android/iOS only — won't
  run on Windows/Linux desktop; test offline MT on Android.
- **TTS:** platform TTS via `flutter_tts`.
- **Mic capture:** `record` package (used only by the shelved Whisper adapter now;
  the platform recognizer captures internally).

### Interface deviation from the spec (documented, intentional)
The spec's `Synthesizer` returned `Stream<AudioChunk>`. That assumes *we* play the bytes —
true for cloud TTS, false for on-device engines that play audio themselves. Changed to
`Stream<SynthEvent>` (`SynthStarted` = TTFA signal, `SynthCompleted`), which fits both
paths. Intent (TTFA, streaming-ready) preserved. See `pipeline/pipeline_events.dart`.

## Current status

- ✅ Repo initialized, specs saved to `docs/`, this file written.
- ✅ Step 1 scaffold + platform runners (`android`/`ios`/`windows`, org `co.translationapp`).
  Mic + network permissions added.
- ✅ Pipeline IMPLEMENTED behind the interfaces: platform-recognizer ASR (live partials),
  ML Kit MT, flutter_tts, and the full `TurnMachine` orchestration (ASR→MT→TTS, barge-in,
  recognizer-auto-end OR user-stop, error/empty-speech handling, half-duplex via `AudioRoute`).
- ✅ `flutter analyze` clean; 7 tests pass (half-duplex invariant + full-turn orchestration
  with fakes + graceful-failure + language-swap).
- ✅ VERIFIED + PERF-TUNED ON REAL DEVICE (Redmi, Android 16): full take-turns loop is
  near-real-time. Measured recognized→spoken latency ~**410–460 ms every turn** (MT
  ~120–180 ms via cached ML Kit translators; TTS first-audio the rest). Beats the spec's
  p50 ≤ ~1s. Live partials show while speaking.
  - Perf fixes applied: cache ML Kit translators across turns (was recreating/closing per
    turn); pre-warm MT (dummy translate) + TTS in prepare(); TTS warm-up must speak a real
    token in EVERY session language (per-voice cold start ~2s — warming only one left the
    first turn that spoke the other language slow). Latency logs: `[latency]` in TurnMachine.
- 🔎 Device debugging recipe: build `flutter build apk --debug`; `adb push` APK to
  `/sdcard/Download/` (MIUI blocks `flutter run` install: INSTALL_FAILED_USER_RESTRICTED);
  user side-loads. Logs: `adb logcat -s flutter:V` (Tee-Object writes UTF-16 — strip nulls
  with `tr -d '\000'` before grep). Markers: `[TurnMachine]`, `[ASR]`.
- ✅ Language selection (#2): `lib/languages.dart` is the SINGLE SOURCE OF TRUTH — each
  `AppLanguage` carries `mtCode` (ML Kit), `ttsLocale`, `sttLocale`; adapters resolve locales
  via `languageFor(code)` (no per-adapter maps). Tappable pickers in the direction bar;
  `setMyLang/setTheirLang` keep the pair distinct and re-prepare engines. Regional variants
  (e.g. Spanish (Spain) `es` vs Spanish (Latin America) `es-MX`) share one MT model but use
  different accent locales for ASR/TTS. Thai (`th`) + LatAm Spanish added. 12 tests pass.
- ✅ First-run owner-language pick + persistence (`app_prefs.dart`, `first_run_screen.dart`),
  default **English ⇄ Thai**. App always reopens in the owner's language.
- ✅ Camera OCR (ML Kit) SHIPPED: photograph text → recognize → translate into your
  language. `ImageTextRecognizer` interface + `MlKitTextRecognizer` (Latin/CJK/Devanagari) +
  `RoutingTextRecognizer` (routes by `OcrScript`). Capture via `image_picker`. UI
  `ocr_screen.dart`, opened from take-turns app-bar camera icon.
- ✅ Thai OCR WORKING via VENDORED Tesseract: `flutter_tesseract_ocr` 0.4.31 is vendored at
  `app/third_party/flutter_tesseract_ocr` (path dep) with its `android/build.gradle` PATCHED
  (removed the package's `buildscript{}` AGP-classpath block + `jcenter` → that was the NPE).
  It's a Java plugin; native `tesseract4android-release.aar` (14 MB) is bundled and loads on
  Android 16. `analysis_options.yaml` excludes `third_party/**`. Verified end-to-end on
  device (Thai sign → English).
  - Gibberish: Tesseract reads the WHOLE frame and CONFIDENTLY misreads non-target regions
    (English/transliteration/icons) as Thai. Verified on device: garbage words score 80–96,
    same as real text (93–97) — so **confidence/HOCR filtering does NOT work** (a tried HOCR
    pass also joined Thai's 1-char word fragments with spaces → "alphabet soup"). FIX:
    **crop-to-text** via `image_cropper` (UCrop; activity registered in AndroidManifest) — the
    OCR flow now pickImage → cropImage → recognize, so only the selected words are read. Plus
    `tidyOcrText()` drops blank/pure-symbol lines. Real signs are cleaner than screenshots.
  - FUTURE (user idea): scrape YouTube/Thai-teaching sources for Thai-font text samples to
    build a custom OCR dataset — Thai's font diversity breaks generic `tha` data. Differentiator.
  - FUTURE: auto-crop / live ROI overlay so the user doesn't crop manually each time.
- ✅ Verified Thai PHRASEBOOK + data pipeline: human-checked phrase pairs take priority over
  MT (the answer to weak offline Thai — see Translation-quality finding below). Source of
  truth `data/phrasebook/phrases.csv` → `tools/build_phrasebook.py` → bundled asset
  `app/assets/phrasebook/phrasebook.json`. App: `lib/phrasebook/` (loader + fuzzy
  `phraseSimilarity` matcher) + `PhrasebookTranslator` decorator (verified-first, ML Kit
  fallback) wired in main.dart. Only `status: verified` rows are used. Seed = 32 phrases
  (22 verified). Grow per `data/phrasebook/README.md` (Tatoeba/OPUS/scrape → review →
  verify). Particles are gendered (seed uses male ครับ).

### Translation-quality finding (2026-06-21) — why the phrasebook exists
Offline Thai MT is weak and there's no good offline fix: ML Kit is mediocre; tested OPUS-MT
(via HF router, opus-mt-en-mul + th-en) and it's no better / sometimes dangerous ("allergic
to peanuts" → "avillic and a wooden town"); NLLB would be good but is CC-BY-NC (non-commercial)
+ ~900 MB. So: (1) verified phrasebook for the phrases that matter, (2) cloud hybrid for the
long tail (NEXT — user chose Google Cloud Translation; needs a free API key; ASK/guide when
wiring), (3) custom fine-tuned Thai model = future, needs the dataset first. HF token lives in
`C:\Users\cwjoh\.claude\skills\generate-image\keys.env` (used for the OPUS probe).

- ⏭️ NEXT: cloud hybrid translator (Google Cloud Translation) — online for quality, ML Kit
  offline fallback, behind the existing `online_translator.dart` slot.
- ⏭️ LATER: (#3) UX polish — hold-to-talk, repeat/slower; (#4) strict on-device privacy.
- 🔧 Samsung Galaxy A42 5G (SM-A426U, Android 13, serial R5CR80QPNRR) now authorized —
  `adb -s R5CR80QPNRR install -r <apk>` installs directly (no MIUI gate like the Redmi).
- ⏭️ Cloud (online) adapters still stubs (`pipeline/adapters/online_*`) — wire when Pro
  tier lands (ASK before selecting cloud vendors).
- git: initial commit `dd489b9` (take-turns core); language selection committed after.

## Desktop Pro (Windows) — Counter Mode (Phase 1 DONE 2026-07-21)

Business edition in progress (plan: memory project_taki_desktop_pro). Working today:
`flutter build windows --release` (needs `nuget.exe` on PATH; bundle lands in
`build/windows/x64/plugin_install/` — copy over `runner/Release/`; that redirect works
around whisper_ggml_plus's ggml install()ing to Program Files).
⚠️ DEPLOY GOTCHA (cost hours once): the real Dart code is `plugin_install/data/app.so`.
You MUST copy the WHOLE bundle INCLUDING the `data/` folder — `cp -rf plugin_install/*
runner/Release/`. A plain `cp plugin_install/*` (no `-r`) silently SKIPS `data/`, so the
app keeps running STALE Dart from `runner/Release/data/app.so` and NONE of your changes
take effect (you'll debug ghosts). Just run `app/build_windows.sh` — it builds + stages
correctly and prints the two `app.so` timestamps so you can confirm they match. Desktop hosts Phone Link
over the LAN via `LanPeerLink` (pure dart:io TCP + UDP beacon :47810, no plugins;
`CompositePeerLink` lets phones see Nearby phones AND computers in one list). Desktop
advertises as the machine hostname; `TAKI_AUTOHOST=1` auto-opens hosting (test hook).
Keyless desktops send outbound text with `{'raw':1,'sl':...}` and the RECEIVING phone
translates locally; clerk replies via the desktop-only "Type to talk" row. VERIFIED with a
real Redmi⇄Windows session both directions (text→phone speaks; phone voice→desktop speaks).
Known desktop limits (Phase 2): hold-to-talk uses the legacy Windows recognizer (jumbled –
Whisper planned; its native code already compiles on Windows), hands-free needs a cloud key.
Offline MT spike PASSED: MADLAD-400-3B int8 (2.8GB, Apache) at desktop/spike/ — convert
with transformers<5 ONLY (v5 silently corrupts the weights).
