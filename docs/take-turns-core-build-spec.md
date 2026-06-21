# Translation App — Take-Turns Core Build Spec

**Status:** build-ready spec for **build-order step 1** — the core "walkie-talkie" conversation loop, online first.

**Companion to:** `tier-and-pipeline-build-spec.md`. That document gates this one (tiers, packs, offline paths) and sits *on top of* it. **This** spec is the foundation: prove the streaming `ASR → MT → TTS` loop on any earbuds + phone, as half-duplex take-turns, before any other mode or tier logic is built.

**Scope:** the turn state machine, the streaming pipeline contract, audio routing for take-turns, and the on-screen transcript/controls. **Out of scope:** offline path, the slang-LLM register pass, all other conversation modes (split / device-split / ambient / paired), Bluetooth LE Audio routing, and tier gating. Each of those drops in *behind the interfaces defined here* later.

---

## 1. What this mode is (and isn't)

Take-turns is the **half-duplex** core: one person taps/holds to talk, the app recognizes → translates → speaks the other person's language, then the other person takes their turn. It is the most reliable mode and works on **any** earbuds + phone because it never needs simultaneous mic+stereo or two independent radios.

The short pause between turns is **correct**, not a compromise — do not try to engineer simultaneous interpretation here. Target a *smooth turn-taking feel* (~sub-second per turn), not magical full-duplex.

**Build online-first**, but behind the abstraction interfaces (§3) so the offline implementations drop in later with no call-site changes.

---

## 2. Turn state machine (half-duplex — one audio route at a time)

```
        ┌─────────────────────────────────────────────┐
        │                    IDLE                       │  ← ready for either direction
        └───────────────┬──────────────────────────────┘
                        │ user starts turn (tap/hold) OR auto VAD onset
                        ▼
        ┌──────────────────────────────────────────────┐
        │  CAPTURING  (mic open, streaming ASR partials) │  → emit partial transcript to UI live
        └───────────────┬──────────────────────────────┘
                        │ turn end (release/tap) OR VAD end-of-speech
                        ▼
        ┌──────────────────────────────────────────────┐
        │  TRANSLATING (MT on stable ASR text)          │  → emit translated text to UI
        └───────────────┬──────────────────────────────┘
                        │ first TTS audio chunk ready
                        ▼
        ┌──────────────────────────────────────────────┐
        │  SPEAKING  (stream TTS to output route)        │  → playback to listener
        └───────────────┬──────────────────────────────┘
                        │ playback complete OR barge-in cancel
                        ▼
                     back to IDLE
```

Invariants:
- **Exactly one audio route is live at a time.** While `SPEAKING`, the capture mic is not opening a new turn. A new turn request during `SPEAKING` either queues or cancels playback (barge-in) — pick cancel-on-barge-in for responsiveness.
- A **turn** carries `{ direction, sourceLang, targetLang }`. Direction is set per turn (see §4).
- Any state can transition to `IDLE` on error/cancel (see §6).

---

## 3. Pipeline contract (streaming)

Reuse the interfaces from the tier spec. For the live path, every stage must stream.

```
interface SpeechRecognizer {
    // emits partial hypotheses as audio arrives, then a final
    start(audioStream, sourceLang) -> Stream<Partial|Final>
    cancel()
}

interface Translator {
    // v1: translate on ASR Final. Optimization (later): translate stable prefixes.
    translate(text, sourceLang, targetLang) -> Stream<Partial|Final>
}

interface Synthesizer {
    // emit audio chunks; first chunk should arrive fast (TTFA is the metric that matters)
    speak(textStream|text, targetLang, voice) -> Stream<AudioChunk>
    stop()
}
```

**Streaming tactics (in priority order):**
1. **ASR partials → live transcript.** Show recognized text on screen as the person speaks (first partial within ~300ms).
2. **Stream TTS playback.** Begin audio on the first chunk; do not wait for full synthesis. Time-to-first-audio is the perceived-latency lever.
3. **(Optimization, defer to v1.1) Prefix translation.** Start MT on stable ASR prefixes before the speaker finishes. v1 may translate on ASR `Final` for simplicity — leave the interface streaming-ready so this is a drop-in later.

**Latency budget (live path, good connection):** ASR ~150–300ms + MT ~50ms + TTS TTFA ~75–300ms ≈ **0.5–1s end-to-end**. The slang-LLM pass is **not** on this path — it adds seconds and belongs to Practice mode / an optional polish pass, never the live loop.

**Online-first vendor defaults** (behind the adapters, validate at integration): ASR = Scribe v2 Realtime / AssemblyAI Universal-3 / Deepgram Nova-3; MT = Google Cloud Translation / DeepL; TTS = Cartesia Sonic / ElevenLabs Flash.

---

## 4. Audio routing & direction (v1)

Keep v1 deliberately simple; the route sits behind an abstraction so richer routing arrives later.

- **Input:** phone mic (or earbud mic via the platform communication-audio / HFP mode when earbuds are the active device).
- **Output:** phone speaker or the user's earbud(s).
- **Direction control:** explicit per-turn — a two-way toggle ("my language ⇄ their language") or two talk buttons. Optionally auto-detect via language ID on the captured audio, but **default to explicit language selection for the session** to avoid mis-detection; auto-detect is an enhancement.
- **Route switching is per turn**, never simultaneous (half-duplex invariant). Implement a single `AudioRoute` controller that owns mic/speaker acquisition and guarantees only one direction is live.

Do not design any v1 path that needs mic + stereo output at once, or one earbud per person — those are physically impossible on classic Bluetooth and belong to later LE-Audio work.

---

## 5. UI contract

- **Tap/hold-to-talk control**, clearly tied to the current direction.
- **Dual live transcript** on screen: both the recognized source text and the translated target text, updating live. Exportable later (transcripts feature).
- **"Who's speaking which language" indicator** — unambiguous at a glance.
- **Mid-turn quick controls:** repeat, slower (re-play last TTS at reduced rate). "Explain that" is later.
- **Recording indicator** visible whenever the mic is capturing (privacy/compliance requirement — see Master Spec Part 3).
- Transient translation only in v1 — **nothing persisted by default** beyond the on-screen session transcript (lowest legal risk; saved transcripts are a later, consented feature).

---

## 6. Errors & edge cases

- **No speech / silence timeout** in `CAPTURING` → return to `IDLE` with a gentle prompt.
- **Network failure mid-turn** (online-first) → fail gracefully with a clear message and a retry; this is exactly why the pipeline is behind interfaces (offline fallback lands later). Never hang in `TRANSLATING`/`SPEAKING`.
- **Mic permission denied** → degrade gracefully, explain why the mic is needed, offer a settings deep-link. Do not crash or dead-end.
- **Barge-in** (new turn requested while `SPEAKING`) → cancel playback, start the new turn.
- **Language mis-set** → make switching the session's source/target languages a one-tap action.

---

## 7. Acceptance criteria

- End-to-end p50 turn latency ≤ ~1s on a good connection; live transcript first partial ≤ ~300ms.
- Works with (a) phone mic + phone speaker and (b) any paired Bluetooth earbuds via communication-audio mode.
- Half-duplex invariant never violated — no two audio routes live simultaneously; barge-in cancels cleanly.
- Direction is always visually unambiguous; switching languages is one tap.
- Recording indicator present during capture; mic-denied path degrades gracefully.
- All three stages run **through the abstraction interfaces** — swapping a vendor touches only its adapter.

---

## 8. Why this is step 1

Everything else depends on this loop existing and being clean: the slang/register toggle wraps the `Translator`/`RegisterEngine`; offline mode swaps the implementations behind these same interfaces; split / ambient / paired modes reuse this pipeline with different audio routing; tiers gate access to it. Build it small, correct, and abstracted, and the rest of the roadmap drops onto it.
