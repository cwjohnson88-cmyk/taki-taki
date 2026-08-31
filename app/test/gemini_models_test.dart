/// Surviving a model retirement.
///
/// Gendered translation is the app's differentiator and, once the subscription
/// ships, something people have PAID for. Google retires Gemini models on a
/// schedule (the 2.0 family was already shut down by August 2026), so "the
/// model went away" is a routine event, not an edge case.
///
/// The distinction these tests protect: a RETIRED model must move the app to
/// the next one, while a rate limit or a server error must NOT — otherwise a
/// momentary blip pushes every user permanently onto a slower, dearer model.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/pipeline/adapters/gemini_models.dart';

void main() {
  setUp(GeminiModels.resetForTest);

  test('starts on the primary model', () {
    expect(GeminiModels.current, GeminiModels.cascade.first);
    expect(GeminiModels.current, 'gemini-2.5-flash');
  });

  test('the cascade has a real fallback behind the primary', () {
    expect(GeminiModels.cascade.length, greaterThanOrEqualTo(2),
        reason: 'one model is not a cascade — a retirement would end the '
            'feature outright');
    expect(GeminiModels.cascade.toSet().length, GeminiModels.cascade.length,
        reason: 'a duplicate entry silently wastes a retry');
  });

  group('advances only when the model is genuinely gone', () {
    test('404 not found', () {
      expect(
          GeminiModels.isModelGone(
              404, '{"error":{"message":"models/x is not found"}}'),
          isTrue);
    });

    test('400 no longer supported', () {
      expect(
          GeminiModels.isModelGone(
              400, '{"error":{"message":"model is not supported"}}'),
          isTrue);
    });

    test('400 deprecated', () {
      expect(GeminiModels.isModelGone(400, 'model deprecated, migrate'), isTrue);
    });
  });

  group('does NOT advance on transient failures', () {
    test('429 rate limit', () {
      expect(GeminiModels.isModelGone(429, 'Resource has been exhausted'),
          isFalse,
          reason: 'quota is temporary — retry the same model, do not demote '
              'the whole install to the expensive fallback');
    });

    test('503 overloaded', () {
      expect(GeminiModels.isModelGone(503, 'The model is overloaded'), isFalse);
    });

    test('500 server error', () {
      expect(GeminiModels.isModelGone(500, 'internal'), isFalse);
    });

    test('a 400 that is NOT about the model', () {
      expect(GeminiModels.isModelGone(400, 'Invalid JSON payload'), isFalse,
          reason: 'a malformed request is our bug, not a dead model');
    });
  });

  test('advance walks the whole list, then reports exhaustion', () {
    for (int i = 1; i < GeminiModels.cascade.length; i++) {
      expect(GeminiModels.advance(), isTrue);
      expect(GeminiModels.current, GeminiModels.cascade[i]);
    }
    expect(GeminiModels.advance(), isFalse,
        reason: 'exhausted — the caller must fall back off Gemini entirely');
  });

  test('the switch sticks, so the cost is one round-trip not every call', () {
    GeminiModels.advance();
    final String after = GeminiModels.current;
    expect(GeminiModels.current, after);
    expect(after, isNot(GeminiModels.cascade.first));
  });
}
