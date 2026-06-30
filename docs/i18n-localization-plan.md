# Kalam localization (i18n) — make the whole app speak the user's language

**Goal (user vision):** Someone downloads Kalam, picks their own language + a language to
learn. The app KNOWS which one is theirs (native) and renders the entire UI — menus, labels,
buttons, instructions — AND the flashcard meanings in THAT native language. A Thai person
learning English sees everything in Thai; the English flashcards are explained in Thai.

## Two concepts (one already exists)
- **nativeLang** — the user's own language. Already chosen at first-run and persisted
  (`AppPrefs.nativeLang`); the app already reopens in it. **This is the "app language."**
- **targetLang** — what they're learning / translating to (the pack they open).
The whole feature is: *render everything in `nativeLang`.*

## Part A — UI string localization (menus, labels, buttons)
1. **Externalize strings.** Every hardcoded English UI string → a key in one catalog.
   Approach: a `lib/i18n/strings_en.dart` map (source of truth) + a `tr('key')` lookup, OR
   Flutter's built-in `gen-l10n` with `.arb` files. Recommend the simple bundled-JSON route
   to match our pack pipeline.
2. **Per-language string bundles.** `assets/i18n/<lang>.json` — the same keys, translated.
3. **Build-time translation (no runtime cost).** A tool (`tools/build_i18n.py`) machine-
   translates the English catalog → all 17 languages via Google Translate ONCE at build time,
   writes the JSON bundles. Matches the cost rule: zero per-user/runtime cost. ~20 brand/UI
   terms (Kalam, Quick Chat, Phone Link, Buddy-Pass, "Break it up") get a human-override list
   so MT doesn't mangle them.
4. **Load by nativeLang.** At startup, load `assets/i18n/<nativeLang>.json`; `tr('key')`
   returns the translated string, falling back to English if a key is missing.
5. **The partner exception (already a rule):** the Quick Chat partner mic button stays in the
   PARTNER's language, not the owner's — keep that.

## Part B — Flashcard meanings in the native language
Packs currently store an English gloss (`en`) + the target word. To show the meaning in the
learner's language:
- **Recommended — build-time pre-translation.** Extend `build_lang_pack.py` (or a new step)
  to translate each pack's English glosses into all 17 languages and store them, e.g.
  `glos: { th: "...", fr: "...", ... }` per card. The flashcard shows the gloss for
  `nativeLang`. Free, offline, instant; modest pack-size increase.
- Alternative — runtime ML Kit translate of the English gloss on device (free, offline if the
  model is present, but adds latency + needs the model). Pre-translation is cleaner.

So: Thai learner opens English flashcards → sees **English word + pronunciation + Thai meaning**.

## Part C — Layout/script polish
- **RTL** for Arabic UI (Flutter `Directionality` follows locale — mostly automatic, needs a
  pass).
- Font coverage for every script in UI text (the flashcard scripts already render fine).
- Number/date formatting per locale (minor).

## Phasing (this is a multi-day feature)
1. **Foundation:** externalize strings + `tr()` + the build-time MT tool + load by nativeLang.
   (Biggest piece — a mechanical pass over every screen.)
2. **Flashcard glosses:** pre-translate glosses into all languages; show in nativeLang.
3. **Polish:** RTL, fonts, human-override of brand terms, QA with native speakers per language.

## Why now vs later
The string-externalization pass touches every screen, so doing it before more UI work avoids
rework. The translation itself is cheap (build-time, bundled). Defer only the human-QA polish
to pre-launch (needs native reviewers — same reviewers can check the Arabic/Khmer packs).
