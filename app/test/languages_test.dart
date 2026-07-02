import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/languages.dart';

void main() {
  test('regional Spanish variants share one MT model but differ in accent', () {
    final es = languageFor('es');
    final mx = languageFor('es-MX');
    expect(es.mtCode, 'es');
    expect(mx.mtCode, 'es'); // same translation model
    expect(es.ttsLocale, isNot(mx.ttsLocale)); // different TTS voice
    expect(es.sttLocale, isNot(mx.sttLocale)); // different ASR accent
    expect(mx.sttLocale, 'es_MX');
    expect(mx.name, 'Spanish'); // only Spanish variant left after Spain (es) was dropped
  });

  test('Thai is available with its own locales', () {
    final th = languageFor('th');
    expect(th.name, 'Thai');
    expect(th.mtCode, 'th');
    expect(th.ttsLocale, 'th-TH');
    expect(th.sttLocale, 'th_TH');
  });

  test('unknown code degrades gracefully', () {
    final x = languageFor('xx-YY');
    expect(x.mtCode, 'xx');
    expect(x.sttLocale, 'xx_YY');
  });
}
