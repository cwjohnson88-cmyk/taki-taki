/// BUNDLED OFFLINE recognizer (Phase 1) — sherpa-onnx Whisper (multilingual, int8)
/// + Silero VAD, behind the take-turns [SpeechRecognizer] interface. Works with NO
/// connection and NO phone speech pack, on any device.
///
/// Runs the recognizer in a BACKGROUND ISOLATE so Whisper's (~1-2s) decode never
/// freezes the UI. The phone mic stays on the main isolate (record package) and
/// forwards PCM to the worker; the worker runs VAD + Whisper and sends back text.
///
/// Endpointing: VAD waits out [_minSilence] of silence before ending a turn, so a
/// natural thinking-pause mid-sentence no longer cuts you off; the WHOLE utterance
/// is transcribed at once (fixes dropped words). [sherpa] logs decode time.
library;

import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../../languages.dart';
import '../pipeline_events.dart';
import '../speech_recognizer.dart';
import 'offline_model_store.dart';

// End a turn after this much trailing silence (forgiving of mid-sentence pauses).
const double _kMinSilence = 0.7;

class SherpaRecognizer implements SpeechRecognizer {
  SherpaRecognizer(this._store);

  final OfflineModelStore _store;

  SendPort? _toWorker;
  ReceivePort? _fromWorker;
  Completer<bool>? _ready;

  final AudioRecorder _rec = AudioRecorder();
  StreamSubscription<Uint8List>? _micSub;
  StreamController<AsrEvent>? _out;
  bool _finalized = false;

  Future<bool> get isAvailable => _store.isInstalled();

  Future<bool> _ensureWorker() async {
    if (_toWorker != null) return true;
    if (_ready != null) return _ready!.future;
    if (!await _store.isInstalled()) return false;
    final OfflineAsrPaths p = await _store.paths();
    _ready = Completer<bool>();
    _fromWorker = ReceivePort();
    _fromWorker!.listen(_onWorkerMessage);
    await Isolate.spawn(_workerMain, _fromWorker!.sendPort);
    // First message back is the worker's SendPort; we then send 'init' and wait
    // for 'ready'. _initPaths stashes the paths for that step.
    _initPaths = p;
    return _ready!.future;
  }

  OfflineAsrPaths? _initPaths;

  void _onWorkerMessage(dynamic msg) {
    if (msg is SendPort) {
      _toWorker = msg;
      final OfflineAsrPaths? p = _initPaths;
      _toWorker!.send(<String, dynamic>{
        'cmd': 'init',
        'encoder': p!.encoder,
        'decoder': p.decoder,
        'tokens': p.tokens,
        'vad': p.vad,
      });
      return;
    }
    final Map<dynamic, dynamic> m = msg as Map<dynamic, dynamic>;
    switch (m['r']) {
      case 'ready':
        _ready?.complete(true);
      case 'final':
        if (_finalized) return;
        _finalized = true;
        final StreamController<AsrEvent>? out = _out;
        if (out != null && !out.isClosed) {
          out.add(AsrFinal((m['text'] as String).trim()));
          out.close();
        }
        unawaited(_stopMic());
    }
  }

  @override
  Stream<AsrEvent> start(LangCode sourceLang) {
    final StreamController<AsrEvent> out = StreamController<AsrEvent>();
    _out = out;
    _finalized = false;
    () async {
      if (!await _ensureWorker()) {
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
      // Tell the worker which language to FORCE (we know it in Quick Chat) so
      // Whisper doesn't auto-detect + mislabel (e.g. Thai heard as Vietnamese).
      _toWorker!.send(<String, dynamic>{
        'cmd': 'reset',
        'lang': languageFor(sourceLang).mtCode,
      });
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
        (Uint8List bytes) {
          if (_finalized) return;
          _toWorker?.send(<String, dynamic>{'cmd': 'audio', 'pcm': bytes});
        },
        onError: (Object e) {
          if (!out.isClosed) out.addError(e);
        },
        cancelOnError: false,
      );
    }();
    return out.stream;
  }

  @override
  Future<void> finish() async {
    _toWorker?.send(<String, dynamic>{'cmd': 'finish'});
    await _micSub?.cancel();
    _micSub = null;
    try {
      await _rec.stop();
    } catch (_) {}
    // The worker replies 'final' (possibly empty) → _onWorkerMessage closes out.
  }

  @override
  Future<void> cancel() async {
    _finalized = true;
    _toWorker?.send(<String, dynamic>{'cmd': 'reset'});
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

// ---------------------------------------------------------------------------
// Worker isolate: owns the sherpa-onnx recognizer + VAD (native memory lives
// here), buffers audio, endpoints with VAD, and decodes the whole utterance.
// ---------------------------------------------------------------------------
void _workerMain(SendPort mainPort) {
  final ReceivePort rp = ReceivePort();
  mainPort.send(rp.sendPort);

  String enc = '', dec = '', tok = '';
  sherpa.VoiceActivityDetector? vad;
  int window = 512;
  final List<double> windowBuf = <double>[]; // samples awaiting a full VAD window

  // One recognizer per FORCED language (Whisper language baked at creation).
  // Cache the active conversation pair; evict the least-recently-used beyond 2.
  final Map<String, sherpa.OfflineRecognizer> recs =
      <String, sherpa.OfflineRecognizer>{};
  final List<String> lru = <String>[];
  String curLang = 'en';

  sherpa.OfflineRecognizer recFor(String lang) {
    final sherpa.OfflineRecognizer? hit = recs[lang];
    if (hit != null) {
      lru
        ..remove(lang)
        ..add(lang);
      return hit;
    }
    while (lru.length >= 2) {
      final String old = lru.removeAt(0);
      try {
        recs.remove(old)?.free();
      } catch (_) {}
    }
    final Stopwatch sw = Stopwatch()..start();
    final sherpa.OfflineRecognizer rec = sherpa.OfflineRecognizer(
      sherpa.OfflineRecognizerConfig(
        model: sherpa.OfflineModelConfig(
          whisper: sherpa.OfflineWhisperModelConfig(
            encoder: enc,
            decoder: dec,
            language: lang, // FORCE the language — no auto-detect mislabel
          ),
          tokens: tok,
          modelType: 'whisper',
          numThreads: 4,
          debug: false,
        ),
      ),
    );
    debugPrint('[sherpa] loaded "$lang" recognizer in ${sw.elapsedMilliseconds}ms');
    recs[lang] = rec;
    lru.add(lang);
    return rec;
  }

  void emitFor(Float32List samples) {
    mainPort.send(<String, dynamic>{
      'r': 'final',
      'text': _decode(recFor(curLang), samples),
    });
  }

  rp.listen((dynamic msg) {
    final Map<dynamic, dynamic> m = msg as Map<dynamic, dynamic>;
    switch (m['cmd']) {
      case 'init':
        sherpa.initBindings();
        enc = m['encoder'] as String;
        dec = m['decoder'] as String;
        tok = m['tokens'] as String;
        final sherpa.VadModelConfig vadCfg = sherpa.VadModelConfig(
          sileroVad: sherpa.SileroVadModelConfig(
            model: m['vad'] as String,
            minSilenceDuration: _kMinSilence,
            minSpeechDuration: 0.25,
          ),
          numThreads: 1,
          debug: false,
        );
        window = vadCfg.sileroVad.windowSize;
        vad = sherpa.VoiceActivityDetector(config: vadCfg, bufferSizeInSeconds: 30);
        mainPort.send(<String, dynamic>{'r': 'ready'});

      case 'reset':
        curLang = (m['lang'] as String?) ?? curLang;
        windowBuf.clear();
        try {
          vad?.clear();
        } catch (_) {}

      case 'audio':
        final sherpa.VoiceActivityDetector? v = vad;
        if (v == null) return;
        final Uint8List pcm = m['pcm'] as Uint8List;
        final ByteData bd = ByteData.sublistView(pcm);
        for (int i = 0; i + 1 < pcm.length; i += 2) {
          windowBuf.add(bd.getInt16(i, Endian.little) / 32768.0);
        }
        while (windowBuf.length >= window) {
          v.acceptWaveform(Float32List.fromList(windowBuf.sublist(0, window)));
          windowBuf.removeRange(0, window);
        }
        // A completed segment (speech then _kMinSilence of quiet) = end of turn.
        while (!v.isEmpty()) {
          final Float32List samples = v.front().samples;
          v.pop();
          emitFor(samples);
        }

      case 'finish':
        final sherpa.VoiceActivityDetector? v = vad;
        if (v == null) {
          mainPort.send(<String, dynamic>{'r': 'final', 'text': ''});
          return;
        }
        if (windowBuf.isNotEmpty) {
          v.acceptWaveform(Float32List.fromList(windowBuf));
          windowBuf.clear();
        }
        v.flush();
        if (!v.isEmpty()) {
          final Float32List samples = v.front().samples;
          v.pop();
          emitFor(samples);
        } else {
          mainPort.send(<String, dynamic>{'r': 'final', 'text': ''});
        }
    }
  });
}

String _decode(sherpa.OfflineRecognizer rec, Float32List samples) {
  final Stopwatch sw = Stopwatch()..start();
  final sherpa.OfflineStream s = rec.createStream();
  s.acceptWaveform(samples: samples, sampleRate: 16000);
  rec.decode(s);
  final String text = rec.getResult(s).text;
  s.free();
  debugPrint('[sherpa] decode ${(samples.length / 16000).toStringAsFixed(1)}s '
      'in ${sw.elapsedMilliseconds}ms -> "$text"');
  return text;
}
