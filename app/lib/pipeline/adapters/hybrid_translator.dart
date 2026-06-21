/// Hybrid MT: cloud when available, on-device ML Kit otherwise — the spec's
/// connectivity auto-switch (tier spec §1/§2). Tries the cloud translator (when
/// it's enabled) and silently falls back to offline on any failure (no key, no
/// network, API error), so the app always returns *something*.
library;

import 'package:flutter/foundation.dart';

import '../pipeline_events.dart';
import '../translator.dart';

class HybridTranslator implements Translator {
  HybridTranslator(this._cloud, this._offline, this._cloudEnabled);

  final Translator _cloud;
  final Translator _offline;
  /// Whether to use the cloud path for this target (e.g. a key is set, and the
  /// target actually benefits from it).
  final bool Function(LangCode targetLang) _cloudEnabled;

  @override
  Stream<MtEvent> translate(
      String text, LangCode sourceLang, LangCode targetLang) async* {
    if (_cloudEnabled(targetLang)) {
      final String? out = await _tryCloud(text, sourceLang, targetLang);
      if (out != null) {
        yield MtFinal(out);
        return;
      }
    }
    yield* _offline.translate(text, sourceLang, targetLang);
  }

  /// Run the cloud translator to completion, returning the final text or null on
  /// any error (caller falls back to offline).
  Future<String?> _tryCloud(
      String text, LangCode sourceLang, LangCode targetLang) async {
    try {
      String? out;
      await for (final MtEvent e
          in _cloud.translate(text, sourceLang, targetLang)) {
        if (e is MtFinal) out = e.text;
      }
      return out;
    } catch (e) {
      debugPrint('[MT] cloud failed → offline fallback: $e');
      return null;
    }
  }
}
