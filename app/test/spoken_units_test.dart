// Punctuation must never become its own highlight/TTS unit — French spacing
// ("Ça va ?") once made the Learn break-it-up read "point d'interrogation".
import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/text/word_segmenter.dart';
import 'package:translation_app/ui/spoken_text.dart';

void main() {
  test('French bare "?" merges into the previous word', () {
    expect(syllabify('Ça va ?', 'fr'), <String>['Ça', 'va ?']);
    expect(syllabify('Qu’est-ce que c’est ?!', 'fr'),
        <String>['Qu’est-ce', 'que', 'c’est ?!']);
  });

  test('Spanish leading ¿ attaches forward', () {
    expect(mergePunctUnits(<String>['¿', 'Cómo', 'estás', '?'], joiner: ' '),
        <String>['¿ Cómo', 'estás ?']);
  });

  test('CJK punctuation grapheme merges without a space', () {
    expect(mergePunctUnits(<String>['你', '好', '。'], joiner: ''),
        <String>['你', '好。']);
  });

  test('sayableUnit strips edge punctuation for TTS', () {
    expect(sayableUnit('va ?'), 'va');
    expect(sayableUnit('¿Cómo'), 'Cómo');
    expect(sayableUnit('好。'), '好');
    expect(sayableUnit('?!'), ''); // nothing speakable → caller skips
    expect(sayableUnit("c'est ?"), "c'est"); // inner apostrophe kept
  });

  test('punctuation-only input still yields one displayable unit', () {
    expect(mergePunctUnits(<String>['?', '!'], joiner: ' '), <String>['? !']);
  });
}
