import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/safety/profanity.dart';

void main() {
  group('maskProfanity (Quick Chat / Phone Link outgoing)', () {
    test('masks an explicit English word, keeps the rest', () {
      expect(maskProfanity('this is shit', 'en'), 'this is —');
    });

    test('is case-insensitive and whole-word', () {
      expect(maskProfanity('SHIT happens here', 'en'), '— happens here');
      // substring shouldn't trip it (e.g. "class" contains "ass")
      expect(maskProfanity('a class assignment', 'en'), 'a class assignment');
    });

    test('masks Spanish via regional code (es-MX → es list)', () {
      expect(maskProfanity('que mierda', 'es-MX'), 'que —');
    });

    test('leaves clean text untouched', () {
      expect(maskProfanity('hello, how are you?', 'en'), 'hello, how are you?');
    });

    test('no list for a language → unchanged (e.g. Thai)', () {
      expect(maskProfanity('สวัสดี', 'th'), 'สวัสดี');
    });

    test('hasProfanity detects presence', () {
      expect(hasProfanity('what the fuck', 'en'), isTrue);
      expect(hasProfanity('good morning', 'en'), isFalse);
    });
  });
}
