/// Live SLANG COMPREHENSION — the wrapper that makes the app understand relaxed,
/// street speech instead of returning a literal, nonsensical translation.
///
/// It sits OUTSIDE the normal MT engine (the sanctioned "wraps the Translator,
/// off the live loop" pattern from translator.dart) and consults a bundled
/// curated lexicon (assets/slang_lexicon.json, ~730 terms across 33 languages):
///
///   • Whole utterance IS a slang term ("no manches", "che", "やばい") → OVERRIDE
///     with the curated meaning. Deterministic, instant, works offline — the raw
///     engine would often go literal here.
///   • Slang appears INSIDE a longer sentence → let the engine translate, then
///     APPEND a compact gloss so the listener still gets what the slang meant.
///   • No slang → pass the engine's translation straight through, zero overhead.
///
/// Because it's local, it adds no network latency to the live loop.
library;

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../pipeline_events.dart';
import '../translator.dart';

class SlangGlossTranslator implements Translator {
  SlangGlossTranslator(this._inner);

  final Translator _inner;

  // sourceLang -> { normalizedTerm -> {m, reg, gl:{lang:meaning}} }
  static Map<String, Map<String, dynamic>>? _lex;
  static Future<void>? _loading;

  static Future<void> _ensureLoaded() {
    return _loading ??= () async {
      try {
        final String s =
            await rootBundle.loadString('assets/slang_lexicon.json');
        final Map<String, dynamic> j = jsonDecode(s) as Map<String, dynamic>;
        _lex = j.map((String k, dynamic v) =>
            MapEntry(k, (v as Map<String, dynamic>)));
      } catch (_) {
        _lex = <String, Map<String, dynamic>>{};
      }
    }();
  }

  static const String _edge = '¿¡!?.,:;"\'()[]…—-–«»।•*“”‘’';

  static String _norm(String s) {
    String t = s.trim().toLowerCase();
    // strip leading/trailing punctuation
    int a = 0, b = t.length;
    while (a < b && _edge.contains(t[a])) {
      a++;
    }
    while (b > a && _edge.contains(t[b - 1])) {
      b--;
    }
    t = t.substring(a, b);
    return t.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _base(String lang) =>
      lang.split(RegExp(r'[-_]')).first.toLowerCase();

  String _meaning(Map<String, dynamic> entry, String target) {
    final Map<String, dynamic>? gl = entry['gl'] as Map<String, dynamic>?;
    final String t = _base(target);
    final Object? loc = gl == null ? null : (gl[t] ?? gl[target]);
    if (loc is String && loc.trim().isNotEmpty) return loc;
    return (entry['m'] as String?) ?? '';
  }

  @override
  Stream<MtEvent> translate(
      String text, String sourceLang, String targetLang) async* {
    await _ensureLoaded();
    final Map<String, dynamic>? lex = _lex?[_base(sourceLang)];
    if (lex == null || lex.isEmpty) {
      yield* _inner.translate(text, sourceLang, targetLang);
      return;
    }

    final String n = _norm(text);

    // 1) Whole utterance is a known slang term → override with the real meaning.
    final dynamic whole = lex[n];
    if (whole is Map<String, dynamic>) {
      yield MtFinal(_meaning(whole, targetLang));
      return;
    }

    // 2) Otherwise translate normally, then annotate any slang found inside.
    String out = '';
    await for (final MtEvent e in _inner.translate(text, sourceLang, targetLang)) {
      if (e is MtFinal) {
        out = e.text;
      } else {
        yield e; // pass through partials unchanged
      }
    }

    final List<String> notes = <String>[];
    final Set<String> tokens = n.split(' ').toSet();
    final String padded = ' $n ';
    for (final MapEntry<String, dynamic> ent in lex.entries) {
      final String term = ent.key;
      final bool hit = term.contains(' ')
          ? padded.contains(' $term ')
          : tokens.contains(term);
      if (hit) {
        notes.add('$term = ${_meaning(ent.value as Map<String, dynamic>, targetLang)}');
        if (notes.length >= 3) break;
      }
    }

    if (notes.isEmpty) {
      yield MtFinal(out);
    } else {
      yield MtFinal('$out  〔${notes.join(' · ')}〕');
    }
  }
}
