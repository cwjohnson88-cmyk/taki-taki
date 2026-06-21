/// OFFLINE TTS adapter — platform TTS via `flutter_tts`.
///
/// On-device, free, no API key. flutter_tts PLAYS the audio itself (it does not
/// hand back PCM), so this adapter emits the lifecycle [SynthEvent]s the live
/// loop needs: [SynthStarted] (TTFA) and [SynthCompleted]. All flutter_tts
/// specifics stay in this file.
///
/// PERF: handlers are wired once and the engine is warmed in prepare() so the
/// first spoken turn isn't cold.
library;

import 'dart:async';

import 'package:flutter_tts/flutter_tts.dart';

import '../pipeline_events.dart';
import '../preparable.dart';
import '../synthesizer.dart';

class OfflineSynthesizer implements Synthesizer, Preparable {
  OfflineSynthesizer() {
    _tts.awaitSpeakCompletion(true);
    _tts.setStartHandler(() {
      if (_active?.isClosed == false) _active!.add(const SynthStarted());
    });
    _tts.setCompletionHandler(() {
      final out = _active;
      _active = null;
      if (out?.isClosed == false) {
        out!.add(const SynthCompleted());
        out.close();
      }
    });
    _tts.setErrorHandler((dynamic msg) {
      final out = _active;
      _active = null;
      if (out?.isClosed == false) {
        out!.addError(StateError('TTS error: $msg'));
        out.close();
      }
    });
  }

  final FlutterTts _tts = FlutterTts();
  StreamController<SynthEvent>? _active;

  @override
  Future<void> prepare(Iterable<LangCode> languages) async {
    // Fully warm the engine here (behind the "preparing" spinner) so the FIRST
    // real turn doesn't pay the platform-TTS cold start (~2s on device). Each
    // voice cold-starts independently, so warm EVERY session language (the first
    // turn often speaks the OTHER language). Do it silently at volume 0; a real
    // token is required — an empty/space utterance doesn't spin the engine up.
    try {
      await _tts.setVolume(0.0);
      for (final LangCode code in languages) {
        await _tts.setLanguage(_toLocale(code));
        await _tts.speak('a'); // awaitSpeakCompletion is on → returns when done
      }
      await _tts.setVolume(1.0);
    } catch (_) {
      // Warm-up is best-effort; restore volume regardless.
      try {
        await _tts.setVolume(1.0);
      } catch (_) {}
    }
  }

  @override
  Stream<SynthEvent> speak(String text, LangCode targetLang, {String? voice}) {
    final StreamController<SynthEvent> out = StreamController<SynthEvent>();
    _active = out;
    () async {
      try {
        await _tts.setLanguage(_toLocale(targetLang));
        await _tts.speak(text);
      } catch (e) {
        if (!out.isClosed) {
          out.addError(e);
          await out.close();
        }
      }
    }();
    return out.stream;
  }

  @override
  Future<void> stop() async {
    _active = null;
    await _tts.stop();
  }

  /// Map our short [LangCode] (e.g. "es") to a TTS locale (e.g. "es-ES"). If a
  /// code is already a full locale or unmapped, it is passed through. TODO(voice):
  /// query installed voices and prefer a matching one per locale.
  String _toLocale(LangCode code) {
    if (code.contains('-')) return code;
    const Map<String, String> defaults = {
      'en': 'en-US',
      'es': 'es-ES',
      'fr': 'fr-FR',
      'de': 'de-DE',
      'it': 'it-IT',
      'pt': 'pt-BR',
      'nl': 'nl-NL',
      'ru': 'ru-RU',
      'ja': 'ja-JP',
      'ko': 'ko-KR',
      'zh': 'zh-CN',
      'ar': 'ar-SA',
      'hi': 'hi-IN',
    };
    return defaults[code] ?? code;
  }
}
