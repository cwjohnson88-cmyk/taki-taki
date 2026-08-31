/// On-device MMS voice for Persian (fa) + Khmer (km) — the only two languages
/// Google Cloud TTS has no voice for. Runs a Meta MMS VITS model through the
/// bundled sherpa-onnx engine (fully offline once the model is downloaded — see
/// [MmsTtsStore]), writes the PCM to a WAV, and plays it, emitting the same
/// [SynthEvent] lifecycle as every other synthesizer.
///
/// Only handles [supports] languages; [OfflineSynthesizer] routes fa/km here and
/// keeps flutter_tts for everything else. If the model isn't downloaded yet and
/// can't be fetched, it completes silently so the caller/turn keeps running.
library;

import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../pipeline_events.dart';
import '../synthesizer.dart';
import 'mms_tts_store.dart';

class SherpaMmsSynthesizer implements Synthesizer {
  SherpaMmsSynthesizer({this.gain});

  /// Volume boost (software gain), mirrors the cloud TTS gain control.
  final double Function()? gain;

  final AudioPlayer _player = AudioPlayer();
  sherpa.OfflineTts? _tts;
  String? _loadedLang;
  int _seq = 0;

  static bool supports(String lang) => MmsTtsStore.supports(lang);

  Future<sherpa.OfflineTts?> _ensure(String lang) async {
    if (_loadedLang == lang && _tts != null) return _tts;
    final MmsVoicePaths? p = await MmsTtsStore.instance.paths(lang);
    if (p == null) return null;
    sherpa.initBindings();
    _tts?.free();
    _tts = sherpa.OfflineTts(sherpa.OfflineTtsConfig(
      model: sherpa.OfflineTtsModelConfig(
        vits: sherpa.OfflineTtsVitsModelConfig(
          model: p.model,
          tokens: p.tokens,
        ),
        numThreads: 2,
        debug: false,
        provider: 'cpu',
      ),
    ));
    _loadedLang = lang;
    return _tts;
  }

  @override
  Stream<SynthEvent> speak(String text, LangCode targetLang,
      {String? voiceGender, double rate = 1.0}) async* {
    final String t = text.trim();
    if (t.isEmpty) {
      yield const SynthStarted();
      yield const SynthCompleted();
      return;
    }
    sherpa.OfflineTts? tts;
    try {
      tts = await _ensure(targetLang);
    } catch (e) {
      debugPrint('[mms] init failed for $targetLang: $e');
    }
    if (tts == null) {
      // Model unavailable (offline first-run / download failed) — stay silent so
      // the turn keeps moving rather than throwing.
      yield const SynthStarted();
      yield const SynthCompleted();
      return;
    }
    try {
      // speed = playback rate; MMS lengthScale is 1/speed, so pass rate directly.
      final sherpa.GeneratedAudio audio =
          tts.generate(text: t, sid: 0, speed: rate.clamp(0.5, 2.0));
      if (audio.samples.isEmpty || audio.sampleRate == 0) {
        yield const SynthStarted();
        yield const SynthCompleted();
        return;
      }
      _applyGain(audio.samples);
      // ROTATE the temp file (same as local_tts_synthesizer): an ever-increasing
      // counter left one WAV per utterance in the cache dir forever. Four slots
      // is enough that a file is never overwritten while it's still playing.
      final String path =
          '${(await getTemporaryDirectory()).path}/mms_${targetLang}_${_seq++ % 4}.wav';
      sherpa.writeWave(
          filename: path, samples: audio.samples, sampleRate: audio.sampleRate);
      yield const SynthStarted();
      final Completer<void> done = Completer<void>();
      _playing = done; // so stop() can release this wait — see stop()
      final StreamSubscription<void> sub =
          _player.onPlayerComplete.listen((_) {
        if (!done.isCompleted) done.complete();
      });
      await _player.play(DeviceFileSource(path));
      await done.future.timeout(const Duration(seconds: 30), onTimeout: () {});
      await sub.cancel();
      if (identical(_playing, done)) _playing = null;
      yield const SynthCompleted();
    } catch (e) {
      debugPrint('[mms] speak failed: $e');
      yield const SynthCompleted();
    }
  }

  void _applyGain(dynamic samples) {
    final double g = (gain?.call() ?? 1.0);
    if (g == 1.0) return;
    for (int i = 0; i < samples.length; i++) {
      final double v = samples[i] * g;
      samples[i] = v > 1.0 ? 1.0 : (v < -1.0 ? -1.0 : v);
    }
  }

  /// The wait that [speak] is currently parked on, so [stop] can release it.
  Completer<void>? _playing;

  @override
  Future<void> stop() async {
    await _player.stop();
    // AudioPlayer.stop() does NOT emit onPlayerComplete, so without this the
    // generator stayed parked on its 30s timeout. Cancelling an `async*` only
    // resolves at the next yield, so barge-in (tap Speak while a Persian/Khmer
    // turn is playing) blocked the whole turn machine — the app looked frozen
    // and the mic never opened.
    final Completer<void>? c = _playing;
    _playing = null;
    if (c != null && !c.isCompleted) c.complete();
  }
}
