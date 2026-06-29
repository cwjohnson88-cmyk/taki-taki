# Scope: Bundled Offline Engine (true device-independent offline)

**Question:** should Kalam ship its own offline speech engine so offline voice works
on any phone, independent of the phone's installed packs (which proved unreliable:
MIUI blocks the download UI, Google offers no Latin-American Spanish offline pack,
gender often unavailable)?

Researched 2026-06-28. TL;DR: **viable, and uniquely valuable for Thai** — recommend
a small Phase-1 trial before committing.

---

## What already works offline today (don't rebuild these)
- **Translation (MT):** Google ML Kit on-device — downloads each language model once
  while online (~30–50 MB/lang), then fully offline. Already integrated; now
  background-downloads + fails gracefully.
- **Text-to-speech (TTS):** device `flutter_tts` — works offline; quality/gender vary
  by phone (just improved: prefer on-device voice + pitch-nudge for gender).
- **Typed fallback ("Type instead"):** type → ML Kit MT → device TTS. Universal, no
  downloads. This is the dependable offline path regardless of anything below.

## The ONE real gap: offline speech RECOGNITION (ASR)
The phone's recognizer is the weak link — pack availability is OS-controlled,
MIUI hides it, no Latin-American Spanish, instant-fails with no model. **This is the
only piece worth bundling.** (Whisper was tried and shelved: ~100 s/phrase on the
Redmi — unusable.)

---

## Engine choice: sherpa-onnx (k2-fsa)
Unified offline ASR + TTS + VAD, onnxruntime, **Apache-2.0**, official `sherpa_onnx`
Flutter package, cross-platform (Android/iOS).
- **Real-time on phones:** Zipformer streaming RTF ~0.03–0.05 (≈20–30× faster than
  real-time), <1–2% battery/hr, ~200 ms latency. Solves the Whisper speed problem.
- **⭐ Has a Thai ASR model** (`sherpa-onnx-zipformer-thai-2024-06-20`). Google does
  NOT offer offline Thai recognition — so this is a genuine differentiator for the
  user's SE-Asia travel (and a sellable feature).
- Also: en, es, fr, de, ru, hi, zh, ja, ko, pt, it, nl, ar, etc. (covers the pair set).
- (Vosk was the alternative — 20+ langs, ~50 MB models, but **no official Thai** (only
  a community CommonVoice model). sherpa-onnx wins on Thai + unified TTS.)

## Model selection (decided 2026-06-28)
Per-language Zipformer offline models exist for **English** (gigaspeech) and **Thai**
(zipformer-thai-2024-06-20) — fast (RTF ~0.03-0.05) — but there is **NO dedicated
Spanish offline Zipformer** and no en+es combo. To cover Spanish AND be maximally
thorough, Phase 1 uses **Whisper (multilingual) via sherpa-onnx** — ONE model covers
en + es + th + ~100 languages offline. Trade-off = Whisper is slower than Zipformer
(non-streaming; use Silero VAD to segment utterances, fits turn-based Quick Chat).
IMPORTANT: this is NOT the old shelved Whisper (that was the unoptimized `whisper_ggml`
package at ~100s/clip on the Redmi) — sherpa-onnx runs Whisper via onnxruntime + int8,
far faster. Use **whisper base.int8** (~80-150MB) or **tiny.int8** (~40MB) for speed.
⚠️ FIRST DEVICE TEST = the Whisper speed gate on the Redmi (Mediatek). If too slow:
fall back to per-language Zipformer for en+th (fast) and a separate/community model for
es, OR Whisper tiny. Bonus: Whisper multilingual ALSO gives offline spoken-language-ID
(the "name the language" feature) for free, and covers future languages with no new ASR
model — only their MT pack + phrasebook needed.

## Sizes (the app-size question)
- **Engine native libs in the APK:** ~15–30 MB (onnxruntime + sherpa, per ABI; smaller
  with per-ABI splits). One-time APK growth.
- **Per-language ASR model (Zipformer int8):** ~80 MB (encoder 68 + decoder 11 + joiner
  3), **downloaded on demand** (one-time, online), stored on device — NOT bundled in
  the APK (bundling all langs would be 100s of MB).
- Optional per-language TTS (VITS) model: ~30–60 MB each (only if we replace device TTS).
- So: APK +~20 MB; each offline language ≈ 80 MB (ASR) + 40 MB (MT, already) on device.
  ~5 travel languages ≈ ~0.6 GB device storage. Reasonable for a travel app.

---

## Broader applicability (why it's worth more than Quick Chat)
sherpa-onnx is a unified offline speech stack (ASR + TTS + VAD + spoken-language-ID +
diarization). Beyond Quick Chat it would upgrade offline across the app:
- **Offline ASR for ALL voice modes** — Listen, Interpreter, Phone Link/Seminar,
  Learn/Practice "Say it", Message voice notes are currently cloud-only (dead offline).
- **Offline neural TTS** (VITS/Piper) — consistent, gendered, higher-quality read-aloud
  everywhere; replaces the patchy device flutter_tts.
- **Spoken-language-ID (offline)** — delivers the deferred "name the language you don't
  recognize" feature AND more reliable auto-detect/auto-switch in Listen + Interpreter
  (where Google cloud auto-detect was unreliable).
- **VAD** — consistent endpointing across all mic features (fixes "cuts off too early /
  waits too long", online and offline).
- **(Bonus) speaker diarization** — future Interpreter/Seminar speaker labeling.
- Does NOT help Camera/OCR (vision, separate stack).

## Two scope options
**A. ASR-only (recommended).** Bundle sherpa-onnx for *recognition* only; keep ML Kit
MT + device TTS. Solves the actual gap (incl. Thai). Smallest footprint + effort.

**B. ASR + TTS.** Also use sherpa-onnx VITS for consistent, gendered offline voices
(fixes the device-TTS gender/quality variance). +~40 MB/lang + more work. Do later if
the device-TTS gender-nudge isn't good enough.

## Work involved (Option A)
1. Add `sherpa_onnx` (Android + iOS native config; iOS may need manual compilation).
2. Per-language **model download manager**: download/store/verify/delete, with a small
   "offline languages" UI (download the packs you'll travel with).
3. Wrap sherpa-onnx streaming recognizer + Silero VAD as a `SpeechRecognizer`
   (partials → `AsrPartial`, endpoint → `AsrFinal`) — drops into the existing interface.
4. Slot it into `HybridSpeechRecognizer` as the offline tier (preferred over the phone
   recognizer when its model is present).
5. Per-language real-world testing (accuracy in noise/accents, endpointing).

**Estimate:** ~1 week for Phase 1 (one language, end-to-end, on-device verified), then
incremental per language. Option B adds a few days.

## Risks / honest caveats
- **Small-model accuracy** < cloud, esp. noisy/accented/fast speech. Fine for "get needs
  met"; not cloud-grade. (Online still uses cloud for best quality.)
- **Thai model quality unverified** — exists, but must be tested on real speech before
  trusting it.
- **iOS build friction** (manual native compilation reported).
- **Maintenance:** native dep + per-language model upkeep.
- App size / storage growth (mitigated by on-demand download).

---

## Recommendation
**Worth a Phase-1 trial, not a blind full commit.** Rationale: it's the only way to get
offline voice that doesn't depend on the phone's packs, and **offline Thai recognition
is something even Google doesn't offer** — a real travel benefit and a sellable
differentiator. But small-model accuracy and Thai quality are unproven, so:

1. **Phase 1 (≈1 wk):** integrate sherpa-onnx ASR for **English + Thai** only, on-demand
   model download, behind the existing interface. Verify on the Redmi + Samsung:
   real-world accuracy, latency, size, battery.
2. **Decision gate:** if Thai/English offline accuracy is "good enough to get needs met,"
   expand to the rest of the travel languages (+ optionally Option B TTS). If not, stop —
   we've spent only a week and **"Type instead" remains the universal offline fallback.**
3. Regardless: keep online (cloud) as the primary, best-quality path.

Sources: sherpa-onnx (github.com/k2-fsa/sherpa-onnx), `sherpa_onnx` on pub.dev,
k2-fsa.github.io/sherpa/onnx, alphacephei.com/vosk/models.
