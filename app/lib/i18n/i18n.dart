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

class I18n {
  static Map<String, String> _base = const <String, String>{}; // English
  static Map<String, String> _over = const <String, String>{}; // native lang
  static String _lang = 'en';

  static String get lang => _lang;

  /// Load the English base (always) and the [code] overlay (if not English and
  /// a bundle exists). Safe to call again when the language changes.
  static Future<void> load(String? code) async {
    _base = await _read('en');
    final String c = _norm(code);
    if (c == 'en') {
      _over = const <String, String>{};
      _lang = 'en';
      return;
    }
    final Map<String, String> o = await _read(c);
    _over = o;
    _lang = o.isEmpty ? 'en' : c;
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
