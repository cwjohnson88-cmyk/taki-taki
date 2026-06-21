/// A Translator that prefers the verified phrasebook, falling back to a real
/// translator (ML Kit today, cloud later) when no phrase matches.
///
/// Thai output is rendered in the owner's gender (supplied by [_gender]), so a
/// female user gets ฉัน/ค่ะ and a male user gets ผม/ครับ — the thing general MT
/// gets wrong.
library;

import '../../phrasebook/phrasebook.dart';
import '../../phrasebook/thai_gender.dart';
import '../pipeline_events.dart';
import '../translator.dart';

class PhrasebookTranslator implements Translator {
  PhrasebookTranslator(this._book, this._fallback, this._gender,
      {this.threshold = 0.62});

  final Phrasebook _book;
  final Translator _fallback;
  final Gender Function() _gender; // read live so a setting change takes effect
  final double threshold;

  @override
  Stream<MtEvent> translate(
      String text, LangCode sourceLang, LangCode targetLang) async* {
    final PhraseMatch? match = _book.lookup(
        text, sourceLang, targetLang, _gender(), threshold: threshold);
    if (match != null) {
      yield MtFinal(match.target);
      return;
    }
    yield* _fallback.translate(text, sourceLang, targetLang);
  }
}
