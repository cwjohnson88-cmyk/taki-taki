/// The languages offered in the picker, and the single source of truth for how
/// each maps onto the on-device engines.
///
/// A language's pipeline [code] is vendor-neutral and unique. Each entry also
/// carries the locale form each engine wants:
///   - [mtCode]    ML Kit BCP-47 base code (translation)
///   - [ttsLocale] flutter_tts locale (dash form, e.g. "es-MX")
///   - [sttLocale] speech_to_text locale id (underscore form, e.g. "es_MX")
///   - [ocrScript] the writing system, which decides the OCR engine (ML Kit
///                 supports latin/chinese/japanese/korean/devanagari; Tesseract
///                 covers the rest, e.g. thai)
///
/// This lets regional variants share ONE translation model but use a different
/// accent for speech in/out — e.g. "Spanish (Spain)" and "Spanish (Latin
/// America)" both translate as `es` but recognize/speak with es-ES vs es-MX.
///
/// NOTE: on-device availability of a language's recognizer/TTS voice depends on
/// what the device has installed; the MT model downloads on demand.
library;

/// Writing systems, used to route OCR to the right engine.
enum OcrScript { latin, chinese, japanese, korean, devanagari, thai, cyrillic, arabic }

/// Scripts ML Kit's on-device text recognizer can read.
const Set<OcrScript> kMlKitScripts = {
  OcrScript.latin,
  OcrScript.chinese,
  OcrScript.japanese,
  OcrScript.korean,
  OcrScript.devanagari,
};

/// Scripts whose OCR works on-device via Tesseract today. EMPTY until the
/// Tesseract engine is wired (see TesseractTextRecognizer) — even though Thai
/// data is bundled, the package's Android build is incompatible for now. Add a
/// script here only once OCR for it actually runs end-to-end.
const Set<OcrScript> kBundledTesseractScripts = {};

class AppLanguage {
  const AppLanguage({
    required this.code,
    required this.name,
    required this.mtCode,
    required this.ttsLocale,
    required this.sttLocale,
    required this.ocrScript,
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

  /// Writing system → picks the OCR engine.
  final OcrScript ocrScript;
}

const List<AppLanguage> kSupportedLanguages = [
  AppLanguage(code: 'ar', name: 'Arabic', mtCode: 'ar', ttsLocale: 'ar-SA', sttLocale: 'ar_SA', ocrScript: OcrScript.arabic),
  AppLanguage(code: 'zh', name: 'Chinese', mtCode: 'zh', ttsLocale: 'zh-CN', sttLocale: 'zh_CN', ocrScript: OcrScript.chinese),
  AppLanguage(code: 'nl', name: 'Dutch', mtCode: 'nl', ttsLocale: 'nl-NL', sttLocale: 'nl_NL', ocrScript: OcrScript.latin),
  AppLanguage(code: 'en', name: 'English', mtCode: 'en', ttsLocale: 'en-US', sttLocale: 'en_US', ocrScript: OcrScript.latin),
  AppLanguage(code: 'fr', name: 'French', mtCode: 'fr', ttsLocale: 'fr-FR', sttLocale: 'fr_FR', ocrScript: OcrScript.latin),
  AppLanguage(code: 'de', name: 'German', mtCode: 'de', ttsLocale: 'de-DE', sttLocale: 'de_DE', ocrScript: OcrScript.latin),
  AppLanguage(code: 'hi', name: 'Hindi', mtCode: 'hi', ttsLocale: 'hi-IN', sttLocale: 'hi_IN', ocrScript: OcrScript.devanagari),
  AppLanguage(code: 'it', name: 'Italian', mtCode: 'it', ttsLocale: 'it-IT', sttLocale: 'it_IT', ocrScript: OcrScript.latin),
  AppLanguage(code: 'ja', name: 'Japanese', mtCode: 'ja', ttsLocale: 'ja-JP', sttLocale: 'ja_JP', ocrScript: OcrScript.japanese),
  AppLanguage(code: 'ko', name: 'Korean', mtCode: 'ko', ttsLocale: 'ko-KR', sttLocale: 'ko_KR', ocrScript: OcrScript.korean),
  AppLanguage(code: 'pt', name: 'Portuguese', mtCode: 'pt', ttsLocale: 'pt-BR', sttLocale: 'pt_BR', ocrScript: OcrScript.latin),
  AppLanguage(code: 'ru', name: 'Russian', mtCode: 'ru', ttsLocale: 'ru-RU', sttLocale: 'ru_RU', ocrScript: OcrScript.cyrillic),
  AppLanguage(code: 'es', name: 'Spanish (Spain)', mtCode: 'es', ttsLocale: 'es-ES', sttLocale: 'es_ES', ocrScript: OcrScript.latin),
  AppLanguage(code: 'es-MX', name: 'Spanish (Latin America)', mtCode: 'es', ttsLocale: 'es-MX', sttLocale: 'es_MX', ocrScript: OcrScript.latin),
  AppLanguage(code: 'th', name: 'Thai', mtCode: 'th', ttsLocale: 'th-TH', sttLocale: 'th_TH', ocrScript: OcrScript.thai),
];

/// Look up a language by [code]. Falls back to a best-effort latin entry for
/// unknown codes so the app degrades gracefully rather than throwing.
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
    ocrScript: OcrScript.latin,
  );
}

/// Display name for a [code], falling back to the code itself if unknown.
String languageName(String code) => languageFor(code).name;

/// Whether we can OCR this language on-device today (ML Kit script or a bundled
/// Tesseract script).
bool isOcrSupported(String code) {
  final OcrScript s = languageFor(code).ocrScript;
  return kMlKitScripts.contains(s) || kBundledTesseractScripts.contains(s);
}
