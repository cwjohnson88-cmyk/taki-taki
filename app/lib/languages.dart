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

import 'package:flutter/widgets.dart' show Locale;

/// Writing systems, used to route OCR to the right engine.
enum OcrScript { latin, chinese, japanese, korean, devanagari, thai, cyrillic, arabic, khmer, hebrew, greek, bengali, gurmukhi, tamil }

/// Scripts ML Kit's on-device text recognizer can read.
const Set<OcrScript> kMlKitScripts = {
  OcrScript.latin,
  OcrScript.chinese,
  OcrScript.japanese,
  OcrScript.korean,
  OcrScript.devanagari,
};

/// Scripts whose OCR works on-device via Tesseract today (data bundled in
/// assets/tessdata + the vendored, patched flutter_tesseract_ocr). Add a script
/// here only after bundling its `<lang>.traineddata` and confirming it runs.
const Set<OcrScript> kBundledTesseractScripts = {
  OcrScript.thai,
  OcrScript.cyrillic, // Russian (rus.traineddata)
  OcrScript.khmer, // Cambodian (khm.traineddata) — offline sign reading
  OcrScript.arabic, // Arabic (ara.traineddata) — offline sign reading
  OcrScript.hebrew, // Hebrew (heb.traineddata)
  OcrScript.greek, // Greek (ell.traineddata)
  OcrScript.bengali, // Bengali (ben.traineddata)
};

/// Whether on-device camera OCR can read this language's script today. False for
/// scripts we haven't bundled Tesseract data for yet (Hebrew/Greek/Bengali) — the
/// camera then shows a "not available yet" message instead of a raw error.
bool ocrSupported(String code) {
  final OcrScript s = languageFor(code).ocrScript;
  return kMlKitScripts.contains(s) || kBundledTesseractScripts.contains(s);
}

class AppLanguage {
  const AppLanguage({
    required this.code,
    required this.name,
    required this.nativeName,
    required this.mtCode,
    required this.ttsLocale,
    required this.sttLocale,
    required this.ocrScript,
  });

  /// Vendor-neutral pipeline LangCode (unique across the list).
  final String code;

  /// English display name (e.g. "Thai").
  final String name;

  /// The language's own name in its own script (e.g. "ไทย", "Русский") — shown
  /// on the guest's talk button so they recognize it.
  final String nativeName;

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
  AppLanguage(code: 'ar', name: 'Arabic', nativeName: 'العربية', mtCode: 'ar', ttsLocale: 'ar-SA', sttLocale: 'ar_SA', ocrScript: OcrScript.arabic),
  AppLanguage(code: 'zh', name: 'Chinese', nativeName: '中文', mtCode: 'zh', ttsLocale: 'zh-CN', sttLocale: 'zh_CN', ocrScript: OcrScript.chinese),
  AppLanguage(code: 'en', name: 'English', nativeName: 'English', mtCode: 'en', ttsLocale: 'en-US', sttLocale: 'en_US', ocrScript: OcrScript.latin),
  AppLanguage(code: 'fr', name: 'French', nativeName: 'Français', mtCode: 'fr', ttsLocale: 'fr-FR', sttLocale: 'fr_FR', ocrScript: OcrScript.latin),
  AppLanguage(code: 'de', name: 'German', nativeName: 'Deutsch', mtCode: 'de', ttsLocale: 'de-DE', sttLocale: 'de_DE', ocrScript: OcrScript.latin),
  AppLanguage(code: 'nl', name: 'Dutch', nativeName: 'Nederlands', mtCode: 'nl', ttsLocale: 'nl-NL', sttLocale: 'nl_NL', ocrScript: OcrScript.latin),
  AppLanguage(code: 'hi', name: 'Hindi', nativeName: 'हिन्दी', mtCode: 'hi', ttsLocale: 'hi-IN', sttLocale: 'hi_IN', ocrScript: OcrScript.devanagari),
  AppLanguage(code: 'id', name: 'Indonesian', nativeName: 'Bahasa Indonesia', mtCode: 'id', ttsLocale: 'id-ID', sttLocale: 'id_ID', ocrScript: OcrScript.latin),
  AppLanguage(code: 'it', name: 'Italian', nativeName: 'Italiano', mtCode: 'it', ttsLocale: 'it-IT', sttLocale: 'it_IT', ocrScript: OcrScript.latin),
  AppLanguage(code: 'ja', name: 'Japanese', nativeName: '日本語', mtCode: 'ja', ttsLocale: 'ja-JP', sttLocale: 'ja_JP', ocrScript: OcrScript.japanese),
  AppLanguage(code: 'km', name: 'Khmer (Cambodian)', nativeName: 'ខ្មែរ', mtCode: 'km', ttsLocale: 'km-KH', sttLocale: 'km_KH', ocrScript: OcrScript.khmer),
  AppLanguage(code: 'ko', name: 'Korean', nativeName: '한국어', mtCode: 'ko', ttsLocale: 'ko-KR', sttLocale: 'ko_KR', ocrScript: OcrScript.korean),
  AppLanguage(code: 'pt', name: 'Portuguese', nativeName: 'Português', mtCode: 'pt', ttsLocale: 'pt-BR', sttLocale: 'pt_BR', ocrScript: OcrScript.latin),
  AppLanguage(code: 'ru', name: 'Russian', nativeName: 'Русский', mtCode: 'ru', ttsLocale: 'ru-RU', sttLocale: 'ru_RU', ocrScript: OcrScript.cyrillic),
  AppLanguage(code: 'es-MX', name: 'Spanish', nativeName: 'Español', mtCode: 'es', ttsLocale: 'es-US', sttLocale: 'es_MX', ocrScript: OcrScript.latin),
  AppLanguage(code: 'th', name: 'Thai', nativeName: 'ไทย', mtCode: 'th', ttsLocale: 'th-TH', sttLocale: 'th_TH', ocrScript: OcrScript.thai),
  AppLanguage(code: 'tr', name: 'Turkish', nativeName: 'Türkçe', mtCode: 'tr', ttsLocale: 'tr-TR', sttLocale: 'tr_TR', ocrScript: OcrScript.latin),
  AppLanguage(code: 'vi', name: 'Vietnamese', nativeName: 'Tiếng Việt', mtCode: 'vi', ttsLocale: 'vi-VN', sttLocale: 'vi_VN', ocrScript: OcrScript.latin),
  AppLanguage(code: 'sv', name: 'Swedish', nativeName: 'Svenska', mtCode: 'sv', ttsLocale: 'sv-SE', sttLocale: 'sv_SE', ocrScript: OcrScript.latin),
  AppLanguage(code: 'pl', name: 'Polish', nativeName: 'Polski', mtCode: 'pl', ttsLocale: 'pl-PL', sttLocale: 'pl_PL', ocrScript: OcrScript.latin),
  AppLanguage(code: 'tl', name: 'Tagalog', nativeName: 'Tagalog', mtCode: 'tl', ttsLocale: 'fil-PH', sttLocale: 'fil_PH', ocrScript: OcrScript.latin),
  AppLanguage(code: 'no', name: 'Norwegian', nativeName: 'Norsk', mtCode: 'no', ttsLocale: 'nb-NO', sttLocale: 'nb_NO', ocrScript: OcrScript.latin),
  AppLanguage(code: 'da', name: 'Danish', nativeName: 'Dansk', mtCode: 'da', ttsLocale: 'da-DK', sttLocale: 'da_DK', ocrScript: OcrScript.latin),
  AppLanguage(code: 'fa', name: 'Persian', nativeName: 'فارسی', mtCode: 'fa', ttsLocale: 'fa-IR', sttLocale: 'fa_IR', ocrScript: OcrScript.arabic),
  AppLanguage(code: 'fi', name: 'Finnish', nativeName: 'Suomi', mtCode: 'fi', ttsLocale: 'fi-FI', sttLocale: 'fi_FI', ocrScript: OcrScript.latin),
  AppLanguage(code: 'uk', name: 'Ukrainian', nativeName: 'Українська', mtCode: 'uk', ttsLocale: 'uk-UA', sttLocale: 'uk_UA', ocrScript: OcrScript.cyrillic),
  AppLanguage(code: 'cs', name: 'Czech', nativeName: 'Čeština', mtCode: 'cs', ttsLocale: 'cs-CZ', sttLocale: 'cs_CZ', ocrScript: OcrScript.latin),
  AppLanguage(code: 'ms', name: 'Malay', nativeName: 'Bahasa Melayu', mtCode: 'ms', ttsLocale: 'ms-MY', sttLocale: 'ms_MY', ocrScript: OcrScript.latin),
  AppLanguage(code: 'ur', name: 'Urdu', nativeName: 'اردو', mtCode: 'ur', ttsLocale: 'ur-IN', sttLocale: 'ur_PK', ocrScript: OcrScript.arabic),
  AppLanguage(code: 'sw', name: 'Swahili', nativeName: 'Kiswahili', mtCode: 'sw', ttsLocale: 'sw-KE', sttLocale: 'sw_KE', ocrScript: OcrScript.latin),
  AppLanguage(code: 'he', name: 'Hebrew', nativeName: 'עברית', mtCode: 'he', ttsLocale: 'he-IL', sttLocale: 'he_IL', ocrScript: OcrScript.hebrew),
  AppLanguage(code: 'el', name: 'Greek', nativeName: 'Ελληνικά', mtCode: 'el', ttsLocale: 'el-GR', sttLocale: 'el_GR', ocrScript: OcrScript.greek),
  AppLanguage(code: 'bn', name: 'Bengali', nativeName: 'বাংলা', mtCode: 'bn', ttsLocale: 'bn-IN', sttLocale: 'bn_IN', ocrScript: OcrScript.bengali),
  AppLanguage(code: 'ro', name: 'Romanian', nativeName: 'Română', mtCode: 'ro', ttsLocale: 'ro-RO', sttLocale: 'ro_RO', ocrScript: OcrScript.latin),
  AppLanguage(code: 'pa', name: 'Punjabi', nativeName: 'ਪੰਜਾਬੀ', mtCode: 'pa', ttsLocale: 'pa-IN', sttLocale: 'pa_IN', ocrScript: OcrScript.gurmukhi),
  AppLanguage(code: 'ta', name: 'Tamil', nativeName: 'தமிழ்', mtCode: 'ta', ttsLocale: 'ta-IN', sttLocale: 'ta_IN', ocrScript: OcrScript.tamil),
  AppLanguage(code: 'yue', name: 'Cantonese', nativeName: '廣東話', mtCode: 'yue', ttsLocale: 'yue-HK', sttLocale: 'yue_Hant_HK', ocrScript: OcrScript.chinese),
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
    nativeName: code,
    mtCode: code.split('-').first,
    ttsLocale: code,
    sttLocale: code.replaceAll('-', '_'),
    ocrScript: OcrScript.latin,
  );
}

/// A [Locale] hint for the on-screen keyboard (`TextField.hintLocales`) — a
/// standard Flutter/Android IME signal ("switch to this language's layout"),
/// honored only if the user already has that language enabled as a keyboard.
/// Derived from [AppLanguage.ttsLocale] (dash form, e.g. "th-TH").
Locale localeFor(String code) {
  final List<String> parts = languageFor(code).ttsLocale.split('-');
  return parts.length > 1 ? Locale(parts[0], parts[1]) : Locale(parts[0]);
}

/// Best app language code for a BCP-47 STT code Google returns (e.g. 'ru-RU' ->
/// 'ru', 'es-419' -> 'es-MX'). Exact sttLocale match first, then primary subtag.
/// Null if nothing matches.
String? appCodeForStt(String bcp47) {
  final String norm = bcp47.replaceAll('-', '_').toLowerCase();
  for (final AppLanguage l in kSupportedLanguages) {
    if (l.sttLocale.toLowerCase() == norm) return l.code;
  }
  final String primary = norm.split('_').first;
  for (final AppLanguage l in kSupportedLanguages) {
    if (l.sttLocale.toLowerCase().split('_').first == primary) return l.code;
  }
  return null;
}

/// Best app language code for a Google MT code (e.g. 'es' -> 'es', 'zh-CN' ->
/// 'zh'). Matches on mtCode; null if none match.
String? appCodeForMt(String googleCode) {
  final String g = googleCode.toLowerCase();
  final String norm = (g == 'zh-cn' || g == 'zh-tw') ? 'zh' : g.split('-').first;
  for (final AppLanguage l in kSupportedLanguages) {
    if (l.mtCode.toLowerCase() == norm) return l.code;
  }
  return null;
}

/// Display name for a [code], falling back to the code itself if unknown.
String languageName(String code) => languageFor(code).name;

/// The language's own native name (e.g. "ไทย"), for labels the other person reads.
String languageNativeName(String code) => languageFor(code).nativeName;

/// Whether we can OCR this language on-device today (ML Kit script or a bundled
/// Tesseract script).
bool isOcrSupported(String code) {
  final OcrScript s = languageFor(code).ocrScript;
  return kMlKitScripts.contains(s) || kBundledTesseractScripts.contains(s);
}

/// Whether LIVE camera OCR works on-device (ML Kit only — Tesseract is too slow
/// for real time, so Thai/Cyrillic/Arabic fall back to the photo flow / cloud).
bool isLiveOcrSupported(String code) =>
    kMlKitScripts.contains(languageFor(code).ocrScript);

/// Does [text] contain any character written in [script]? Used to tell, in a
/// mixed-language camera view, which blocks are actually in the language you're
/// reading (vs. text that's already in your own language and shouldn't be
/// re-translated).
bool textInScript(String text, OcrScript script) {
  final RegExp re = switch (script) {
    OcrScript.thai => RegExp(r'[฀-๿]'),
    OcrScript.cyrillic => RegExp(r'[Ѐ-ӿ]'),
    OcrScript.arabic => RegExp(r'[؀-ۿ]'),
    OcrScript.devanagari => RegExp(r'[ऀ-ॿ]'),
    OcrScript.chinese => RegExp(r'[一-鿿]'),
    OcrScript.japanese => RegExp(r'[぀-ヿ一-鿿]'),
    OcrScript.korean => RegExp(r'[가-힯ᄀ-ᇿ]'),
    OcrScript.khmer => RegExp(r'[ក-៿]'),
    OcrScript.hebrew => RegExp('[֐-׿]'),
    OcrScript.greek => RegExp('[Ͱ-Ͽἀ-῿]'),
    OcrScript.bengali => RegExp('[ঀ-৿]'),
    OcrScript.gurmukhi => RegExp('[਀-੿]'),
    OcrScript.tamil => RegExp('[஀-௿]'),
    OcrScript.latin => RegExp(r'[A-Za-z]'),
  };
  return re.hasMatch(text);
}

/// Languages whose gender is *grammatical agreement* (scattered across the
/// sentence) — these need the LLM to gender free-form output correctly. Includes
/// the Romance set (adjective/participle agreement) plus Russian (past-tense verbs
/// + adjectives: устал/устала), Hindi (verb agreement: थका/थकी), and Arabic
/// (verbs, adjectives, pronouns). Thai is NOT here — its gender is a fixed
/// particle swap handled offline. German/Dutch/Chinese/Japanese/Korean/English
/// are grammatically gender-neutral in the first person, so they need nothing.
/// Keyed by ML Kit base code so regional variants (es-MX) map through.
const Set<String> _agreementGenderMtCodes = {
  'es', 'fr', 'it', 'pt', 'ru', 'hi', 'ar'
};

/// Does free-form gendering of [code] require the LLM (vs the offline swap)?
bool needsLlmForGender(String code) =>
    _agreementGenderMtCodes.contains(languageFor(code).mtCode);
