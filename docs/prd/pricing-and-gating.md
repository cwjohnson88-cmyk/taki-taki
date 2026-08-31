# Pricing & feature gating

## Problem

The app has no commercial model in the code. Every feature is open, every language is
usable, and any screen with an API key present spends real cloud money on behalf of a
user who has paid nothing. The tier spec (§3) describes Free / Tourist / Pro but was
never implemented, and its hard rule — *offline tiers never call a cloud engine, even
when connected* — is currently violated on every screen.

Separately, the free tier is worse than it needs to be for reasons that are bugs rather
than decisions: downloaded native-speaker audio is never played, and Learn returns blank
cards instead of an explanation.

## Solution

Two independent axes, deliberately not a ladder:

- **What you own** — your own language plus **2 you choose**, free forever and fully
  offline. More languages are **$3.69 each**, one-time, and stay offline-only.
- **What it can do** — a **$9.99/month** pass switches the online/AI experience on for
  the languages you already own. It never grants a language.

Plus two purchases that exist because their costs are shaped differently:

- **Seminar day pass — $14.99/day.** Unlimited talking for one day. One host pays;
  unlimited phones join, listen and translate locally for free.
- **Desktop Pro — one-time licence, bring-your-own API keys.** Schools and businesses
  run their own cloud account, so they cost us nothing per hour.

A traveller pays the monthly fee only for the weeks they actually travel, and keeps a
genuinely useful free app the rest of the time.

## User stories

- As a tourist, I want three languages free and fully offline, so that the app is
  worth keeping on my phone between trips.
- As a tourist about to travel, I want to switch on live AI translation for one month,
  so that I pay for the good version only while I need it.
- As a seminar host, I want one flat payment for the day, so that I can fold it into
  what I charge my group without watching a meter.
- As a seminar attendee, I want to join and understand for free, so that nobody in the
  room has to buy anything.
- As a heavy user, I want to keep working past my included hours, so that I am never
  cut off mid-conversation in a foreign country.
- As a school, I want a one-time desktop licence on our own cloud account, so that our
  costs are ours to control.

## Prices

| SKU | Price | Type |
|---|---|---|
| Extra language pack | **$3.69** | one-time, per language |
| Online/AI pass | **$9.99/month** | auto-renewing, 3-day free trial |
| Seminar host day pass | **$14.99/day** | consumable, unlimited talking that day |
| Overage top-up | at cost + store fee | consumable, see below |
| Desktop Pro | one-time (TBD) | licence only, BYO keys |

## Gating

**Free — everything that works without our cloud.** All 11 features are visible.

| Feature | Free | With the monthly pass |
|---|---|---|
| Quick Chat | on-device ASR + ML Kit MT + native audio | cloud ASR, Gemini gendered MT, cloud voices |
| Flashcards / Number Lab | full, with **native-speaker audio, offline** | Gemini number readings |
| Camera | on-device OCR (Latin + bundled Tesseract scripts) | Cloud Vision: live non-Latin, auto-detect |
| Message | text | voice notes |
| Saved | full | — |
| Phone Link | tap-to-talk | hands-free |
| Seminar | **join + listen, free and offline** | hosting = **day pass** (not the subscription) |
| Listen / Ambient | restart-loop recognizer | continuous streaming + slang |
| Learn | phrasebook only | AI lessons |
| Interpreter | — | full (has no offline path) |

**Locked languages** appear in every picker, greyed and un-tappable. Deliberately
visible: seeing the full list is what tells a traveller the app covers their
destination.

## Modules

**Exists (built during grilling):**
- `lib/entitlements/entitlements.dart` — flat capability set. `owns(code)`,
  `cloudFor(code)`, free-slot arithmetic.
- `lib/app_prefs.dart` — persistence; `realEntitlements` (what was bought) vs
  `entitlements` (what is allowed now); the `unlockEverythingForTesting` switch.
  **Cloud enforcement lives in the key getters** — `googleApiKey` etc. return `''`
  without entitlement, so all ~25 "is a key present?" call sites obey automatically.
- `lib/ui/free_languages_screen.dart` — claim your 2 free languages.
- `takiLanguageSheet` — greys locked languages.

**New:**
- `lib/store/store_screen.dart` — the missing path to buy anything. Lists languages
  (owned / free-slot / $3.69), the monthly pass, and the seminar day pass.
- `lib/store/billing.dart` — thin wrapper over `in_app_purchase`. Interface:
  `products()`, `buy(id)`, `restore()`, `Stream<PurchaseUpdate> updates`. One place
  that knows about stores; everything else reads `Entitlements`.
- `lib/entitlements/usage_meter.dart` — counts streamed cloud-STT minutes.
  `minutesThisPeriod`, `remaining`, `record(Duration)`. Drives the soft cap.
- `lib/ui/seminar_pass_screen.dart` — buy/see today's host pass.

**Modified:**
- `seminar_screen.dart` — host gate becomes "has a day pass", not "has a key".
- `main.dart` — pass `Entitlements` into the pipeline predicates.
- `google_cloud_tts.dart` / every `HybridSynthesizer` site — **the native-audio fix**.

## Decisions

1. **Own language + 2 free, forever, offline.** Not a trial, no expiry. The spec's
   "Free must be genuinely good or it fails as a differentiator."
2. **The subscription never grants a language.** It enhances what you own. Prevents the
   pass from cannibalising pack sales, and keeps "what I own" stable when it lapses.
3. **Packs are offline-only without the pass**, and cost nothing to serve (static files
   on Hugging Face) — near-pure margin.
4. **Free gets the native-speaker audio.** Fixing the bug costs nothing to serve and is
   the single biggest quality jump available to the free tier. The subscription then
   sells *live conversation*, not recorded words.
5. **Seminar hosting is a day pass, never part of the subscription** — even for
   subscribers. Hosting is hours of continuous recognition serving a whole room; one
   person's occasional chats are not comparable. At the verified $0.016/min a 6-hour day
   costs $5.76 in recognition alone, so it cannot live inside $9.99/month.
6. **$14.99/day for unlimited talking.** Nets ~$12.74 after the store's 15%, profitable
   through **13.3 hours** of continuous talking (10.9 h even at a 30% store fee) — so no
   realistic seminar day, including an all-day camp, can lose money. A host with 15 people
   recovers it at ~$1 each. Raised from $9.99 once the real rates were checked: that only
   covered 8.8 hours and went negative on a long day at the 30% fee.
7. **Listeners are free and unlimited.** They translate locally; they cost nothing. This
   is the growth loop — every attendee installs the app to join.
8. **150 included cloud minutes/month, NOT 600.** An active minute costs ~$0.04-0.08 all
   in (recognition + synthesis + translation), against $8.49 net — so break-even is
   100-220 minutes. A 600-minute allowance would have cost $23-50 to serve a user who
   actually spent it, three to six times what they paid. A typical traveller uses 30-60
   minutes a MONTH, so 150 is a runaway backstop rather than a ration.
9. **The monthly price stays $9.99.** The subscription was never underpriced — the
   ALLOWANCE was mispriced. A normal trip (60 min) costs $2.31-5.01 to serve and nets
   $3.50-6.20. $9.99 is also a far easier yes at an airport than $14.99, and a price can
   be raised later while lowering one after launch is painful.
10. **Soft cap, then at-cost top-ups.** Past the included allowance the user is warned
   and offered more time rather than being cut off. ⚠️ It cannot be *literally* at cost:
   the stores take 15–30% and do not support metered billing. Top-ups are fixed
   consumables priced at cost plus the store's fee, and the copy must say exactly that.
   Claiming "at cost" while charging more is the kind of thing that draws complaints.
11. **3-day trial.** Long enough to prove itself on a real outing, too short to cover a
   whole trip.
12. **Desktop Pro is BYO-key.** The licence sells the software; the customer's cloud
    account pays for their usage. Zero marginal cost to us.
13. **15% store commission assumed** (Apple/Google small-business programmes, under
    $1M/year). At 30% the day pass margin roughly halves — recheck before launch.

## Testing

- `entitlements_test.dart` — the rules. Subscribing never grants a language; owning
  without subscribing never reaches the cloud. **Already passing.**
- `cloud_gating_test.dart` — keys come back empty without entitlement, and the
  free-slot cap cannot be exceeded. **Already passing.**
- New: usage meter accumulates and resets on the period boundary; the soft cap fires
  once, not per utterance.
- New: a purchase failure leaves entitlements untouched (no half-granted state).
- Manual: with `unlockEverythingForTesting = false` and cleared data — claim 2 free
  languages, confirm the rest go grey, confirm flashcards play native audio offline
  with no key, confirm Interpreter shows its upgrade state rather than failing.

## Out of scope

- **Tourist as a separate tier.** The spec's three-tier ladder collapses to Free +
  à-la-carte + one pass. Domain packs (dining/medical) can be added later as products.
- **Our own accounts or backend.** Entitlements are local, validated against the store.
  No login, nothing to run.
- **Family/multi-device sharing** beyond what the stores give for free.
- **Regional pricing.** Store defaults at launch.
- **Refunds** — handled entirely by Apple and Google.
- **Ads**, at any tier.

---

## Cloud rates — checked 2026-08-12

| Engine | Rate | Status |
|---|---|---|
| Speech-to-Text V2 | **$0.016/min** (volume tiers to $0.004) | ✅ verified |
| Text-to-Speech Chirp3-HD | **$10 / 1M chars** | ✅ verified |
| Cloud Translation (standard NMT) | **$20-80 / 1M chars** | ⚠️ **NOT verified** |
| Gemini (gendered MT) | — | ⚠️ not verified |

**The translation rate is the biggest open number** — it is the difference between a
100-minute and a 220-minute break-even, and it is the largest single cost per active
minute. Confirm it before launch.

⚠️ Also unconfirmed: which store commission tier applies. Everything above assumes **15%**
(Apple/Google small-business programmes, under $1M/year). At 30% the day pass still clears
10.9 hours, but the monthly allowance would need to drop to ~120.

**Engine risk:** Gemini models are retired on a schedule (`gemini-2.0-flash` and `-lite`
already shut down). `lib/pipeline/adapters/gemini_models.dart` holds a fallback cascade so a
retirement degrades to the next model instead of taking gendered translation — a paid
feature — offline. Do not reintroduce a hardcoded model id.
