/// The verified phrasebook: human-checked phrase pairs that the app prefers over
/// machine translation. Loaded from the bundled asset (built from
/// data/phrasebook/phrases.csv by tools/build_phrasebook.py).
///
/// Thai output is rendered in the owner's [Gender] (see thai_gender.dart).
library;

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../languages.dart';
import '../pipeline/pipeline_events.dart' show LangCode;
import 'phrase_matcher.dart';
import 'thai_gender.dart';

class Phrase {
  const Phrase({
    required this.id,
    required this.category,
    required this.verified,
    required this.en,
    required this.th,
    required this.question,
    this.thFemale = '',
    this.roman = '',
    this.notes = '',
  });

  final String id;
  final String category;
  final bool verified;
  final String en;
  final String th; // canonical MALE Thai
  final String thFemale; // explicit female override ('' = derive)
  final bool question; // selects the female particle
  final String roman;
  final String notes;

  /// Thai rendered for [g] (male canonical; female override or derived).
  String thFor(Gender g) {
    if (g == Gender.male) return th;
    if (thFemale.isNotEmpty) return thFemale;
    return genderizeThai(th, g, isQuestion: question);
  }

  factory Phrase.fromJson(Map<String, dynamic> j) => Phrase(
        id: j['id'] as String,
        category: (j['category'] ?? '') as String,
        verified: (j['verified'] ?? false) as bool,
        en: (j['en'] ?? '') as String,
        th: (j['th'] ?? '') as String,
        thFemale: (j['th_female'] ?? '') as String,
        question: (j['question'] ?? false) as bool,
        roman: (j['roman'] ?? '') as String,
        notes: (j['notes'] ?? '') as String,
      );
}

class PhraseMatch {
  const PhraseMatch(this.phrase, this.score, this.target);
  final Phrase phrase;
  final double score;
  final String target; // verified translation in the requested language/gender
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

  factory Phrasebook.empty() => Phrasebook(const [], const {});

  /// Find the best verified phrase matching [input] (in [srcLang]) and return
  /// its [tgtLang] translation, rendered in [gender] when the target is Thai.
  PhraseMatch? lookup(
    String input,
    LangCode srcLang,
    LangCode tgtLang,
    Gender gender, {
    double threshold = 0.62,
    bool verifiedOnly = true,
  }) {
    final String? src = _bookLang(srcLang);
    final String? tgt = _bookLang(tgtLang);
    if (src == null || tgt == null) return null;

    Phrase? best;
    double bestScore = 0;
    for (final Phrase p in phrases) {
      if (verifiedOnly && !p.verified) continue;
      final double score = _scoreFor(input, p, src, gender);
      if (score > bestScore) {
        bestScore = score;
        best = p;
      }
    }
    if (best != null && bestScore >= threshold) {
      final String target =
          tgt == 'th' ? best.thFor(gender) : _textFor(best, tgt, gender);
      return PhraseMatch(best, bestScore, target);
    }
    return null;
  }

  double _scoreFor(String input, Phrase p, String src, Gender gender) {
    if (src == 'en') return phraseSimilarity(input, p.en);
    if (src == 'th') {
      // The other speaker's gender is unknown — match against both forms.
      final double m = phraseSimilarity(input, p.th);
      final double f =
          phraseSimilarity(input, genderizeThai(p.th, Gender.female, isQuestion: p.question));
      return m > f ? m : f;
    }
    return 0;
  }

  String _textFor(Phrase p, String bookLang, Gender gender) {
    if (bookLang == 'en') return p.en;
    if (bookLang == 'th') return p.thFor(gender);
    return '';
  }

  String? _bookLang(LangCode code) {
    final String mt = languageFor(code).mtCode;
    return languages.contains(mt) ? mt : null;
  }
}
