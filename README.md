# Taki·Taki (Talkie Talkie)

Near-real-time voice translation: speak in one language, hear the other.

Flutter — Android and Windows. Personal **creator** builds have every language
and the online/AI path open (`OWNER_UNLOCK` defaults on). Store builds must
pass `--dart-define=OWNER_UNLOCK=false`.

Package id: `co.translationapp.translation_app` (do not change — phone data
and language packs live under this id).

## Building

```bash
cd app
flutter pub get
flutter build apk --release --dart-define=OWNER_UNLOCK=true --build-number=2002
```

Signing files are git-ignored (`android/key.properties` + `upload-keystore.jks`).

## Language packs

JSON packs live in `app/assets/lang_packs/`. Extra copies and CSV sources are
on `E:\Language packs`. Khmer (`km`) and Persian (`fa`) are still `needsReview`
stubs (numbers only, empty phrasebook).
