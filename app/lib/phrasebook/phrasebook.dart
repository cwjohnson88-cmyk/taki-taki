/// The verified phrasebook: human-checked phrase pairs that the app prefers over
/// machine translation. Loaded from the bundled asset (built from
/// data/phrasebook/phrases.csv by tools/build_phrasebook.py).
library;

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../languages.dart';
import '../pipeline/pipeline_events.dart' show LangCode;
import 'phrase_matcher.dart';

class Phrase {
  const Phrase({
    required this.id,
    required this.category,
    required this.verified,
    required this.texts,
    required this.roman,
    this.notes = '',
  });

  final String id;
  final String category;
  final bool verified;
  final Map<String, String> texts; // book-lang -> text (e.g. en, th)
  final Map<String, String> roman; // book-lang -> romanization
  final String notes;

  factory Phrase.fromJson(Map<String, dynamic> j) => Phrase(
        id: j['id'] as String,
        category: (j['category'] ?? '') as String,
        verified: (j['verified'] ?? false) as bool,
        texts: Map<String, String>.from(j['texts'] as Map),
        roman: Map<String, String>.from((j['roman'] ?? {}) as Map),
        notes: (j['notes'] ?? '') as String,
      );
}

class PhraseMatch {
  const PhraseMatch(this.phrase, this.score, this.target);
  final Phrase phrase;
  final double score;
  final String target; // verified translation in the requested language
}

class Phrasebook {
  Phrasebook(this.phrases, this.languages);

  final List<Phrase> phrases;
  final Set<String> languages; // book languages, e.g. {en, th}

  static Future<Phrasebook> load() async {
    final String raw =
        await rootBundle.loadString('assets/phrasebook/phrasebook.json');
    final Map<String, dynamic> j = jsonDecode(raw) as Map<String, dynamic>;
    final List<Phrase> phrases = (j['phrases'] as List)
        .map((e) => Phrase.fromJson(e as Map<String, dynamic>))
        .toList();
    final Set<String> langs =
        (j['languages'] as List).map((e) => e as String).toSet();
    return Phrasebook(phrases, langs);
  }

  /// Empty book (used when the asset is missing) — always falls through to MT.
  factory Phrasebook.empty() => Phrasebook(const [], const {});

  /// Find the best verified phrase whose [srcLang] text matches [input] and that
  /// has a [tgtLang] translation. Returns null below [threshold] or when either
  /// language isn't covered by the book.
  PhraseMatch? lookup(
    String input,
    LangCode srcLang,
    LangCode tgtLang, {
    double threshold = 0.6,
    bool verifiedOnly = true,
  }) {
    final String? src = _bookLang(srcLang);
    final String? tgt = _bookLang(tgtLang);
    if (src == null || tgt == null) return null;

    Phrase? best;
    double bestScore = 0;
    for (final Phrase p in phrases) {
      if (verifiedOnly && !p.verified) continue;
      final String? s = p.texts[src];
      final String? t = p.texts[tgt];
      if (s == null || s.isEmpty || t == null || t.isEmpty) continue;
      final double score = phraseSimilarity(input, s);
      if (score > bestScore) {
        bestScore = score;
        best = p;
      }
    }
    if (best != null && bestScore >= threshold) {
      return PhraseMatch(best, bestScore, best.texts[tgt]!);
    }
    return null;
  }

  /// Map an app [LangCode] to a book language key (or null if not covered).
  String? _bookLang(LangCode code) {
    final String mt = languageFor(code).mtCode;
    return languages.contains(mt) ? mt : null;
  }
}
