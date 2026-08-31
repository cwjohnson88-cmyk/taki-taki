/// Which Gemini model the app talks to — and what it does when that model dies.
///
/// WHY THIS FILE EXISTS: Google retires Gemini models on a schedule. By August
/// 2026 `gemini-2.0-flash` and `gemini-2.0-flash-lite` were already shut down
/// and `gemini-2.5-flash-lite` had stopped accepting new users. The model id
/// used to be hardcoded in four separate files, so a retirement would have
/// broken gendered translation, the Learn lessons and the number reader all at
/// once — on phones already installed, with no way to fix it but an app update
/// that every user has to accept.
///
/// Gendered translation is the app's headline differentiator and, once the
/// subscription ships, something people have PAID for. It cannot be one
/// deprecation notice away from silently degrading.
///
/// So: one list, tried in order, and the first one that answers is remembered
/// for the rest of the session. A retirement costs a few hundred milliseconds
/// once, instead of taking the feature down.
library;

import 'package:flutter/foundation.dart';

abstract final class GeminiModels {
  /// Tried in order. Keep the newest KNOWN-GOOD first and always keep at least
  /// one older stable entry behind it — a brand-new model can also be pulled,
  /// or be unavailable on a particular key's tier.
  ///
  /// Verified against ai.google.dev/gemini-api/docs/models on 2026-08-12:
  /// 2.5-flash supported; the 2.0 family shut down.
  static const List<String> cascade = <String>[
    'gemini-2.5-flash', // current default: best price/latency for short text
    'gemini-flash-latest', // moving alias — survives a rename of the above
    'gemini-2.5-pro', // slower and dearer, but keeps the feature alive
  ];

  static String _current = cascade.first;

  /// The model to use right now.
  static String get current => _current;

  /// True when [status]/[body] mean "this model is gone", as opposed to a
  /// transient failure. Only a model-level rejection should advance the
  /// cascade: a 429 (rate limit) or a 500 means try the SAME model again later,
  /// and treating those as death would push everyone onto the expensive
  /// fallback over a momentary blip.
  static bool isModelGone(int status, String body) {
    if (status != 404 && status != 400) return false;
    final String b = body.toLowerCase();
    return b.contains('not found') ||
        b.contains('not supported') ||
        b.contains('deprecat') ||
        b.contains('unsupported');
  }

  /// Move to the next model. Returns false when the list is exhausted, in which
  /// case the caller falls back to its non-Gemini path.
  static bool advance() {
    final int i = cascade.indexOf(_current);
    if (i < 0 || i + 1 >= cascade.length) {
      debugPrint('[gemini] every model in the cascade was rejected');
      return false;
    }
    _current = cascade[i + 1];
    debugPrint('[gemini] model retired → switching to $_current');
    return true;
  }

  /// Test seam only.
  @visibleForTesting
  static void resetForTest() => _current = cascade.first;
}
