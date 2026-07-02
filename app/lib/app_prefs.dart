/// Lightweight persistence for the user's language choices.
///
/// The owner's (your) language is chosen on first launch and remembered so the
/// app always opens in it; the other side defaults to Thai and is remembered
/// across launches too.
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'i18n/i18n.dart';

class AppPrefs {
  AppPrefs(this._prefs);

  static const String _kMyLang = 'my_lang';
  static const String _kTheirLang = 'their_lang';
  static const String _kNativeLang = 'native_lang';
  static const String _kGender = 'owner_gender';
  static const String _kGoogleKey = 'google_api_key';
  static const String _kGeminiKey = 'gemini_api_key';
  static const String _kVolumeBoost = 'volume_boost';
  static const String _kListenEarbudMic = 'listen_earbud_mic';
  static const String _kListenLangs = 'listen_langs';
  static const String _kThemeMode = 'theme_mode';
  static const String _kThaiScript = 'thai_script';
  static const String _kCensor = 'censor';

  /// Appearance: 'light' | 'dark' (Settings only offers these two). A stored
  /// 'system' value from before that toggle dropped the option is still
  /// honored (falls back to OS brightness — see main.dart) until the user
  /// picks one explicitly. Reactive so the app root can rebuild on change.
  late final ValueNotifier<String> themeMode =
      ValueNotifier<String>(_prefs.getString(_kThemeMode) ?? 'system');
  Future<void> setThemeMode(String m) async {
    themeMode.value = m;
    await _prefs.setString(_kThemeMode, m);
  }

  /// Thai letter style: 'looped' (มีหัว — traditional/scholastic, the DEFAULT,
  /// what official signage uses) | 'modern' (loopless/geometric). Applies to all
  /// Thai text app-wide; reactive so the app root rebuilds the theme on change.
  late final ValueNotifier<String> thaiScript =
      ValueNotifier<String>(_prefs.getString(_kThaiScript) ?? 'looped');
  Future<void> setThaiScript(String s) async {
    thaiScript.value = s;
    await _prefs.setString(_kThaiScript, s);
  }

  /// The bundled font family for the current Thai style.
  String get thaiFontFamily =>
      thaiScript.value == 'modern' ? 'NotoSansThai' : 'NotoSansThaiLooped';

  /// Censor strong language in the LIVE conversation modes (Quick Chat, Phone
  /// Link, Seminar) so you don't say something offensive by accident. ON by
  /// default; turn OFF to speak/hear every word (Learn, Message, and the Camera
  /// are always uncensored — you're reading, not broadcasting). Reactive.
  late final ValueNotifier<bool> censor =
      ValueNotifier<bool>(_prefs.getBool(_kCensor) ?? true);
  Future<void> setCensor(bool v) async {
    censor.value = v;
    await _prefs.setBool(_kCensor, v);
  }

  /// Default for the OTHER side until the user changes it.
  static const String defaultTheirLang = 'th';

  final SharedPreferences _prefs;

  static Future<AppPrefs> load() async =>
      AppPrefs(await SharedPreferences.getInstance());

  /// True once the owner has picked their language (first-run complete).
  bool get hasOwnerLang => _prefs.containsKey(_kMyLang);

  String? get myLang => _prefs.getString(_kMyLang);
  String get theirLang => _prefs.getString(_kTheirLang) ?? defaultTheirLang;

  /// The user's HOME language — the app always reopens in this regardless of any
  /// in-session swaps. Set on first run and in Settings ("I speak").
  String? get nativeLang => _prefs.getString(_kNativeLang);

  /// Bumps whenever the home language changes so the app root re-renders the
  /// whole UI in the new language immediately (no restart). See main.dart.
  late final ValueNotifier<String> uiLang =
      ValueNotifier<String>(nativeLang ?? myLang ?? 'en');

  /// Set the HOME language: persist it, reload the UI string bundle, and notify
  /// so every screen re-renders in the new language right away.
  Future<void> setNativeLang(String code) async {
    await _prefs.setString(_kNativeLang, code);
    await I18n.load(code); // swap the active UI-string overlay
    uiLang.value = code; // trigger the app-wide rebuild (main.dart listens)
  }

  /// 'male' | 'female' — the speaker's gender, used to voice their turns
  /// correctly (gendered pronouns/particles, e.g. Thai ครับ/ค่ะ; gendered
  /// agreement in Spanish/French/etc.) — not specific to any one language.
  String get ownerGender => _prefs.getString(_kGender) ?? 'male';
  Future<void> setOwnerGender(String g) => _prefs.setString(_kGender, g);

  /// Google Cloud Translation API key ('' = cloud off, offline-only). Stored
  /// on-device only; never committed.
  String get googleApiKey => _prefs.getString(_kGoogleKey) ?? '';
  Future<void> setGoogleApiKey(String k) =>
      _prefs.setString(_kGoogleKey, k.trim());

  /// Gemini API key — enables gender-aware LLM translation. On-device only.
  String get geminiApiKey => _prefs.getString(_kGeminiKey) ?? '';
  Future<void> setGeminiApiKey(String k) =>
      _prefs.setString(_kGeminiKey, k.trim());

  /// Spoken-output volume boost (software gain on cloud TTS): 1.0 = normal, up to
  /// ~2.5x for hard-of-hearing users, noisy places, or quiet Bluetooth routes.
  double get volumeBoost => _prefs.getDouble(_kVolumeBoost) ?? 1.0;
  Future<void> setVolumeBoost(double v) =>
      _prefs.setDouble(_kVolumeBoost, v.clamp(1.0, 3.0));

  /// Listen mic source: false (default) = phone's built-in mic (earbuds stay in
  /// loud A2DP output); true = earbud mic (phone can be pocketed, quieter SCO).
  bool get listenEarbudMic => _prefs.getBool(_kListenEarbudMic) ?? false;
  Future<void> setListenEarbudMic(bool v) =>
      _prefs.setBool(_kListenEarbudMic, v);

  /// Listen: the languages the user expects to hear (for reliable auto-detect).
  /// Empty = "Any language" (broad best-effort detection). When set, detection
  /// is constrained to just these — far more accurate than guessing among many.
  List<String> get listenLangs =>
      _prefs.getStringList(_kListenLangs) ?? const <String>[];
  Future<void> setListenLangs(List<String> codes) =>
      _prefs.setStringList(_kListenLangs, codes);

  Future<void> setMyLang(String code) => _prefs.setString(_kMyLang, code);
  Future<void> setTheirLang(String code) => _prefs.setString(_kTheirLang, code);

  Future<void> setLanguages(String my, String their) async {
    await _prefs.setString(_kMyLang, my);
    await _prefs.setString(_kTheirLang, their);
  }
}
