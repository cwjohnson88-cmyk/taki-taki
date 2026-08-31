/// Hybrid TTS: real cloud voices when available, device voice otherwise.
/// Falls back to the device synthesizer if the cloud path errors before audio
/// starts (no key / offline / API error). Mirrors the translation hybrid.
library;

import 'package:flutter/foundation.dart';

import '../pipeline_events.dart';
import '../preparable.dart';
import '../synthesizer.dart';
import 'google_cloud_tts.dart';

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

  /// A clip already on disk plays with no key and costs nothing, so the cloud
  /// adapter is still the right one to run — it owns the pack/bundle/cache
  /// lookup. Without this, a free user's downloaded native-speaker audio was
  /// never reached: the whole adapter was skipped whenever the key was empty,
  /// and they heard device TTS while the good files sat unused on disk.
  Future<bool> _hasLocalClip(
      String text, LangCode lang, String? gender, double rate) async {
    final Synthesizer c = _cloud;
    if (c is! GoogleCloudTts) return false;
    try {
      return await c.hasLocalAudio(text, lang, gender: gender, rate: rate);
    } catch (_) {
      return false;
    }
  }

  @override
  Stream<SynthEvent> speak(String text, LangCode targetLang,
      {String? voiceGender, double rate = 1.0}) async* {
    final bool useCloud = _cloudEnabled() ||
        await _hasLocalClip(text, targetLang, voiceGender, rate);
    if (useCloud) {
      bool started = false;
      try {
        await for (final SynthEvent e in _cloud.speak(text, targetLang,
            voiceGender: voiceGender, rate: rate)) {
          if (e is SynthStarted) started = true;
          yield e;
        }
        return;
      } catch (e) {
        debugPrint('[TTS] cloud failed → device fallback: $e');
        if (started) {
          // Audio already played; don't double-speak on the device.
          yield const SynthCompleted();
          return;
        }
      }
    }
    yield* _device.speak(text, targetLang, voiceGender: voiceGender, rate: rate);
  }

  @override
  Future<void> stop() async {
    await _cloud.stop();
    await _device.stop();
  }
}
