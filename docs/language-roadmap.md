# Kalam language roadmap (the 15 we're building, in order)

Decided 2026-06-29, grounded in 2024 tourism + learning-demand data (not a guess). We are
**not** building every language — 15 well-made packs cover the top-20 most-visited countries
*and* the entire global learning-demand top-10, via the lingua-franca multiplier (one pack =
many countries). Build order = **easy wins first** (Latin/regular scripts before the hard
script+tone+dialect ones).

## Selection factors (why these 15)
1. **Tourism volume** — UN Tourism 2024 arrivals (most-visited countries).
2. **Learning demand** — Duolingo 2024 top-10 + fastest-growing (= the sellable market).
3. **English gap = need** — a translation app matters most where English is weak. High-need
   (Thailand, China, Japan, Brazil, Vietnam, Turkey, MENA) beats high-traffic-but-English
   (Netherlands, Scandinavia) for THIS product.

## Status (2026-06-29) — ROADMAP COMPLETE
**16 languages live, all with bundled audio + offline-verified:** th, es-MX, ru, fr, it, pt,
de, tr, id, vi, ko, ja, hi, zh, ar — PLUS **Khmer (km) as visual-only** (flashcards + camera
OCR, no audio). Mandarin uses cmn-CN voices, Arabic ar-XA (renderer queries voices by full
locale). Offline OCR models bundled: Thai, Russian, Khmer, Arabic (Tesseract) + Cloud Vision
online for all.
**Pending refinements:** (1) Khmer audio via Microsoft Azure km-KH (needs user's Azure key).
(2) Script-accuracy verification pass for **Arabic** + **Khmer** (authored from knowledge,
not ear-verified — use video-OCR like Thai or a native check). (3) Arabic is MSA; a spoken
dialect (Egyptian/Gulf) is a possible future addition.
Recurring gotcha solved everywhere: short letter-names/single syllables render near-silent on
Chirp3-HD → `DOUBLE_TRIM` (synth doubled, trim) or `PHONETIC` (add a vowel) per language.

## Status / build queue

| Order | Lang | code | Script | Effort | Why |
|------|------|------|--------|--------|-----|
| ✅ | Thai | th | Thai | — | done |
| ✅ | Spanish (LatAm) | es-MX | Latin | — | done |
| ✅ | Russian | ru | Cyrillic | — | done |
| 1 | **French** | fr | Latin | Easy | #1 tourism (France), 29 countries, #3 learned |
| 2 | **Italian** | it | Latin | Easy | Italy #5 visited, #6 learned |
| 3 | **Portuguese** | pt | Latin | Easy | Brazil + Portugal, #8 learned, low English |
| 4 | **German** | de | Latin | Easy | #4 learned, DACH tourism |
| 5 | **Turkish** | tr | Latin | Easy | Turkey top-6 destination, low English |
| 6 | **Indonesian** | id | Latin | Easy | Bali, fast-growing, simple grammar |
| 7 | **Vietnamese** | vi | Latin+diacritics | Easy-Med | +140% demand, very low English |
| 8 | **Korean** | ko | Hangul | Medium | Hangul is regular; fastest-growing pop-culture demand |
| 9 | **Hindi** | hi | Devanagari | Medium | India, Duolingo top-10 |
| 10 | **Japanese** | ja | Kana+Kanji | Medium-Hard | Japan booming (+54% learners), low English |
| 11 | **Mandarin Chinese** | zh | Hanzi | Hard | China scale; tones + script + pinyin |
| 12 | **Arabic** | ar | Arabic | Hard | Gulf/Egypt/Morocco; dialect choice needed (see below) |

## Per-language complications to decide at build time
- **Vietnamese**: 6 tones; Latin script with heavy diacritics. Pronunciation section is key.
- **Korean**: Hangul alphabet is genuinely easy to teach (featural, regular) — good alphabet
  section. Honorific speech levels = the "grammar quirk" feature (like Thai particles).
- **Japanese**: teach hiragana (+ katakana) as the alphabet; politeness levels (-masu/plain)
  as the grammar feature. Romaji for pronunciation.
- **Mandarin**: tones are the signature feature; pinyin as pronunciation; pick simplified
  Hanzi. Numbers/measure-words (classifiers, like Thai) are a natural section.
- **Arabic**: dialect fragmentation — Modern Standard (MSA) for reading/script, but a spoken
  dialect for travel phrases. DECIDE one speech dialect (Egyptian = most widely understood;
  Gulf = matches Dubai/Saudi tourism). The alphabet + right-to-left handling is real work.

## How each one gets built
Follow **[flashcard-audio-pipeline.md](flashcard-audio-pipeline.md)** and
[language-pack-spec.md](language-pack-spec.md). Each pack: content CSVs + meta.json → corpus
import → build pack → add to pubspec → render bundled audio (one voice/gender, validated) →
build + verify offline on device. Every pack also gets the universal **Expressions** +
**Questions** sections and, where relevant, a language-specific **grammar** feature
(gender/cases/tones/honorifics/classifiers).
