import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/phrasebook/phrase_matcher.dart';
import 'package:translation_app/phrasebook/phrasebook.dart';
import 'package:translation_app/phrasebook/thai_gender.dart';

void main() {
  group('phraseSimilarity', () {
    test('identical after normalization == 1.0', () {
      expect(phraseSimilarity('Where is the bathroom?', 'where is the bathroom'),
          1.0);
    });
    test('close paraphrase scores high', () {
      expect(phraseSimilarity('can I see a menu', 'Can I see the menu?'),
          greaterThan(0.6));
    });
    test('unrelated scores low', () {
      expect(phraseSimilarity('where is the train station', 'thank you'),
          lessThan(0.3));
    });
  });

  group('genderizeThai', () {
    test('male is unchanged', () {
      expect(genderizeThai('ผมไม่เข้าใจครับ', Gender.male, isQuestion: false),
          'ผมไม่เข้าใจครับ');
    });
    test('female swaps pronoun + statement particle', () {
      expect(genderizeThai('ผมไม่เข้าใจครับ', Gender.female, isQuestion: false),
          'ฉันไม่เข้าใจค่ะ');
    });
    test('female question particle is คะ', () {
      expect(genderizeThai('เท่าไหร่ครับ', Gender.female, isQuestion: true),
          'เท่าไหร่คะ');
    });
    test('bidirectional: forces a female form to male', () {
      // an LLM wrongly produced female forms for a male speaker
      expect(genderizeThai('ฉันหิวค่ะ', Gender.male, isQuestion: false),
          'ผมหิวครับ');
    });
  });

  group('detectThaiGender', () {
    test('female particle → female', () {
      expect(detectThaiGender('สวัสดีค่ะ'), Gender.female);
      expect(detectThaiGender('เท่าไหร่คะ'), Gender.female);
    });
    test('male particle → male', () {
      expect(detectThaiGender('สวัสดีครับ'), Gender.male);
    });
    test('female pronoun → female', () {
      expect(detectThaiGender('ฉันไม่เข้าใจ'), Gender.female);
    });
    test('no marker → null', () {
      expect(detectThaiGender('ห้องน้ำอยู่ที่ไหน'), isNull);
    });
  });

  group('Phrasebook.lookup with gender', () {
    final book = Phrasebook(
      const [
        Phrase(
          id: 'dine-menu',
          category: 'dining',
          verified: true,
          en: 'Can I see the menu?',
          th: 'ขอดูเมนูได้ไหมครับ',
          question: true,
        ),
        Phrase(
          id: 'greet-thanks',
          category: 'greetings',
          verified: true,
          en: 'Thank you',
          th: 'ขอบคุณครับ',
          question: false,
        ),
      ],
      const {'en', 'th'},
    );

    test('male gets ครับ', () {
      final m = book.lookup('thank you', 'en', 'th', Gender.male);
      expect(m!.target, 'ขอบคุณครับ');
    });

    test('female gets ค่ะ', () {
      final m = book.lookup('thank you', 'en', 'th', Gender.female);
      expect(m!.target, 'ขอบคุณค่ะ');
    });

    test('female question phrase gets คะ', () {
      final m = book.lookup('can I see a menu', 'en', 'th', Gender.female);
      expect(m!.target, 'ขอดูเมนูได้ไหมคะ');
    });

    test('returns null for an uncovered language', () {
      expect(book.lookup('thank you', 'en', 'es', Gender.male), isNull);
    });
  });
}
