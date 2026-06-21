/// The languages offered in the picker, and the single source of truth for how
/// each maps onto the three on-device engines.
///
/// A language's pipeline [code] is vendor-neutral and unique. Each entry also
/// carries the locale form each engine wants:
///   - [mtCode]    ML Kit BCP-47 base code (translation)
///   - [ttsLocale] flutter_tts locale (dash form, e.g. "es-MX")
///   - [sttLocale] speech_to_text locale id (underscore form, e.g. "es_MX")
///
/// This lets regional variants share ONE translation model but use a different
/// accent for speech in/out — e.g. "Spanish (Spain)" and "Spanish (Latin
/// America)" both translate as `es` but recognize/speak with es-ES vs es-MX.
///
/// NOTE: on-device availability of a language's recognizer/TTS voice depends on
/// what the device has installed; the MT model downloads on demand.
library;

class AppLanguage {
  const AppLanguage({
    required this.code,
    required this.name,
    required this.mtCode,
    required this.ttsLocale,
    required this.sttLocale,
  });

  /// Vendor-neutral pipeline LangCode (unique across the list).
  final String code;
  final String name;

  /// ML Kit translation base code (regional variants share one).
  final String mtCode;

  /// flutter_tts locale (e.g. "es-MX").
  final String ttsLocale;

  /// speech_to_text locale id (e.g. "es_MX").
  final String sttLocale;
}

const List<AppLanguage> kSupportedLanguages = [
  AppLanguage(code: 'ar', name: 'Arabic', mtCode: 'ar', ttsLocale: 'ar-SA', sttLocale: 'ar_SA'),
  AppLanguage(code: 'zh', name: 'Chinese', mtCode: 'zh', ttsLocale: 'zh-CN', sttLocale: 'zh_CN'),
  AppLanguage(code: 'nl', name: 'Dutch', mtCode: 'nl', ttsLocale: 'nl-NL', sttLocale: 'nl_NL'),
  AppLanguage(code: 'en', name: 'English', mtCode: 'en', ttsLocale: 'en-US', sttLocale: 'en_US'),
  AppLanguage(code: 'fr', name: 'French', mtCode: 'fr', ttsLocale: 'fr-FR', sttLocale: 'fr_FR'),
  AppLanguage(code: 'de', name: 'German', mtCode: 'de', ttsLocale: 'de-DE', sttLocale: 'de_DE'),
  AppLanguage(code: 'hi', name: 'Hindi', mtCode: 'hi', ttsLocale: 'hi-IN', sttLocale: 'hi_IN'),
  AppLanguage(code: 'it', name: 'Italian', mtCode: 'it', ttsLocale: 'it-IT', sttLocale: 'it_IT'),
  AppLanguage(code: 'ja', name: 'Japanese', mtCode: 'ja', ttsLocale: 'ja-JP', sttLocale: 'ja_JP'),
  AppLanguage(code: 'ko', name: 'Korean', mtCode: 'ko', ttsLocale: 'ko-KR', sttLocale: 'ko_KR'),
  AppLanguage(code: 'pt', name: 'Portuguese', mtCode: 'pt', ttsLocale: 'pt-BR', sttLocale: 'pt_BR'),
  AppLanguage(code: 'ru', name: 'Russian', mtCode: 'ru', ttsLocale: 'ru-RU', sttLocale: 'ru_RU'),
  AppLanguage(code: 'es', name: 'Spanish (Spain)', mtCode: 'es', ttsLocale: 'es-ES', sttLocale: 'es_ES'),
  AppLanguage(code: 'es-MX', name: 'Spanish (Latin America)', mtCode: 'es', ttsLocale: 'es-MX', sttLocale: 'es_MX'),
  AppLanguage(code: 'th', name: 'Thai', mtCode: 'th', ttsLocale: 'th-TH', sttLocale: 'th_TH'),
];

/// Look up a language by [code]. Falls back to a best-effort entry for unknown
/// codes so the app degrades gracefully rather than throwing.
AppLanguage languageFor(String code) {
  for (final AppLanguage l in kSupportedLanguages) {
    if (l.code == code) return l;
  }
  return AppLanguage(
    code: code,
    name: code,
    mtCode: code.split('-').first,
    ttsLocale: code,
    sttLocale: code.replaceAll('-', '_'),
  );
}

/// Display name for a [code], falling back to the code itself if unknown.
String languageName(String code) => languageFor(code).name;
