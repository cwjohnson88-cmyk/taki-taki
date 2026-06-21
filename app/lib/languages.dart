/// The languages offered in the picker.
///
/// Curated to the set supported by ALL three on-device engines (ML Kit MT +
/// the platform recognizer/TTS locale maps in the adapters). Codes are the
/// vendor-neutral [LangCode]s the pipeline uses; each adapter maps a code to its
/// own locale form (e.g. "es" → "es-ES" for TTS, "es_ES" for ASR).
///
/// NOTE: on-device availability of a given language's speech recognition / TTS
/// voice still depends on what the user's device has installed; the MT model
/// downloads on demand. TODO: surface per-language availability in the picker.
library;

class AppLanguage {
  const AppLanguage(this.code, this.name);
  final String code;
  final String name;
}

const List<AppLanguage> kSupportedLanguages = [
  AppLanguage('ar', 'Arabic'),
  AppLanguage('zh', 'Chinese'),
  AppLanguage('nl', 'Dutch'),
  AppLanguage('en', 'English'),
  AppLanguage('fr', 'French'),
  AppLanguage('de', 'German'),
  AppLanguage('hi', 'Hindi'),
  AppLanguage('it', 'Italian'),
  AppLanguage('ja', 'Japanese'),
  AppLanguage('ko', 'Korean'),
  AppLanguage('pt', 'Portuguese'),
  AppLanguage('ru', 'Russian'),
  AppLanguage('es', 'Spanish'),
];

/// Display name for a [code], falling back to the code itself if unknown.
String languageName(String code) {
  for (final AppLanguage l in kSupportedLanguages) {
    if (l.code == code) return l.name;
  }
  return code;
}
