/// A Translator that prefers the verified phrasebook, falling back to a real
/// translator (ML Kit today, cloud later) when no phrase matches.
///
/// This is the whole point of the phrasebook: for the common travel phrases a
/// human has verified, return the guaranteed-correct translation; for everything
/// else, defer to MT. It sits behind the same Translator interface, so the
/// TurnMachine doesn't change.
library;

import '../../phrasebook/phrasebook.dart';
import '../pipeline_events.dart';
import '../translator.dart';

class PhrasebookTranslator implements Translator {
  PhrasebookTranslator(this._book, this._fallback, {this.threshold = 0.62});

  final Phrasebook _book;
  final Translator _fallback;
  final double threshold;

  @override
  Stream<MtEvent> translate(
      String text, LangCode sourceLang, LangCode targetLang) async* {
    final PhraseMatch? match =
        _book.lookup(text, sourceLang, targetLang, threshold: threshold);
    if (match != null) {
      yield MtFinal(match.target);
      return;
    }
    yield* _fallback.translate(text, sourceLang, targetLang);
  }
}
