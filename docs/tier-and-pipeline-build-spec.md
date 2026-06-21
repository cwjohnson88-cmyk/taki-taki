# Translation App — Tier System & Pipeline Build Spec

**Status:** build-ready spec for the tier/monetization/pipeline layer. Derived from the Master Spec (Parts 1–3) plus the engine-placement and vendor decisions made during planning.

**Scope of this document:** the Free / Tourist / Pro tier model, per-stage engine placement (cloud vs on-device), the slang gradient, the entitlement/pack model, the pre-trip pack loop, and the paired-app growth loop. **Out of scope here:** Bluetooth routing internals, full conversation-mode UX, and backend account plumbing (referenced only where tiers depend on them).

---

## 1. Architecture principles (these constrain everything below)

1. **Hybrid, auto-switched by connectivity.** Every stage has an online path and an offline path. The app selects per-turn based on connectivity and tier, transparently to the user.
2. **Provider abstraction layer.** Each pipeline stage (ASR, MT, slang-LLM, TTS, OCR) sits behind a stable interface. Concrete vendors are config-selected and swappable. No vendor SDK types leak past its adapter. This is mandatory — the vendor landscape moves monthly and we must be able to swap without touching call sites.
3. **Text is the privacy firewall.** Everything downstream of ASR operates on text. Where ASR runs on-device, raw audio never leaves the device. Prefer on-device ASR even when online for the privacy posture; fall back to cloud ASR for accuracy only when configured.
4. **Tiers gate access, not model size.** All users run the *same* on-device engine. Tiers gate which language packs, conversation modes, and cloud capabilities are unlocked. Do **not** ship different-sized on-device models per tier.
5. **Offline tiers cost ~zero to serve.** Free and Tourist run entirely on-device. Only Pro (cloud path) incurs marginal cost. Pricing for Pro must be calibrated to the cloud bill; Tourist is pure-margin content gating.

---

## 2. Pipeline stages & engine placement

Each stage is an interface with an `online` and `offline` implementation. Vendor names are **defaults to validate at integration time**, not hard commitments.

| Stage | Interface | Offline impl (default) | Online impl (default) | Notes |
|---|---|---|---|---|
| ASR | `SpeechRecognizer` | Whisper-family / NVIDIA Canary (self-host) or platform recognizer | ElevenLabs Scribe v2 Realtime / AssemblyAI Universal-3 / Deepgram Nova-3 | Pick online vendor on multilingual WER for target pairs, not English WER. Code-switching matters. |
| MT (fast path) | `Translator` | Google ML Kit on-device (dynamic packs) | Google Cloud Translation (LLM mode) / DeepL (EU pairs) | ML Kit packs map 1:1 to the à-la-carte SKU model. DeepL has a native formal/informal toggle for EU langs. |
| Slang / register | `RegisterEngine` | On-device LLM (Gemini Nano / Gemma) where device supports it; else curated pack data | Cloud LLM (default Claude), behind the provider interface | Off the live critical path. Online path is the rich differentiator. Implemented as a prompt: register + dialect (e.g. "casual, Mexico-City street"). |
| TTS | `Synthesizer` | Kokoro / platform TTS | Cartesia Sonic / ElevenLabs Flash | On-device TTS is viable as a default, not just fallback. Cloud TTS reserved for premium/voice-preservation voices. |
| OCR (camera) | `TextRecognizer` | Google ML Kit text recognition + translation | (cloud optional) | On-device on all axes. Offline travel use case. |

**Connectivity / tier selection logic (per turn):**

```
selectPath(stage, hasConnectivity, tier, userPref):
    if stage == OCR:                      return OFFLINE          # always on-device
    if not hasConnectivity:               return OFFLINE          # works on a plane
    if tier == FREE or tier == TOURIST:   return OFFLINE          # offline tiers never use cloud
    if tier == PRO:
        if stage == ASR and userPref.privacyMode: return OFFLINE  # text-firewall posture
        return ONLINE                                              # full fluency for Pro
```

Key consequence: **Free and Tourist never call a cloud engine**, even when connected. That is what makes them zero-marginal-cost and keeps the privacy story clean. Connectivity for those tiers is used only to **refresh packs** (see §5), never to translate.

---

## 3. Tiers

### 3.1 Free — the hook (fully offline)
- **Languages:** user's language + 2 included languages.
- **Translation:** on-device, full quality in included languages. Not crippled — Free must be genuinely good or it fails as a differentiator.
- **Slang:** curated offline slang (refreshed via pack updates) + on-device register adjustment on capable devices. See gradient §4.
- **Conversation modes:** take-turns (walkie-talkie) + split mode, on any earbuds. Camera OCR (offline).
- **Transcripts:** on-device only.
- **Cost to serve:** ~zero.

### 3.2 Tourist — offline breadth (fully offline)
- **Everything in Free, plus:**
- **Languages/packs:** additional languages and domain packs — dining, medical, directions, **offline emergency phrase quick-access**.
- **Slang:** same on-device engine, broader situational vernacular per pack.
- **Pack discovery:** destination-based pack suggestions (the pre-trip loop, §5).
- **Cost to serve:** ~zero — this is content gating, pure margin.
- **Purchase shape (open knob):** one-time unlock vs. pack bundle — see §8.

### 3.3 Pro — the complete experience (online + all offline as fallback)
- **Everything in Tourist, plus:**
- **Online path unlocked:** cloud ASR + cloud slang-LLM + cloud TTS = full fluency, dialect/register control, real-time.
- **Languages:** all languages, full pack library.
- **Conversation modes:** ambient/Overhear, **paired-app real-time two-way**, Practice & Pronounce with pronunciation scoring.
- **Transcripts:** optional cloud sync.
- **Optional:** voice character preservation (gated behind biometric-consent flow — see §7).
- **Cost to serve:** real (cloud) — price calibrated to cover it.

### 3.4 Entitlement model
Express entitlements as a flat capability set resolved at runtime, not as inheritance of "bigger model":

```
Entitlements {
    includedLanguages: [LangCode]      # free pair + any owned packs
    ownedPacks:        [PackId]        # à-la-carte, attach to ANY tier
    cloudEnabled:      Bool            # true only for Pro
    modes:             Set<Mode>       # take-turns, split, ambient, paired, practice
    transcriptSync:    Bool
    voiceCloning:      Bool            # requires consent record
}
```

À-la-carte packs (§6) mutate `ownedPacks` regardless of tier — a Free user can buy a single language without upgrading.

---

## 4. The slang gradient (written into the tiers)

Four levels of register quality, ascending. The tier determines the ceiling a user can reach:

1. **Baked slang** — static data shipped in a pack. Only as fresh as the last pack version. (Floor for any offline pack.)
2. **Refreshed curated slang** — pack data that updates when the device has connectivity. **Free + Tourist.**
3. **On-device register rewriting** — live tone/register adjustment via on-device LLM, on devices that can run it (flagship-Android-fragmented; degrade gracefully to level 2 elsewhere). **Free + Tourist on capable hardware.**
4. **Cloud LLM register control** — full, real-time dialect + register control ("formal" vs "Mexico-City street"). **Pro only.**

Design rule: Free delivers a good casual-register *offline* experience (levels 2–3). Pro is the **only** place a user gets live, dialect-aware richness (level 4). The gap between level 3 and level 4 is the visible reason to upgrade — keep it visible, do not let offline creep up to feel identical to online.

---

## 5. Pre-trip pack loop (critical timing constraint)

**The constraint:** a traveler abroad with no data **cannot buy or download a pack**. The moment of need is the moment of no-connectivity. Therefore the entire offline-monetization loop must convert **before departure**.

**Flow:**

```
1. Detect destination          (calendar event / flight ticket / explicit "where are you going?")
2. While CONNECTED:            prompt "Get the <Destination> pack before you fly"
3. Purchase + download pack     (requires connectivity — block/queue gracefully if offline)
4. Abroad, OFFLINE:            pack works fully on-device
5. Periodically WHEN CONNECTED: silently refresh pack (slang freshness, level 2)
```

**Implementation requirements:**
- Pack download must complete and be verified **before** the user is likely to lose connectivity. Surface download size and a clear "ready for offline use" state.
- Never gate an *already-owned* pack behind connectivity. Owned + downloaded = always available offline.
- The "refresh when connected" job is background, non-blocking, and must never make the app feel online-dependent.
- Emergency phrases (Tourist) must be available offline **without** requiring a purchase prompt at point of need.

This loop is the Free→Tourist conversion engine. Treat its timing as a first-class product requirement, not a nicety.

---

## 6. À-la-carte packs & the growth loop

**À-la-carte language packs:** individual languages purchasable as one-off SKUs, attaching to `ownedPacks` on any tier. Maps directly onto ML Kit's dynamic per-language packs. A Free user buying one language for one trip is a valid, encouraged micro-purchase.

**Guest pass (paired-app growth loop, Pro feature):**

```
1. Pro user starts a paired-app session, invites a second person (QR / share link)
2. Invited person installs app → joins the live session FREE in the moment (guest pass)
3. They experience the premium two-way mode exactly at the moment of need
4. After the session: prompt to keep the app / convert
```

- Paired-app **near each other** runs over local peer-to-peer (no relay) → nearly free to serve. Paired-app **remote** uses cloud relay (~15–20% of connections also need TURN) → real cost, Pro-gated.
- Because local pairing is cheap, a taste of paired mode via guest pass is low-cost to offer and is the primary acquisition mechanic. Send **translated text** between phones over the data channel; each phone runs its own TTS.

---

## 7. Caveats the build must honor

- **"Completely offline" needs an asterisk.** Translation runs offline; slang *freshness* requires periodic connectivity to pull pack updates. Never market or assume permanent air-gapped freshness. Copy framing: "works offline, updates when connected." (Bonus: fully on-device operation is the strongest privacy claim — under Apple's rule, on-device data is not "collected.")
- **On-device register is device-fragmented.** Capability-detect; degrade to refreshed curated slang where the on-device LLM can't run. Never hard-require it.
- **Vendor specifics are unvalidated defaults.** Every vendor in §2 must be re-validated against current capability/pricing and against *our own target-language test audio* before procurement. Do not hardcode model strings, prices, or vendor assumptions outside the adapter layer.
- **Voice cloning is biometric data.** If "voice character preservation" ships, it requires an explicit, logged consent flow (GDPR / Illinois BIPA). Recommend deferring to v2.

---

## 8. Open knobs (do not guess — set at launch)

These are intentionally unspecified; nothing above depends on resolving them:
- Free vs paid entry (default assumption here: Free entry, on-device, zero-cost-to-serve).
- Which two languages are the Free included pair (set from target market).
- Tourist as one-time unlock vs. pack bundle vs. subscription.
- Pro price point (calibrate to cloud cost-per-active-user) and whether Pro gets a free trial.
- Guest-pass duration / limits before conversion prompt.
- Cross-platform framework (Flutter vs React Native) — note the heavy native audio/Bluetooth/ML layer is written natively either way.

---

## 9. Suggested build order (tier/pipeline layer)

1. Provider abstraction interfaces (§2) + offline implementations (ML Kit MT, on-device ASR, platform/Kokoro TTS, ML Kit OCR).
2. Free tier end-to-end: take-turns + split, included languages, on-device pipeline, on-device transcripts.
3. Pack system: download/verify/refresh lifecycle, `ownedPacks` entitlement, à-la-carte purchase.
4. Tourist tier: domain/emergency packs + the pre-trip destination loop (§5).
5. Slang gradient: curated pack slang (level 2) → on-device register adjustment with capability detection (level 3).
6. Pro tier: cloud path behind the abstraction (online ASR/MT/slang-LLM/TTS), connectivity auto-switch, cloud register control (level 4).
7. Paired-app real-time mode + guest-pass growth loop (§6).
8. Practice & Pronounce, transcript sync, optional voice preservation (with consent flow).
