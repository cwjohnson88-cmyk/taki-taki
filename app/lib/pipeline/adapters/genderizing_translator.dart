/// Wraps a translator and makes its THAI output match the owner's gender — so
/// cloud (Google) and ML Kit translations get ผม/ครับ ↔ ฉัน/ค่ะ/คะ corrected,
/// not just phrasebook phrases. This is the edge over Google's own app, which
/// guesses one gender.
///
/// Only the Thai target is touched (other languages pass through). The female
/// particle (ค่ะ statement / คะ question) is chosen from whether the SOURCE text
/// is a question.
library;

import '../../languages.dart';
import '../../phrasebook/thai_gender.dart';
import '../pipeline_events.dart';
import '../translator.dart';

class GenderizingTranslator implements Translator {
  GenderizingTranslator(this._inner, this._gender);

  final Translator _inner;
  final Gender Function() _gender;

  @override
  Stream<MtEvent> translate(
      String text, LangCode sourceLang, LangCode targetLang) async* {
    final bool toThai = languageFor(targetLang).mtCode == 'th';
    final bool isQuestion = text.trim().endsWith('?');
    await for (final MtEvent e in _inner.translate(text, sourceLang, targetLang)) {
      if (!toThai) {
        yield e;
        continue;
      }
      switch (e) {
        case MtPartial(:final text):
          yield MtPartial(genderizeThai(text, _gender(), isQuestion: isQuestion));
        case MtFinal(:final text):
          yield MtFinal(genderizeThai(text, _gender(), isQuestion: isQuestion));
      }
    }
  }
}
