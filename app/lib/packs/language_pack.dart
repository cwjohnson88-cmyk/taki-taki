/// In-app model for a language pack (see docs/language-pack-spec.md). Loads the
/// built <code>.pack.json (bundled asset for now; downloaded packs later) and
/// exposes the learning decks the Flashcards UI renders.
///
/// Each card's English gloss (the meaning shown to the learner) carries an
/// optional `gl` (and `gl2`) map of build-time translations keyed by language
/// code, so the meaning renders in the learner's own language. See
/// tools/translate_pack_glosses.py + docs/i18n-localization-plan.md (Part B).
library;

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

/// The gloss for [english] in [lang] (falls back to the English gloss). [g] is a
/// card's build-time translation map (`gl`/`gl2`), keyed by normalized code.
String gloss(Map<String, String>? g, String english, String lang) =>
    (g == null ? null : g[lang]) ?? english;

class AlphabetCard {
  const AlphabetCard(this.glyph, this.name, this.pron, this.sound, this.exWord,
      this.exMeaning,
      {this.gl, this.say = '', this.pronLoc});
  final String glyph, name, pron, sound, exWord, exMeaning;
  final Map<String, String>? gl; // exMeaning translations
  final Map<String, String>? pronLoc; // letter-name pron in the UI's own script

  /// Optional TTS override for the letter name. When a lone consonant expands
  /// to its full spoken name AND the pack's [name] also appends the mnemonic
  /// word, the word doubles (e.g. Thai ส "so suea" + เสือ → "so suea suea").
  /// Set [say] to a clean phonetic spelling to speak the name exactly once.
  final String say;
}

class NumberCard {
  const NumberCard(this.value, this.word, this.pron, [this.pronLoc = const {}]);
  final int value;
  final String word, pron;
  // UI-language code -> how to pronounce this number, written in that language's
  // own script (e.g. Thai "nèung" as Arabic phonetics for an Arabic learner).
  // Falls back to [pron] (Latin) when a UI language has no entry.
  final Map<String, String> pronLoc;
}

class VocabCard {
  const VocabCard(this.deck, this.en, this.target, this.pron, this.example,
      {this.gl, this.pronLoc});
  final String deck, en, target, pron, example;
  final Map<String, String>? gl; // en (meaning) translations
  final Map<String, String>? pronLoc; // pron in the UI's own script
}

class ClassifierCard {
  const ClassifierCard(this.classifier, this.pron, this.use, this.ex, this.exEn,
      {this.gl, this.gl2, this.pronLoc});
  final String classifier, pron, use, ex, exEn;
  final Map<String, String>? gl; // use
  final Map<String, String>? gl2; // exEn
  final Map<String, String>? pronLoc; // pron in the UI's own script
}

class CultureNote {
  const CultureNote(this.topic, this.tip, {this.gl, this.gl2});
  final String topic, tip;
  final Map<String, String>? gl; // topic
  final Map<String, String>? gl2; // tip
}

class ToneNote {
  const ToneNote(this.sound, this.desc, this.ex, this.exPron, {this.gl});
  final String sound, desc, ex, exPron;
  final Map<String, String>? gl; // desc
}

class PhraseCard {
  const PhraseCard(this.en, this.target, this.pron, this.cat, this.status);
  final String en, target, pron, cat, status;
}

class GrammarNote {
  const GrammarNote(this.topic, this.detail, this.ex, this.exPron,
      {this.gl, this.gl2});
  final String topic, detail, ex, exPron;
  final Map<String, String>? gl; // topic
  final Map<String, String>? gl2; // detail
}

class ExpressionCard {
  const ExpressionCard(this.en, this.target, this.pron, this.status,
      {this.gl, this.pronLoc});
  final String en, target, pron, status;
  final Map<String, String>? gl; // en (meaning) translations
  final Map<String, String>? pronLoc; // pron in the UI's own script
}

class LanguagePack {
  LanguagePack({
    required this.code,
    required this.name,
    required this.nativeName,
    required this.script,
    required this.pronLabel,
    required this.grammarLabel,
    required this.alphabet,
    required this.numbers,
    required this.vocab,
    required this.classifiers,
    required this.grammar,
    required this.expressions,
    required this.questions,
    required this.culture,
    required this.pronunciation,
    required this.phrasebook,
    this.deckGl = const <String, Map<String, String>>{},
    this.audio = true,
  });

  final String code, name, nativeName, script, pronLabel, grammarLabel;

  /// Vocab deck-name → per-language translations (for the Flashcards headers).
  final Map<String, Map<String, String>> deckGl;

  /// False when the pack ships without spoken audio (no bundled clips and no
  /// supported TTS voice — e.g. Khmer). The UI skips playback for these.
  final bool audio;
  final List<AlphabetCard> alphabet;
  final List<NumberCard> numbers;
  final List<VocabCard> vocab;
  final List<ClassifierCard> classifiers;
  final List<GrammarNote> grammar;
  final List<ExpressionCard> expressions;
  final List<ExpressionCard> questions;
  final List<CultureNote> culture;
  final List<ToneNote> pronunciation;
  final List<PhraseCard> phrasebook;

  /// Vocab decks in insertion order → { deckName: cards }.
  Map<String, List<VocabCard>> get vocabByDeck {
    final Map<String, List<VocabCard>> m = <String, List<VocabCard>>{};
    for (final VocabCard v in vocab) {
      (m[v.deck] ??= <VocabCard>[]).add(v);
    }
    return m;
  }

  static String _s(Map<dynamic, dynamic> j, String k) => (j[k] ?? '').toString();

  /// Parse a `{lang: text}` gloss-translation map (or null if absent).
  static Map<String, String>? _m(Map<dynamic, dynamic> j, String k) {
    final dynamic v = j[k];
    if (v is! Map) return null;
    final Map<String, String> out = <String, String>{};
    v.forEach((dynamic kk, dynamic vv) => out[kk.toString()] = vv.toString());
    return out.isEmpty ? null : out;
  }

  factory LanguagePack.fromJson(Map<String, dynamic> j) {
    List<Map<String, dynamic>> list(String k) =>
        ((j[k] ?? const <dynamic>[]) as List<dynamic>)
            .map((e) => (e as Map).cast<String, dynamic>())
            .toList();
    return LanguagePack(
      code: _s(j, 'code'),
      name: _s(j, 'name'),
      nativeName: _s(j, 'nativeName'),
      script: _s(j, 'script'),
      audio: j['audio'] is bool ? j['audio'] as bool : true,
      pronLabel: j['pronLabel'] == null || _s(j, 'pronLabel').isEmpty
          ? 'Pronunciation'
          : _s(j, 'pronLabel'),
      grammarLabel: j['grammarLabel'] == null || _s(j, 'grammarLabel').isEmpty
          ? 'Grammar'
          : _s(j, 'grammarLabel'),
      alphabet: list('alphabet')
          .map((e) => AlphabetCard(
              _s(e, 'c'),
              _s(e, 'name'),
              _s(e, 'pron'),
              _s(e, 'snd'),
              _s((e['ex'] ?? {}) as Map, 'w'),
              _s((e['ex'] ?? {}) as Map, 'm'),
              gl: _m(e, 'gl'),
              say: _s(e, 'say'),
              pronLoc: _m(e, 'pl')))
          .toList(),
      numbers: list('numbers')
          .map((e) => NumberCard(
              (e['v'] is int) ? e['v'] as int : int.tryParse(_s(e, 'v')) ?? 0,
              _s(e, 'w'), _s(e, 'pron'), _m(e, 'pl') ?? const <String, String>{}))
          .toList(),
      vocab: list('vocab')
          .map((e) => VocabCard(_s(e, 'deck'), _s(e, 'en'), _s(e, 't'),
              _s(e, 'pron'), _s(e, 'ex'),
              gl: _m(e, 'gl'), pronLoc: _m(e, 'pl')))
          .toList(),
      classifiers: list('classifiers')
          .map((e) => ClassifierCard(_s(e, 'c'), _s(e, 'pron'), _s(e, 'use'),
              _s(e, 'ex'), _s(e, 'exEn'),
              gl: _m(e, 'gl'), gl2: _m(e, 'gl2'), pronLoc: _m(e, 'pl')))
          .toList(),
      grammar: list('grammar')
          .map((e) => GrammarNote(_s(e, 'topic'), _s(e, 'detail'), _s(e, 'ex'),
              _s(e, 'exPron'),
              gl: _m(e, 'gl'), gl2: _m(e, 'gl2')))
          .toList(),
      expressions: list('expressions')
          .map((e) => ExpressionCard(
              _s(e, 'en'), _s(e, 't'), _s(e, 'pron'), _s(e, 'st'),
              gl: _m(e, 'gl'), pronLoc: _m(e, 'pl')))
          .toList(),
      questions: list('questions')
          .map((e) => ExpressionCard(
              _s(e, 'en'), _s(e, 't'), _s(e, 'pron'), _s(e, 'st'),
              gl: _m(e, 'gl'), pronLoc: _m(e, 'pl')))
          .toList(),
      culture: list('culture')
          .map((e) => CultureNote(_s(e, 'topic'), _s(e, 'tip'),
              gl: _m(e, 'gl'), gl2: _m(e, 'gl2')))
          .toList(),
      pronunciation: list('pronunciation')
          .map((e) => ToneNote(
              _s(e, 'sound'), _s(e, 'desc'), _s(e, 'ex'), _s(e, 'exPron'),
              gl: _m(e, 'gl')))
          .toList(),
      phrasebook: list('phrasebook')
          .map((e) => PhraseCard(_s(e, 'en'), _s(e, 't'), _s(e, 'pron'),
              _s(e, 'cat'), _s(e, 'st')))
          .toList(),
      deckGl: () {
        final dynamic dg = j['deckGl'];
        final Map<String, Map<String, String>> out =
            <String, Map<String, String>>{};
        if (dg is Map) {
          dg.forEach((dynamic k, dynamic v) {
            if (v is Map) {
              out[k.toString()] = v.map((dynamic kk, dynamic vv) =>
                  MapEntry(kk.toString(), vv.toString()));
            }
          });
        }
        return out;
      }(),
    );
  }

  /// Load a bundled pack by code; null if not present.
  static Future<LanguagePack?> loadBundled(String code) async {
    try {
      final String s =
          await rootBundle.loadString('assets/lang_packs/$code.pack.json');
      return LanguagePack.fromJson(jsonDecode(s) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }
}
