import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/phrasebook/thai_gender.dart';
import 'package:translation_app/pipeline/adapters/genderizing_translator.dart';
import 'package:translation_app/pipeline/pipeline_events.dart';
import 'package:translation_app/pipeline/translator.dart';

class _FakeTr implements Translator {
  _FakeTr(this.out);
  final String out;
  @override
  Stream<MtEvent> translate(String t, LangCode s, LangCode tg) async* {
    yield MtFinal(out);
  }
}

String _final(List<MtEvent> es) => (es.single as MtFinal).text;

void main() {
  test('female: cloud Thai gets ฉัน/ค่ะ', () async {
    final g = GenderizingTranslator(
        _FakeTr('ผมไม่เข้าใจครับ'), () => Gender.female);
    final es = await g.translate('I do not understand', 'en', 'th').toList();
    expect(_final(es), 'ฉันไม่เข้าใจค่ะ');
  });

  test('female question uses คะ', () async {
    final g = GenderizingTranslator(_FakeTr('เท่าไหร่ครับ'), () => Gender.female);
    final es = await g.translate('How much?', 'en', 'th').toList();
    expect(_final(es), 'เท่าไหร่คะ');
  });

  test('male: unchanged', () async {
    final g = GenderizingTranslator(_FakeTr('ผมไม่เข้าใจครับ'), () => Gender.male);
    final es = await g.translate('x', 'en', 'th').toList();
    expect(_final(es), 'ผมไม่เข้าใจครับ');
  });

  test('non-Thai target passes through untouched', () async {
    final g = GenderizingTranslator(_FakeTr('hello'), () => Gender.female);
    final es = await g.translate('x', 'th', 'en').toList();
    expect(_final(es), 'hello');
  });
}
