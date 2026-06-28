/// DUAL streaming recognizer — runs TWO single-language Google streaming STT
/// sessions over ONE mic capture, one per conversation language. Each session
/// uses its own correct acoustic model, so English is always heard cleanly by the
/// English recognizer and (e.g.) Thai by the Thai recognizer — no priming, no
/// "who's speaking?" guess, no cross-language garbage ("levophed"). The caller
/// arbitrates which lane's transcript is the real one (via language-ID).
///
/// This is the two-earbud interpreter's recognizer. Cost: 2× streaming minutes
/// (paid feature). Phone built-in mic only (earbuds stay A2DP for panned output).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:google_speech/endless_streaming_service.dart';
import 'package:google_speech/google_speech.dart';
import 'package:record/record.dart';
import 'package:rxdart/rxdart.dart';

import '../../languages.dart';
import '../speech_contexts.dart';

/// One hypothesis from a specific language lane. [lang] is the app code of the
/// lane that produced it (NOT a detected language — that's what the lane listens
/// for). The caller decides if the text really is [lang].
class DualSttPhrase {
  const DualSttPhrase(this.lang, this.text, this.isFinal, {this.confidence = 0});
  final String lang;
  final String text;
  final bool isFinal;
  final double confidence;
}

class _Lane {
  _Lane(this.lang);
  final String lang;
  BehaviorSubject<List<int>>? audio;
  EndlessStreamingService? service;
  StreamSubscription<dynamic>? sub;
}

class DualStreamRecognizer {
  DualStreamRecognizer(this._apiKey, {this.profanityFilter = false});

  final String Function() _apiKey;
  final bool profanityFilter;

  /// Feed silence to all lanes (so our own spoken output isn't transcribed).
  bool muted = false;

  static const int _sampleRate = 16000;

  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _micSub;
  final List<_Lane> _lanes = <_Lane>[];
  StreamController<DualSttPhrase>? _out;

  /// Start listening for each language in [langs] simultaneously.
  Stream<DualSttPhrase> start(List<String> langs) {
    final StreamController<DualSttPhrase> out = StreamController<DualSttPhrase>();
    _out = out;
    () async {
      try {
        if (!await _recorder.hasPermission()) {
          if (!out.isClosed) {
            out.addError(StateError('Microphone permission not granted'));
            await out.close();
          }
          return;
        }
        // Built-in mic only — keep the earbuds in A2DP for panned playback.
        InputDevice? mic;
        try {
          final List<InputDevice> devices = await _recorder.listInputDevices();
          for (final InputDevice d in devices) {
            if (d.type == InputDeviceType.builtIn) {
              mic = d;
              break;
            }
          }
        } catch (e) {
          debugPrint('[dual] listInputDevices: $e');
        }

        final Stream<Uint8List> pcm = await _recorder.startStream(
          RecordConfig(
            encoder: AudioEncoder.pcm16bits,
            sampleRate: _sampleRate,
            numChannels: 1,
            device: mic,
            androidConfig: const AndroidRecordConfig(manageBluetooth: false),
            audioInterruption: AudioInterruptionMode.none,
          ),
        );

        for (final String l in langs) {
          final _Lane lane = _Lane(l);
          _lanes.add(lane);
          _beginLane(lane);
        }

        _micSub = pcm.listen(
          (Uint8List d) {
            final List<int> bytes = muted ? Uint8List(d.length) : d;
            for (final _Lane lane in _lanes) {
              final BehaviorSubject<List<int>>? a = lane.audio;
              if (a != null && !a.isClosed) a.add(bytes);
            }
          },
          onError: (Object e) => debugPrint('[dual] mic error: $e'),
          cancelOnError: false,
        );
      } catch (e) {
        debugPrint('[dual] start failed: $e');
        if (!out.isClosed) {
          out.addError(e);
          await out.close();
        }
      }
    }();
    return out.stream;
  }

  void _beginLane(_Lane lane) {
    final StreamController<DualSttPhrase>? out = _out;
    if (out == null) return;
    final String langCode =
        languageFor(lane.lang).sttLocale.replaceAll('_', '-');
    final List<String> hints = speechContextsFor(lane.lang);
    final BehaviorSubject<List<int>> audio = BehaviorSubject<List<int>>();
    lane.audio = audio;
    final EndlessStreamingService service =
        EndlessStreamingService.viaApiKey(_apiKey());
    lane.service = service;
    final StreamingRecognitionConfig config = StreamingRecognitionConfig(
      config: RecognitionConfig(
        encoding: AudioEncoding.LINEAR16,
        sampleRateHertz: _sampleRate,
        languageCode: langCode,
        enableAutomaticPunctuation: true,
        profanityFilter: profanityFilter,
        speechContexts: hints.isEmpty ? const [] : [SpeechContext(hints)],
        model: RecognitionModel.basic,
      ),
      interimResults: true,
    );
    lane.sub = service.endlessStream.listen(
      (dynamic data) {
        final List<dynamic> results = (data.results as List<dynamic>)
            .where((dynamic e) => (e.alternatives as List).isNotEmpty)
            .toList();
        if (results.isEmpty) return;
        final String text = results
            .map((dynamic e) => e.alternatives.first.transcript as String)
            .join(' ')
            .trim();
        final bool isFinal = results.first.isFinal as bool;
        double conf = 0;
        try {
          conf =
              (results.first.alternatives.first.confidence as num).toDouble();
        } catch (_) {}
        if (text.isNotEmpty && !out.isClosed) {
          if (isFinal) {
            debugPrint(
                '[dual:${lane.lang}] FINAL conf=${conf.toStringAsFixed(2)} "${text.length > 50 ? '${text.substring(0, 50)}…' : text}"');
          }
          out.add(DualSttPhrase(lane.lang, text, isFinal, confidence: conf));
        }
      },
      onError: (Object e) => debugPrint('[dual:${lane.lang}] err: $e'),
    );
    service.endlessStreamingRecognize(config, audio,
        restartTime: const Duration(minutes: 4));
    debugPrint('[dual] lane started ($langCode)');
  }

  Future<void> stop() async {
    await _micSub?.cancel();
    _micSub = null;
    try {
      await _recorder.stop();
    } catch (_) {}
    for (final _Lane lane in _lanes) {
      await lane.sub?.cancel();
      try {
        lane.service?.dispose();
      } catch (_) {}
      await lane.audio?.close();
    }
    _lanes.clear();
    final StreamController<DualSttPhrase>? out = _out;
    _out = null;
    if (out != null && !out.isClosed) await out.close();
  }

  Future<void> dispose() async {
    await stop();
    await _recorder.dispose();
  }
}
