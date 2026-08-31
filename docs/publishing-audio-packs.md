# Publishing the language audio packs

The app ships with **no language audio**. Each language's flashcard clips live in one ZIP on
Hugging Face and are downloaded when the user picks that language. This is the same pattern the
app already uses for the MMS voice models (`MmsTtsStore`), so there is no new infrastructure —
and unlike Play Asset Delivery it also serves the sideloaded APK and the Windows desktop build,
which have no Play services at all.

Why it matters: bundling the audio put **84 MB** into every install, so someone who wanted Thai
also downloaded Swahili, Ukrainian and Hebrew. One pack averages **~3.3 MB**.

---

## 1. Build the packs

```bash
cd translation-app && python tools/build_audio_packs.py
```

Writes `dist/audio_packs/<mtCode>.zip` for every language, a `manifest.json`, and a copy of the
manifest into `app/assets/lang_packs/audio_manifest.json` (a few hundred bytes — it lets the
picker show "4.2 MB" without a network call).

Run it with **no arguments**. Passing specific languages deliberately skips rewriting the bundled
manifest, since a partial list would drop every language you didn't name.

## 2. Create the dataset repo

On huggingface.co: **New → Dataset**, name it `taki-taki-packs`, visibility **Public**.

Public is required — the app fetches with no credentials. Nothing here is private: it is
synthesized speech of textbook phrases, the same audio already inside every shipped APK.

## 3. Upload

The packs must land under an `audio/` folder in the repo, because the app requests
`…/resolve/main/audio/<mtCode>.zip`.

```bash
pip install -U "huggingface_hub[cli]"
hf auth login
hf upload cwjohnson88/taki-taki-packs translation-app/dist/audio_packs audio --repo-type=dataset
```

The web uploader works too (drag the folder in), but it is slow for ~35 files and easy to get the
folder nesting wrong. Whichever you use, verify one file resolves before continuing:

```bash
curl -sIL https://huggingface.co/datasets/cwjohnson88/taki-taki-packs/resolve/main/audio/th.zip | grep -i "^HTTP\|content-length"
```

You want a final `200` and a content-length near 4 MB. A `404` means the folder nesting is wrong;
an HTML-sized response means you linked the *page* rather than the file.

## 4. Point the app at it

**a. Already done** — `baseUrl` in `app/lib/pipeline/adapters/pack_audio_store.dart` points at
`cwjohnson88/taki-taki-packs`. Nothing to change unless you upload under a different account.

**b. The one edit left.** In `app/pubspec.yaml`, delete the 31 `assets/lang_packs/audio/<lang>/`
lines. This is what actually removes the 84 MB. Leave every `*.pack.json` line alone — those are
the card text, they are tiny, and the app can't render a card without them.

**Do (b) only after the upload succeeds.** Until then the bundled audio is still the app's source
of clips; stripping it before the packs are live is the one sequence that leaves users with silent
flashcards.

Then:

```bash
cd app && flutter test && flutter build appbundle --release
```

`test/pack_audio_store_test.dart` will fail the build if the URL is malformed or the manifest has a
zero-byte entry — a zero size would render as "0.0 MB" in the download prompt, which reads as
"this is free" right before a 4 MB transfer.

## 5. Verify on a real device

Install the release build on a phone that has **never** run this version, then:

1. Pick a language on first run → its audio downloads with no prompt (choosing it *is* the request).
2. Open Learn/Flashcards → cards play instantly, and keep playing in airplane mode.
3. Change the other person's language in the hub → a prompt appears showing the size; decline it
   and the cards still work, just spoken by the live voice instead of playing instantly.

Step 3 declining is the one worth actually doing. It is the path where a mistake is invisible:
everything looks fine because the fallback covers it, and you only find out when a user is offline.

---

## Notes

- **Persian (`fa`) and Khmer (`km`) have no packs.** Google Cloud publishes no voice for either, so
  their clips were never rendered. They use the on-device MMS voice. This is expected, not a gap in
  the upload — the download prompt never appears for them because they aren't in the manifest.
- **Updating one language later:** re-render it, re-run `build_audio_packs.py`, re-upload that ZIP.
  Devices that already installed the old pack keep it — the `.complete` marker means the app won't
  re-download. Bump the folder (`audio2/`) if you ever need to force a refresh.
- **Cost:** zero. Hugging Face serves public dataset files free.
