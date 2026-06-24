# Kalam — Morning Test Checklist (built 2026-06-23)

Things from tonight that need YOUR hands-on confirmation. Ordered by priority.
✅ = I already verified it on a phone. ⬜ = needs you (multi-device or real-world data).

---

## 1. ⬜ Listen — the "losing text" fix  (HIGH — you said you'd double-check)
The big diagnostic fix: it now commits one clean bubble per finished phrase instead
of dropping text mid-sentence.
- Open **Listen**, point it at a TV / podcast / a real conversation.
- Talk/play for a solid minute of continuous speech.
- ✔ Confirm: nothing disappears before it's captured; you get the whole dialogue,
  one bubble per phrase, no missing chunks.
- Try it on **Phone Mic** and again with **earbuds in** (mic-source toggle).

## 2. ⬜ Seminar / Tour Guide  (needs 2–3 phones — your spare-phone test)
One host speaks; listeners hear/read it in their own language + can save notes.
- **Host phone** (the one with the Google key): Seminar → Host → pick language →
  Start speaking.
- **Guest phone(s)**: Seminar → Join → set a DIFFERENT language → tap the seminar.
- ✔ Confirm: guest sees live subtitles AND hears it read aloud in their language.
- ✔ Confirm: host's **listener count** ticks up as phones join.
- ✔ Confirm: guest's **Save notes** stores the transcript (check the Saved page).
- If you get a 3rd phone: set it to a 3rd language, confirm all get their own
  translation at the same time.
- Watch for: discovery speed (Bluetooth/Wi-Fi permission prompts) and ~10 m range.

## 3. ⬜ Message — share a REAL WhatsApp/Messenger voice note  (the one I couldn't fully test)
- In WhatsApp: long-press a voice message → **Share** → pick **Kalam**.
- ✔ Confirm: it opens Message, transcribes, and translates.
- ⚠ If Kalam isn't in the share sheet, or it says "audio type isn't supported yet,"
  tell me — that app exports voice notes as AAC/.m4a and I'll add a decode step.

---

## Already verified by me (sanity-check only if you want)
- 4. ✅ Message — **paste/type** a foreign message → Translate → Read aloud / Save.
- 5. ✅ Message — **Voice message** button → pick an audio file → transcribe+translate.
- 6. ✅ Message — **share text** from another app → opens & translates.
- 7. ✅ Message — **auto-detects the language** (you don't set it; it figures it out).

## Worth a quick re-confirm (built recently, multi-device)
- 8. ⬜ Phone Link — hold-to-talk, and staying connected when you switch to Maps/Photos
  (background), and the back-button no longer dropping the call.

---

---

## Round 2 (UI batch — built 2026-06-24)
✅ verified by me on device · ⬜ needs your eyes (couldn't automate)

- 9.  ✅ Home tiles shrunk so all 8 fit with NO scrolling; black background outside the gold frame.
- 10. ✅ Message page redesigned — two big boxes (message in / translation below),
       AUTO-translates (no Translate button), tiny Paste/Voice/Clear icons in the box corner.
- 11. ⬜ **Learn — syllable highlight (NEW):** say a phrase, then tap **Hear it**. As it speaks,
       each syllable should light up gold with an underline that slides along (per-character for
       Thai/Chinese, per-word for English/Russian/Spanish). *I couldn't test this without speaking
       a phrase — please watch it.* Best seen with Thai or Chinese.
- 12. ⬜ **Learn — speed control:** the **Speed** button now ONLY changes the speed (1×→¾×→½×→⅓×);
       it should NOT play. Only **Hear it** plays, at the speed you set.
- 13. ⬜ **Practice (Learn → "Practice saved phrases"):** save a phrase from Learn first (bookmark),
       then Practice it → Reveal. The answer should look like the Learn card (clean buttons, not
       the old stacked ones) and the syllables should highlight when it speaks, same as Learn.

### Notes
- Voice transcription + cloud translation use the paid/cloud path (your cost rule).
  Paste/type can run free/offline.
- "Split Talk" was built then removed — the one-phone split-audio idea fights the
  Bluetooth hardware. Nothing to test there.
