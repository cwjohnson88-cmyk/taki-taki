/// BUNDLED OFFLINE recognizer (Phase 1) — sherpa-onnx Whisper (multilingual, int8)
/// + Silero VAD, behind the take-turns [SpeechRecognizer] interface. Works with NO
/// connection and NO phone speech pack, on any device.
///
/// Flow: phone mic (16k PCM) → Silero VAD segments the utterance → Whisper
/// transcribes the segment offline. The first completed segment ends the turn
/// (like silence auto-end); [finish] flushes whatever's buffered.
///
/// [sherpa] logs the per-utterance transcription time — the Phase-1 SPEED GATE.
/// NOTE: decode runs on the main isolate for now (brief pause during transcription)
/// — fine for measuring speed; offload to an isolate if we keep the engine.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../pipeline_events.dart';
import '../speech_recognizer.dart';
import 'offline_model_store.dart';

class SherpaRecognizer implements SpeechRecognizer {
  SherpaRecognizer(this._store);

  final OfflineModelStore _store;

  static bool _bindingsReady = false;
  sherpa.OfflineRecognizer? _recognizer;
  sherpa.VoiceActivityDetector? _vad;
  int _window = 512;

  final AudioRecorder _rec = AudioRecorder();
  StreamSubscription<Uint8List>? _micSub;
  StreamController<AsrEvent>? _out;
  final List<double> _carry = <double>[]; // samples not yet a full VAD window
  bool _finalized = false;

  /// Whether the offline model is downloaded (so the hybrid can decide to use it).
  Future<bool> get isAvailable => _store.isInstalled();

  Future<bool> _ensureInit() async {
    if (_recognizer != null && _vad != null) return true;
    if (!await _store.isInstalled()) return false;
    if (!_bindingsReady) {
      sherpa.initBindings();
      _bindingsReady = true;
    }
    final OfflineAsrPaths p = await _store.paths();
    _recognizer = sherpa.OfflineRecognizer(
      sherpa.OfflineRecognizerConfig(
        model: sherpa.OfflineModelConfig(
          whisper: sherpa.OfflineWhisperModelConfig(
            encoder: p.encoder,
            decoder: p.decoder,
          ),
          tokens: p.tokens,
          modelType: 'whisper',
          numThreads: 4, // Mediatek/Snapdragon have several cores — decode faster
          debug: false,
        ),
      ),
    );
    final sherpa.VadModelConfig vadCfg = sherpa.VadModelConfig(
      sileroVad: sherpa.SileroVadModelConfig(
        model: p.vad,
        minSilenceDuration: 0.4, // end the turn sooner after you stop talking
        minSpeechDuration: 0.25,
      ),
      numThreads: 1,
      debug: false,
    );
    _window = vadCfg.sileroVad.windowSize;
    _vad = sherpa.VoiceActivityDetector(
        config: vadCfg, bufferSizeInSeconds: 30);
    return true;
  }

  @override
  Stream<AsrEvent> start(LangCode sourceLang) {
    final StreamController<AsrEvent> out = StreamController<AsrEvent>();
    _out = out;
    _finalized = false;
    _carry.clear();
    () async {
      if (!await _ensureInit()) {
        if (!out.isClosed) {
          out.addError(StateError('Offline model not installed'));
          await out.close();
        }
        return;
      }
      if (!await _rec.hasPermission()) {
        if (!out.isClosed) {
          out.addError(StateError('Microphone permission not granted'));
          await out.close();
        }
        return;
      }
      try {
        _vad!.clear();
      } catch (_) {}
      final Stream<Uint8List> pcm = await _rec.startStream(
        const RecordConfig(
          encoder: AudioEncoder.pcm16bits,
          sampleRate: 16000,
          numChannels: 1,
          androidConfig: AndroidRecordConfig(manageBluetooth: false),
          audioInterruption: AudioInterruptionMode.none,
        ),
      );
      _micSub = pcm.listen(
        (Uint8List bytes) => _onAudio(bytes, out),
        onError: (Object e) {
          if (!out.isClosed) out.addError(e);
        },
        cancelOnError: false,
      );
    }();
    return out.stream;
  }

  void _onAudio(Uint8List bytes, StreamController<AsrEvent> out) {
    if (_finalized || out.isClosed) return;
    final sherpa.VoiceActivityDetector? vad = _vad;
    if (vad == null) return;
    // PCM16 LE → Float32 [-1,1], appended to the carry buffer.
    final ByteData bd = ByteData.sublistView(bytes);
    for (int i = 0; i + 1 < bytes.length; i += 2) {
      _carry.add(bd.getInt16(i, Endian.little) / 32768.0);
    }
    while (_carry.length >= _window) {
      final Float32List w =
          Float32List.fromList(_carry.sublist(0, _window));
      _carry.removeRange(0, _window);
      vad.acceptWaveform(w);
    }
    // A completed speech segment (speech followed by silence) = the turn's end.
    while (!vad.isEmpty()) {
      final sherpa.SpeechSegment seg = vad.front();
      vad.pop();
      _transcribe(seg.samples, out);
      if (_finalized) return;
    }
  }

  void _transcribe(Float32List samples, StreamController<AsrEvent> out) {
    if (_finalized || out.isClosed) return;
    final sherpa.OfflineRecognizer? rec = _recognizer;
    if (rec == null) return;
    final Stopwatch sw = Stopwatch()..start();
    final sherpa.OfflineStream s = rec.createStream();
    s.acceptWaveform(samples: samples, sampleRate: 16000);
    rec.decode(s);
    final String text = rec.getResult(s).text.trim();
    s.free();
    debugPrint(
        '[sherpa] transcribe ${(samples.length / 16000).toStringAsFixed(1)}s '
        'in ${sw.elapsedMilliseconds}ms -> "$text"');
    _finalized = true;
    if (!out.isClosed) {
      out.add(AsrFinal(text));
      out.close();
    }
    unawaited(_stopMic());
  }

  @override
  Future<void> finish() async {
    final StreamController<AsrEvent>? out = _out;
    if (_finalized || out == null || out.isClosed) {
      await _stopMic();
      return;
    }
    // Flush remaining audio through VAD and transcribe what we have.
    final sherpa.VoiceActivityDetector? vad = _vad;
    if (vad != null) {
      if (_carry.isNotEmpty) {
        vad.acceptWaveform(Float32List.fromList(_carry));
        _carry.clear();
      }
      vad.flush();
      if (!vad.isEmpty()) {
        final sherpa.SpeechSegment seg = vad.front();
        vad.pop();
        _transcribe(seg.samples, out);
        return;
      }
    }
    // Nothing detected.
    _finalized = true;
    if (!out.isClosed) {
      out.add(const AsrFinal(''));
      await out.close();
    }
    await _stopMic();
  }

  @override
  Future<void> cancel() async {
    _finalized = true;
    await _stopMic();
    final StreamController<AsrEvent>? out = _out;
    _out = null;
    if (out != null && !out.isClosed) await out.close();
  }

  Future<void> _stopMic() async {
    await _micSub?.cancel();
    _micSub = null;
    try {
      await _rec.stop();
    } catch (_) {}
  }
}
