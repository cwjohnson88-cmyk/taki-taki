/// Hybrid TTS: real cloud voices when available, device voice otherwise.
/// Falls back to the device synthesizer if the cloud path errors before audio
/// starts (no key / offline / API error). Mirrors the translation hybrid.
library;

import 'package:flutter/foundation.dart';

import '../pipeline_events.dart';
import '../preparable.dart';
import '../synthesizer.dart';

class HybridSynthesizer implements Synthesizer, Preparable {
  HybridSynthesizer(this._cloud, this._device, this._cloudEnabled);

  final Synthesizer _cloud;
  final Synthesizer _device;
  final bool Function() _cloudEnabled;

  @override
  Future<void> prepare(Iterable<LangCode> languages) async {
    final Synthesizer c = _cloud;
    if (_cloudEnabled() && c is Preparable) {
      await (c as Preparable).prepare(languages);
    }
    final Synthesizer d = _device;
    if (d is Preparable) await (d as Preparable).prepare(languages);
  }

  @override
  Stream<SynthEvent> speak(String text, LangCode targetLang,
      {String? voiceGender, double rate = 1.0}) async* {
    debugPrint('[TTSLOG] hybrid "$text" cloudEnabled=${_cloudEnabled()}');
    if (_cloudEnabled()) {
      bool started = false;
      try {
        await for (final SynthEvent e in _cloud.speak(text, targetLang,
            voiceGender: voiceGender, rate: rate)) {
          if (e is SynthStarted) started = true;
          yield e;
        }
        debugPrint('[TTSLOG] hybrid cloud stream done (started=$started)');
        return;
      } catch (e) {
        debugPrint('[TTSLOG] hybrid cloud FAILED -> device: $e');
        if (started) {
          // Audio already played; don't double-speak on the device.
          yield const SynthCompleted();
          return;
        }
      }
    }
    debugPrint('[TTSLOG] hybrid -> DEVICE path');
    yield* _device.speak(text, targetLang, voiceGender: voiceGender, rate: rate);
  }

  @override
  Future<void> stop() async {
    await _cloud.stop();
    await _device.stop();
  }
}
