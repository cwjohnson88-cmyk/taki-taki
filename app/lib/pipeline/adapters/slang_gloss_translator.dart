/// Live SLANG COMPREHENSION — the wrapper that makes the app understand relaxed,
/// street speech instead of returning a literal, nonsensical translation.
///
/// It sits OUTSIDE the normal MT engine (the sanctioned "wraps the Translator,
/// off the live loop" pattern from translator.dart) and consults a bundled
/// curated lexicon (assets/slang_lexicon.json, ~755 terms across 33 languages):
///
///   • Whole utterance IS a slang term ("no manches", "che", "やばい") → OVERRIDE
///     with the curated meaning. Deterministic, instant, works offline — the raw
///     engine would often go literal here.
///   • Slang appears INSIDE a longer sentence → let the engine translate, then
///     APPEND a compact gloss so the listener still gets what the slang meant.
///   • No slang → pass the engine's translation straight through, zero overhead.
///
/// Direction: pass [myLang] on bidirectional screens (Quick Chat) so the gloss
/// only fires when translating INTO your language (comprehension) — never when
/// you're composing outbound. Leave it null on always-incoming screens (Listen,
/// Camera). Local lookup → no network latency on the live loop.
library;

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../pipeline_events.dart';
import '../translator.dart';

class SlangGlossTranslator implements Translator {
  SlangGlossTranslator(this._inner, {this._myLang});

  final Translator _inner;
  final String Function()? _myLang;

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

  static String _stripEdge(String s) {
    int a = 0, b = s.length;
    while (a < b && _edge.contains(s[a])) {
      a++;
    }
    while (b > a && _edge.contains(s[b - 1])) {
      b--;
    }
    return s.substring(a, b);
  }

  static String _norm(String s) =>
      _stripEdge(s.trim().toLowerCase()).replaceAll(RegExp(r'\s+'), ' ').trim();

  static String _base(String lang) =>
      lang.split(RegExp(r'[-_]')).first.toLowerCase();

  static String _meaning(Map<String, dynamic> entry, String target) {
    final Map<String, dynamic>? gl = entry['gl'] as Map<String, dynamic>?;
    final String t = _base(target);
    final Object? loc = gl == null ? null : (gl[t] ?? gl[target]);
    if (loc is String && loc.trim().isNotEmpty) return loc;
    return (entry['m'] as String?) ?? '';
  }

  /// If the WHOLE input is a known slang term of [source], its curated meaning in
  /// [target]; else null. Loads the lexicon on first use.
  static Future<String?> overrideMeaning(
      String text, String source, String target) async {
    await _ensureLoaded();
    final Map<String, dynamic>? lex = _lex?[_base(source)];
    if (lex == null) return null;
    final dynamic e = lex[_norm(text)];
    return (e is Map<String, dynamic>) ? _meaning(e, target) : null;
  }

  /// [engineOut] with a compact 〔term = meaning〕 gloss appended for any slang
  /// found INSIDE [original]. Assumes the lexicon is already loaded.
  static String annotate(
      String original, String engineOut, String source, String target) {
    final Map<String, dynamic>? lex = _lex?[_base(source)];
    if (lex == null || lex.isEmpty) return engineOut;
    final String n = _norm(original);
    // Strip punctuation OFF each token so "güey," still matches "güey".
    final Set<String> tokens =
        n.split(' ').map(_stripEdge).where((String t) => t.isNotEmpty).toSet();
    final String padded = ' ${n.replaceAll(RegExp('[,;.!?]'), ' ')} ';
    final List<String> notes = <String>[];
    for (final MapEntry<String, dynamic> ent in lex.entries) {
      final String term = ent.key;
      final bool hit = term.contains(' ')
          ? padded.contains(' $term ')
          : tokens.contains(term);
      if (hit) {
        notes.add(
            '$term = ${_meaning(ent.value as Map<String, dynamic>, target)}');
        if (notes.length >= 3) break;
      }
    }
    return notes.isEmpty ? engineOut : '$engineOut  〔${notes.join(' · ')}〕';
  }

  /// One-shot glossing for callers that already translated (e.g. Message's
  /// auto-detect path): override if the whole thing is slang, else annotate.
  static Future<String> gloss(
      String original, String engineOut, String source, String target) async {
    final String? ov = await overrideMeaning(original, source, target);
    if (ov != null) return ov;
    return annotate(original, engineOut, source, target);
  }

  @override
  Stream<MtEvent> translate(
      String text, String sourceLang, String targetLang) async* {
    // On bidirectional screens, only gloss when translating INTO the user's own
    // language (reading the other person) — never when composing outbound.
    final String? mine = _myLang?.call();
    final bool comprehension =
        mine == null || _base(targetLang) == _base(mine);
    if (!comprehension) {
      yield* _inner.translate(text, sourceLang, targetLang);
      return;
    }

    final String? ov = await overrideMeaning(text, sourceLang, targetLang);
    if (ov != null) {
      yield MtFinal(ov);
      return;
    }

    String out = '';
    await for (final MtEvent e
        in _inner.translate(text, sourceLang, targetLang)) {
      if (e is MtFinal) {
        out = e.text;
      } else {
        yield e; // pass partials through
      }
    }
    yield MtFinal(annotate(text, out, sourceLang, targetLang));
  }
}
