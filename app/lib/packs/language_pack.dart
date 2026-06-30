/// In-app model for a language pack (see docs/language-pack-spec.md). Loads the
/// built <code>.pack.json (bundled asset for now; downloaded packs later) and
/// exposes the learning decks the Flashcards UI renders.
library;

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

class AlphabetCard {
  const AlphabetCard(
      this.glyph, this.name, this.pron, this.sound, this.exWord, this.exMeaning);
  final String glyph, name, pron, sound, exWord, exMeaning;
}

class NumberCard {
  const NumberCard(this.value, this.word, this.pron);
  final int value;
  final String word, pron;
}

class VocabCard {
  const VocabCard(this.deck, this.en, this.target, this.pron, this.example);
  final String deck, en, target, pron, example;
}

class ClassifierCard {
  const ClassifierCard(this.classifier, this.pron, this.use, this.ex, this.exEn);
  final String classifier, pron, use, ex, exEn;
}

class CultureNote {
  const CultureNote(this.topic, this.tip);
  final String topic, tip;
}

class ToneNote {
  const ToneNote(this.sound, this.desc, this.ex, this.exPron);
  final String sound, desc, ex, exPron;
}

class PhraseCard {
  const PhraseCard(this.en, this.target, this.pron, this.cat, this.status);
  final String en, target, pron, cat, status;
}

class GrammarNote {
  const GrammarNote(this.topic, this.detail, this.ex, this.exPron);
  final String topic, detail, ex, exPron;
}

class ExpressionCard {
  const ExpressionCard(this.en, this.target, this.pron, this.status);
  final String en, target, pron, status;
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
    this.audio = true,
  });

  final String code, name, nativeName, script, pronLabel, grammarLabel;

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
          .map((e) => AlphabetCard(_s(e, 'c'), _s(e, 'name'), _s(e, 'pron'),
              _s(e, 'snd'), _s((e['ex'] ?? {}) as Map, 'w'),
              _s((e['ex'] ?? {}) as Map, 'm')))
          .toList(),
      numbers: list('numbers')
          .map((e) => NumberCard(
              (e['v'] is int) ? e['v'] as int : int.tryParse(_s(e, 'v')) ?? 0,
              _s(e, 'w'), _s(e, 'pron')))
          .toList(),
      vocab: list('vocab')
          .map((e) => VocabCard(_s(e, 'deck'), _s(e, 'en'), _s(e, 't'),
              _s(e, 'pron'), _s(e, 'ex')))
          .toList(),
      classifiers: list('classifiers')
          .map((e) => ClassifierCard(_s(e, 'c'), _s(e, 'pron'), _s(e, 'use'),
              _s(e, 'ex'), _s(e, 'exEn')))
          .toList(),
      grammar: list('grammar')
          .map((e) => GrammarNote(_s(e, 'topic'), _s(e, 'detail'),
              _s(e, 'ex'), _s(e, 'exPron')))
          .toList(),
      expressions: list('expressions')
          .map((e) => ExpressionCard(
              _s(e, 'en'), _s(e, 't'), _s(e, 'pron'), _s(e, 'st')))
          .toList(),
      questions: list('questions')
          .map((e) => ExpressionCard(
              _s(e, 'en'), _s(e, 't'), _s(e, 'pron'), _s(e, 'st')))
          .toList(),
      culture: list('culture')
          .map((e) => CultureNote(_s(e, 'topic'), _s(e, 'tip')))
          .toList(),
      pronunciation: list('pronunciation')
          .map((e) => ToneNote(
              _s(e, 'sound'), _s(e, 'desc'), _s(e, 'ex'), _s(e, 'exPron')))
          .toList(),
      phrasebook: list('phrasebook')
          .map((e) => PhraseCard(_s(e, 'en'), _s(e, 't'), _s(e, 'pron'),
              _s(e, 'cat'), _s(e, 'st')))
          .toList(),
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
