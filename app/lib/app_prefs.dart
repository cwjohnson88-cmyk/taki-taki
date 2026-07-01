/// Lightweight persistence for the user's language choices.
///
/// The owner's (your) language is chosen on first launch and remembered so the
/// app always opens in it; the other side defaults to Thai and is remembered
/// across launches too.
library;

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AppPrefs {
  AppPrefs(this._prefs);

  static const String _kMyLang = 'my_lang';
  static const String _kTheirLang = 'their_lang';
  static const String _kNativeLang = 'native_lang';
  static const String _kCountry = 'country';
  static const String _kGender = 'owner_gender';
  static const String _kGoogleKey = 'google_api_key';
  static const String _kGeminiKey = 'gemini_api_key';
  static const String _kVolumeBoost = 'volume_boost';
  static const String _kListenEarbudMic = 'listen_earbud_mic';
  static const String _kListenLangs = 'listen_langs';
  static const String _kThemeMode = 'theme_mode';

  /// Appearance: 'system' (follow OS) | 'light' | 'dark'. Reactive so the app
  /// root can rebuild when the user changes it in Settings.
  late final ValueNotifier<String> themeMode =
      ValueNotifier<String>(_prefs.getString(_kThemeMode) ?? 'system');
  Future<void> setThemeMode(String m) async {
    themeMode.value = m;
    await _prefs.setString(_kThemeMode, m);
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
  Future<void> setNativeLang(String code) =>
      _prefs.setString(_kNativeLang, code);

  /// The country the user is currently in (display name) — its primary language
  /// becomes the other side, so the app opens ready to communicate there.
  String get country => _prefs.getString(_kCountry) ?? '';
  Future<void> setCountry(String c) => _prefs.setString(_kCountry, c);

  /// 'male' | 'female' — the owner's gender, for correct Thai pronouns/particles.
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
