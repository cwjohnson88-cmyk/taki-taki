import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/pipeline/adapters/tesseract_text_recognizer.dart';

void main() {
  // Two lines: the first has a high-confidence real word and a low-confidence
  // gibberish word; the second line is all low-confidence noise.
  const String hocr = '''
<div class='ocr_page'>
 <span class='ocr_line' title="bbox 0 0 100 20">
  <span class='ocrx_word' title='bbox 1 1 50 20; x_wconf 92'>โรงพยาบาล</span>
  <span class='ocrx_word' title='bbox 51 1 99 20; x_wconf 18'>เลิ7/</span>
 </span>
 <span class='ocr_line' title="bbox 0 21 100 40">
  <span class='ocrx_word' title='bbox 1 21 50 40; x_wconf 12'>%</span>
  <span class='ocrx_word' title='bbox 51 21 99 40; x_wconf 9'>&lt;)</span>
 </span>
</div>
''';

  test('keeps confident words, drops low-confidence gibberish', () {
    final String out = cleanHocr(hocr, minConfidence: 55);
    expect(out, 'โรงพยาบาล');
  });

  test('lower threshold keeps more', () {
    final String out = cleanHocr(hocr, minConfidence: 10);
    expect(out.contains('โรงพยาบาล'), isTrue);
    expect(out.contains('เลิ7/'), isTrue);
  });

  test('unescapes entities and strips empty lines', () {
    final String out = cleanHocr(hocr, minConfidence: 5);
    expect(out.contains('<)'), isTrue); // &lt;) unescaped
    expect(out.split('\n').length, 2); // two non-empty lines
  });
}
