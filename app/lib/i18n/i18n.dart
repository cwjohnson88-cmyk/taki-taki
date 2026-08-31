/// App localization (i18n). The whole UI renders in the owner's native language.
///
/// Strings live in `assets/i18n/en.json` (the hand-written source of truth) and
/// are machine-translated at BUILD time into `assets/i18n/<lang>.json` by
/// `tools/build_i18n.py` (zero runtime cost, matches the pack pipeline). At
/// startup we load the English base + the owner-language overlay; `tr(key)`
/// returns the overlay value, falling back to English, then the key itself.
///
/// Usage: `tr('save')`, or `trv('phraseNofM', {'n': '2', 'm': '10'})`.
library;

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../languages.dart';

/// Every UI-locale bundle build_i18n.py produces (assets/i18n/<code>.json).
const List<String> kI18nBundleCodes = [
  'ar', 'zh', 'fr', 'de', 'hi', 'id', 'it', 'ja', 'ko', 'pt', 'ru', 'es', 'th',
  'tr', 'vi', 'nl', 'sv', 'pl', 'tl', 'no', 'da', 'fa', 'fi', 'uk', 'cs',
  'ms', 'ur', 'sw', 'he', 'el', 'bn', 'km', 'ro', 'pa', 'ta', 'yue',
];

class I18n {
  static Map<String, String> _base = const <String, String>{}; // English
  static Map<String, String> _over = const <String, String>{}; // native lang
  static String _lang = 'en';
  // Every bundle, preloaded, so trIn() can look up ANY conversation language's
  // phrase synchronously (e.g. a Quick Chat box showing Thai needs its "Tap to
  // type" in Thai, regardless of the owner's own UI language).
  static final Map<String, Map<String, String>> _all = <String, Map<String, String>>{};

  static String get lang => _lang;

  /// Load the English base (always) and the [code] overlay (if not English and
  /// a bundle exists). Safe to call again when the language changes.
  static Future<void> load(String? code) async {
    // Reuse the in-memory cache so switching languages is INSTANT after the
    // first load — never re-read a bundle from assets that we already have.
    _base = _all['en'] ??= await _read('en');
    final String c = _norm(code);
    if (c == 'en') {
      _over = const <String, String>{};
      _lang = 'en';
    } else {
      final Map<String, String> o = _all[c] ??= await _read(c);
      _over = o;
      _lang = o.isEmpty ? 'en' : c;
    }
    // Small JSON files, one-time cost — lets trIn() stay synchronous.
    for (final String b in kI18nBundleCodes) {
      _all[b] ??= await _read(b);
    }
  }

  /// The translation of [key] as it reads in [langCode] SPECIFICALLY — not
  /// the app's own UI language. Falls back to English if that language has
  /// no bundle (e.g. a language pack without full UI localization yet).
  static String trIn(String key, String langCode) {
    final String c = _norm(langCode);
    final Map<String, String>? bundle = _all[c];
    return bundle?[key] ?? _base[key] ?? key;
  }

  /// Normalize an app language code to its i18n bundle name (regional variants
  /// share a base, e.g. es-MX → es).
  static String _norm(String? code) {
    final String c = (code ?? 'en').toLowerCase();
    if (c.startsWith('es')) return 'es';
    if (c.startsWith('pt')) return 'pt';
    if (c.startsWith('zh')) return 'zh';
    return c.split(RegExp(r'[-_]')).first;
  }

  static Future<Map<String, String>> _read(String c) async {
    try {
      final String s = await rootBundle.loadString('assets/i18n/$c.json');
      final Map<String, dynamic> j = jsonDecode(s) as Map<String, dynamic>;
      return j.map((String k, dynamic v) => MapEntry(k, v.toString()));
    } catch (_) {
      return const <String, String>{};
    }
  }

  static String tr(String key) => _over[key] ?? _base[key] ?? key;

  static String trv(String key, Map<String, String> vars) {
    String s = tr(key);
    vars.forEach((String k, String v) => s = s.replaceAll('{$k}', v));
    return s;
  }
}

/// Shorthand: the translated string for [key].
String tr(String key) => I18n.tr(key);

/// Shorthand: [key] with `{name}` placeholders filled from [vars].
String trv(String key, Map<String, String> vars) => I18n.trv(key, vars);

/// A language's display name in the CURRENT UI language — e.g. Thai shown as
/// "タイ語" to a Japanese user, "ภาษาไทย" is `languageNativeName`. Use THIS for
/// every language label the OWNER reads (home bar, Settings, pickers, headers).
/// Falls back to the English name when a bundle lacks the key. For a label the
/// OTHER person reads (their own-language button in Quick Chat), keep
/// `languageNativeName` so they see it in their own script.
String languageLabel(String code) {
  final String key = 'lang_${languageFor(code).mtCode}';
  final String v = I18n.tr(key);
  return v == key ? languageName(code) : v;
}
