/// STREAMING mic recognizer for ambient mode — phone built-in mic → Google Cloud
/// Speech-to-Text *streaming* (gRPC, real-time).
///
/// Upgrade over the chunked [CloudMicRecognizer]: instead of recording a slice,
/// guessing where it ends, and POSTing it (which clips word/sentence boundaries),
/// this opens a continuous gRPC stream. Google transcribes as the audio flows and
/// returns interim hypotheses plus a clean `isFinal` result per utterance — no
/// cut-point guessing, whole-sentence context, better accuracy.
///
/// Same mic discipline as the chunked path: phone built-in mic, `manageBluetooth:
/// false` (refuse the earbud SCO mic), `AudioInterruptionMode.none` (don't pause
/// when our read-out plays). [EndlessStreamingService] auto-reconnects around
/// Google's ~5-minute per-stream limit so it can listen indefinitely.
///
/// Auth: tries the user's API key (gRPC `x-goog-api-key`). All vendor specifics
/// stay in this file.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:google_speech/endless_streaming_service.dart';
import 'package:google_speech/endless_streaming_service_beta.dart';
import 'package:google_speech/google_speech.dart';
import 'package:record/record.dart';
import 'package:rxdart/rxdart.dart';

import '../../languages.dart';
import '../speech_contexts.dart';

/// One streaming hypothesis: [text] in the source language, [isFinal] true when
/// Google has committed to it (time to translate + speak). [confidence] (0..1)
/// is only meaningful on finals — low values often mean cross-language/garbage
/// audio (e.g. the other phone's user heard faintly), useful to filter out.
class SttPhrase {
  const SttPhrase(this.text, this.isFinal,
      {this.confidence = 0, this.languageCode = ''});
  final String text;
  final bool isFinal;
  final double confidence;

  /// The language Google detected for this phrase (BCP-47, e.g. 'ru-RU') when
  /// auto-detection is on; empty otherwise.
  final String languageCode;
}

class StreamingMicRecognizer {
  /// [allowBluetoothMic]: if true, capture from a connected Bluetooth headset
  /// (earbud) mic when present, else the built-in mic. Ambient forces the
  /// built-in mic (false); paired hands-free uses the earbuds (true).
  ///
  /// [gateRms]: if > 0, a loudness gate on the BUILT-IN mic — audio below this
  /// RMS is treated as silence, so only close/direct speech is recognized
  /// (shrinks pickup range to reject the other person across the table). NOT
  /// applied to the earbud mic (already near-field). 0 = no gate.
  /// [profanityFilter]: mask obscenities in the transcript. True for live
  /// conversation (don't offend the other person); FALSE for Learn, where the
  /// point is to learn any word accurately.
  StreamingMicRecognizer(
    this._apiKey, {
    this.allowBluetoothMic = false,
    this.gateRms = 0,
    this.profanityFilter = true,
  });

  final String Function() _apiKey;
  // Mutable so a screen can switch mic source at runtime (restart to apply).
  bool allowBluetoothMic;
  // When true, feed SILENCE to the recognizer instead of the mic — so a read-out
  // playing through the speaker isn't heard + re-translated (Listen echo). The
  // stream stays alive (no reconnect); just nothing is recognized while muted.
  bool muted = false;
  final double gateRms;
  final bool profanityFilter;
  // When non-empty, auto-detect the spoken language among these BCP-47 codes
  // (+ the start() language as primary) via the beta API; the detected code is
  // reported on each SttPhrase. Mutable; restart to apply. Google allows ~3.
  List<String> autoLanguages = const <String>[];
  final AudioRecorder _recorder = AudioRecorder();

  // Loudness-gate state (built-in mic only). Hangover keeps the gate open
  // briefly after a loud moment so words aren't chopped.
  static const int _gateHangoverMs = 300;
  int _gateHang = 0;

  /// Bumped by every start() and stop(). The async start closure compares its
  /// captured value before arming the mic, so a stop that lands mid-startup
  /// can't be undone by the closure it raced.
  int _generation = 0;
  bool _gateActive = false;

  /// Pass [bytes] through only when it's loud enough (close/direct speech);
  /// quiet/distant audio becomes silence. A short hangover keeps the gate open
  /// between syllables so words aren't chopped.
  Uint8List _gate(Uint8List bytes) {
    final int n = bytes.length ~/ 2;
    if (n == 0) return bytes;
    final ByteData bd = ByteData.sublistView(bytes);
    double sum = 0;
    for (int i = 0; i < n; i++) {
      final double s = bd.getInt16(i * 2, Endian.little).toDouble();
      sum += s * s;
    }
    final double rms = math.sqrt(sum / n);
    final int ms = n * 1000 ~/ _sampleRate;
    if (rms >= gateRms) {
      if (_gateHang == 0) debugPrint('[stream] gate OPEN rms=${rms.toStringAsFixed(0)}');
      _gateHang = _gateHangoverMs;
    } else {
      _gateHang = math.max(0, _gateHang - ms);
    }
    return _gateHang > 0 ? bytes : Uint8List(bytes.length); // silence when closed
  }

  /// Whether a Bluetooth headset (earbud) mic is currently available.
  Future<bool> hasBluetoothMic() async {
    try {
      final List<InputDevice> devices = await _recorder.listInputDevices();
      return devices.any((d) =>
          d.type == InputDeviceType.bluetoothSco ||
          d.type == InputDeviceType.bluetoothLe);
    } catch (_) {
      return false;
    }
  }

  static const int _sampleRate = 16000;

  dynamic _service; // EndlessStreamingService or ...Beta (auto-detect path)
  BehaviorSubject<List<int>>? _audio;
  StreamController<SttPhrase>? _out;
  StreamSubscription<Uint8List>? _micSub;
  StreamSubscription<dynamic>? _respSub;
  String _lastLang = 'en'; // app code passed to start() — for recognition restart

  Stream<SttPhrase> start(String lang) {
    final StreamController<SttPhrase> out = StreamController<SttPhrase>();
    _out = out;
    _lastLang = lang;
    // Startup is async (permission, device enumeration, startStream), so stop()
    // can complete before this closure resumes — and it then re-armed _audio and
    // _micSub AFTER teardown, leaving the mic recording with no indicator and
    // nothing able to stop it. Each await point re-checks this generation.
    final int gen = ++_generation;
    () async {
      try {
        if (!await _recorder.hasPermission()) {
          if (!out.isClosed) {
            out.addError(StateError('Microphone permission not granted'));
            await out.close();
          }
          return;
        }
        InputDevice? mic;
        bool usingBt = false;
        try {
          final List<InputDevice> devices = await _recorder.listInputDevices();
          if (allowBluetoothMic) {
            for (final InputDevice d in devices) {
              if (d.type == InputDeviceType.bluetoothSco ||
                  d.type == InputDeviceType.bluetoothLe) {
                mic = d;
                usingBt = true;
                break;
              }
            }
          }
          if (mic == null) {
            for (final InputDevice d in devices) {
              if (d.type == InputDeviceType.builtIn) {
                mic = d;
                break;
              }
            }
          }
          debugPrint('[stream] inputs=${devices.map((d) => '${d.label}:${d.type.name}').toList()} '
              'forced=${mic?.label ?? 'default'} bt=$usingBt');
        } catch (e) {
          debugPrint('[stream] listInputDevices failed: $e');
        }

        // Loudness gate only on the built-in mic (earbuds are already near-field).
        _gateActive = gateRms > 0 && !usingBt;
        _gateHang = 0;

        final Stream<Uint8List> pcm = await _recorder.startStream(
          RecordConfig(
            encoder: AudioEncoder.pcm16bits,
            sampleRate: _sampleRate,
            numChannels: 1,
            device: mic,
            // Use the BT (earbud) mic when we picked one; otherwise keep the
            // built-in mic and refuse SCO.
            androidConfig: AndroidRecordConfig(manageBluetooth: usingBt),
            // Near-field cleanup helps reject ambient when gating the phone mic.
            noiseSuppress: _gateActive,
            echoCancel: _gateActive,
            audioInterruption: AudioInterruptionMode.none,
          ),
        );

        if (gen != _generation) {
          // Stopped while the recorder was starting — release the orphan.
          try {
            await _recorder.stop();
          } catch (_) {}
          return;
        }

        // BehaviorSubject is broadcast + replays the last chunk, so the service's
        // periodic stream restart doesn't drop audio at the boundary.
        final BehaviorSubject<List<int>> audio = BehaviorSubject<List<int>>();
        _audio = audio;
        _micSub = pcm.listen(
          (Uint8List d) {
            // Feed the CURRENT audio pipe (it's swapped on a recognition restart,
            // so the mic keeps running while recognition re-detects).
            final BehaviorSubject<List<int>>? a = _audio;
            if (a == null || a.isClosed) return;
            a.add(muted ? Uint8List(d.length) : (_gateActive ? _gate(d) : d));
          },
          onError: (Object e) => debugPrint('[stream] mic error: $e'),
          cancelOnError: false,
        );

        _beginRecognition();
      } catch (e) {
        debugPrint('[stream] start failed: $e');
        if (!out.isClosed) {
          out.addError(e);
          await out.close();
        }
      }
    }();
    return out.stream;
  }

  /// Start (or re-start) the recognition gRPC stream over the already-running mic
  /// audio. Separated so we can re-detect the language mid-session without
  /// dropping the mic (Google locks onto the first language per stream).
  void _beginRecognition() {
    final StreamController<SttPhrase>? out = _out;
    final BehaviorSubject<List<int>>? audio = _audio;
    if (out == null || audio == null) return;
    final String langCode =
        languageFor(_lastLang).sttLocale.replaceAll('_', '-');
    final List<String> hints = speechContextsFor(_lastLang);
    final dynamic service;
    final dynamic config;
    if (autoLanguages.isEmpty) {
      service = EndlessStreamingService.viaApiKey(_apiKey());
      config = StreamingRecognitionConfig(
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
    } else {
      debugPrint('[stream] auto-detect among $langCode + $autoLanguages');
      service = EndlessStreamingServiceBeta.viaApiKey(_apiKey());
      config = StreamingRecognitionConfigBeta(
        config: RecognitionConfigBeta(
          encoding: AudioEncoding.LINEAR16,
          sampleRateHertz: _sampleRate,
          languageCode: langCode,
          alternativeLanguageCodes: autoLanguages,
          enableAutomaticPunctuation: true,
          profanityFilter: profanityFilter,
          speechContexts: hints.isEmpty
              ? const <SpeechContextBeta>[]
              : [SpeechContextBeta(hints, 15)],
          model: RecognitionModel.basic,
        ),
        interimResults: true,
      );
    }
    _service = service;
    _respSub = service.endlessStream.listen(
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
        String detected = '';
        try {
          detected = (results.first.languageCode as String?) ?? '';
        } catch (_) {}
        if (text.isNotEmpty && !out.isClosed) {
          if (isFinal) {
            debugPrint(
                '[stream] FINAL conf=${conf.toStringAsFixed(2)} lang=$detected "${text.length > 50 ? '${text.substring(0, 50)}…' : text}"');
          }
          out.add(SttPhrase(text, isFinal,
              confidence: conf, languageCode: detected));
        }
      },
      onError: (Object e) => debugPrint('[stream] recognize error: $e'),
    );
    service.endlessStreamingRecognize(config, audio,
        restartTime: const Duration(minutes: 4));
    debugPrint('[stream] recognition started ($langCode)');
  }

  bool _restartingRec = false;

  /// Re-detect the language now: tear down + rebuild ONLY the recognition,
  /// keeping the mic running so there's no audio gap/clip. Each restart gets a
  /// FRESH audio pipe + service (the old in-place restart reused state and died
  /// after a couple). Use after each utterance so a language switch is caught.
  void restartRecognition({String? lang}) {
    if (lang != null) _lastLang = lang;
    if (_restartingRec || _out == null || _audio == null) return;
    _restartingRec = true;
    try {
      _respSub?.cancel();
      _respSub = null;
      try {
        _service?.dispose();
      } catch (_) {}
      _service = null;
      // Swap to a fresh audio pipe — the mic (_micSub) feeds whatever _audio is
      // now, so this is seamless; the old pipe + its state are dropped.
      final BehaviorSubject<List<int>>? old = _audio;
      _audio = BehaviorSubject<List<int>>();
      old?.close();
      _beginRecognition();
    } finally {
      _restartingRec = false;
    }
  }

  Future<void> stop() async {
    _generation++; // invalidate any in-flight start()
    await _micSub?.cancel();
    _micSub = null;
    try {
      await _recorder.stop();
    } catch (_) {}
    await _respSub?.cancel();
    _respSub = null;
    try {
      _service?.dispose();
    } catch (_) {}
    _service = null;
    await _audio?.close();
    _audio = null;
    final StreamController<SttPhrase>? out = _out;
    _out = null;
    if (out != null && !out.isClosed) await out.close();
  }

  Future<void> dispose() async {
    await stop();
    await _recorder.dispose();
  }
}
