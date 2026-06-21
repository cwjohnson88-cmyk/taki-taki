import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/phrasebook/phrase_matcher.dart';
import 'package:translation_app/phrasebook/phrasebook.dart';

void main() {
  group('phraseSimilarity', () {
    test('identical after normalization == 1.0', () {
      expect(phraseSimilarity('Where is the bathroom?', 'where is the bathroom'),
          1.0);
    });
    test('close paraphrase scores high', () {
      // "a" vs "the" — one token differs out of five.
      expect(phraseSimilarity('can I see a menu', 'Can I see the menu?'),
          greaterThan(0.6));
    });
    test('unrelated scores low', () {
      expect(phraseSimilarity('where is the train station', 'thank you'),
          lessThan(0.3));
    });
  });

  group('Phrasebook.lookup', () {
    final book = Phrasebook(
      const [
        Phrase(
          id: 'dine-menu',
          category: 'dining',
          verified: true,
          texts: {'en': 'Can I see the menu?', 'th': 'ขอดูเมนูได้ไหมครับ'},
          roman: {},
        ),
        Phrase(
          id: 'dine-veg',
          category: 'dining',
          verified: false, // needs review — should be ignored by default
          texts: {'en': 'I do not eat meat', 'th': 'ผมไม่กินเนื้อสัตว์'},
          roman: {},
        ),
      ],
      const {'en', 'th'},
    );

    test('matches a verified phrase and returns the target language', () {
      final m = book.lookup('can I see a menu', 'en', 'th');
      expect(m, isNotNull);
      expect(m!.target, 'ขอดูเมนูได้ไหมครับ');
    });

    test('skips unverified entries by default', () {
      final m = book.lookup('I dont eat meat', 'en', 'th');
      expect(m, isNull);
    });

    test('returns null for a language the book does not cover', () {
      final m = book.lookup('can I see a menu', 'en', 'es');
      expect(m, isNull);
    });

    test('no match falls through (null)', () {
      final m = book.lookup('where is the airport', 'en', 'th');
      expect(m, isNull);
    });
  });
}
