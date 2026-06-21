import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/pipeline/adapters/tesseract_text_recognizer.dart';

void main() {
  test('drops blank and pure-symbol/number lines, keeps text lines', () {
    const String raw = 'โรงพยาบาลปิดทำการใน\n'
        '\n'
        '<) % "\n'
        '1004 1 5\n'
        'วันนี้';
    final String out = tidyOcrText(raw);
    expect(out, 'โรงพยาบาลปิดทำการใน\nวันนี้');
  });

  test('keeps a line that has any letters even with symbols', () {
    const String raw = 'open 24/7\n***';
    expect(tidyOcrText(raw), 'open 24/7');
  });
}
