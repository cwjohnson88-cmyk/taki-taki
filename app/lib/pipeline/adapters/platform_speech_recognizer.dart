/// OFFLINE/PLATFORM ASR adapter — the device's built-in speech recognizer via
/// `speech_to_text`. Free (no API key, no bill), real-time, and gives live
/// partial transcripts. It owns the OS mic itself.
///
/// This is the spec's "platform recognizer" offline option (tier spec §2). It
/// replaced on-device Whisper as the default after Whisper ran ~100s/phrase on
/// target hardware (kept behind the same interface; see offline_speech_recognizer).
///
/// NOTE on "on-device": we currently let the platform pick (onDevice:false) so it
/// works out of the box — Android's recognizer is free but may use the network
/// for languages whose on-device model isn't installed. TODO(privacy): prefer
/// onDevice:true once we detect the on-device model is present, to honor the
/// text-is-the-firewall posture. All speech_to_text types stay in this file.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../languages.dart';
import '../pipeline_events.dart';
import '../preparable.dart';
import '../speech_recognizer.dart';

class PlatformSpeechRecognizer implements SpeechRecognizer, Preparable {
  /// [pauseFor] = how long a silence ends an utterance (a final). Short (~0.7s)
  /// for ambient mode so it chunks sentence-by-sentence and stays responsive;
  /// null = engine default (longer) for take-turns where the user taps stop.
  PlatformSpeechRecognizer({
    this.pauseFor,
    this.listenFor = const Duration(minutes: 2),
  });

  final Duration? pauseFor;
  final Duration listenFor;

  /// Force the phone's ON-DEVICE speech model (no network). Set true for offline
  /// use (airplane mode / no signal); requires the language's offline model to be
  /// installed on the phone. Mutable so the hybrid can flip it per turn.
  bool onDevice = false;

  final SpeechToText _stt = SpeechToText();
  bool _initialized = false;

  StreamController<AsrEvent>? _out;
  String _lastWords = '';
  bool _finalSent = false;

  /// Backstop so a turn never hangs (some devices emit partials but never an
  /// end-of-speech event, esp. offline). Two stages: a generous window BEFORE you
  /// start talking (think time), then a shorter silence once you've begun. The
  /// platform's own endpoint usually fires first online; this only covers the gap.
  static const Duration _initialWait = Duration(seconds: 8); // before first words
  static const Duration _postSpeechSilence = Duration(milliseconds: 2500);
  Timer? _silenceTimer;
  bool _heardSpeech = false;

  void _armSilence() {
    _silenceTimer?.cancel();
    _silenceTimer =
        Timer(_heardSpeech ? _postSpeechSilence : _initialWait, _emitFinal);
  }

  Future<bool> _ensureInit() async {
    if (_initialized) return true;
    _initialized = await _stt.initialize(
      onError: (e) => debugPrint('[ASR] stt error: ${e.errorMsg}'),
      onStatus: _onStatus,
    );
    return _initialized;
  }

  @override
  Future<void> prepare(Iterable<LangCode> languages) async {
    await _ensureInit();
  }

  @override
  Stream<AsrEvent> start(LangCode sourceLang) {
    final StreamController<AsrEvent> out = StreamController<AsrEvent>();
    _out = out;
    _lastWords = '';
    _finalSent = false;
    _heardSpeech = false;

    () async {
      final bool ok = await _ensureInit();
      if (!ok) {
        if (!out.isClosed) {
          out.addError(StateError('Speech recognition unavailable on device'));
          await out.close();
        }
        return;
      }
      try {
        // A prior session may not be fully torn down when start() is called
        // again quickly (rapid tap-to-talk). Stop it first so listen() doesn't
        // silently no-op and hang the caller.
        if (_stt.isListening) {
          await _stt.stop();
          await Future<void>.delayed(const Duration(milliseconds: 120));
        }
        await _stt.listen(
          onResult: (SpeechRecognitionResult r) {
            if (out.isClosed) return;
            _lastWords = r.recognizedWords;
            if (r.finalResult) {
              _emitFinal();
            } else {
              out.add(AsrPartial(r.recognizedWords));
              if (r.recognizedWords.trim().isNotEmpty) _heardSpeech = true;
              _armSilence(); // speech activity → push the finalize backstop out
            }
          },
          listenOptions: SpeechListenOptions(
            partialResults: true,
            localeId: _toLocaleId(sourceLang),
            listenMode: ListenMode.dictation,
            cancelOnError: true,
            // Network recognizer by default (broad language coverage); the hybrid
            // flips this true when offline to use the on-device model.
            onDevice: onDevice,
            listenFor: listenFor,
            pauseFor: pauseFor,
          ),
        );
        _armSilence(); // start the no-speech / no-endpoint backstop
      } catch (e) {
        // Surface a failed start so the UI recovers instead of sitting stuck.
        debugPrint('[ASR] listen() failed: $e');
        if (!out.isClosed) {
          out.addError(e);
          await out.close();
        }
      }
    }();

    return out.stream;
  }

  @override
  Future<void> finish() async {
    // Ask the recognizer to finalize; the final arrives via onResult/onStatus.
    if (_stt.isListening) await _stt.stop();
  }

  @override
  Future<void> cancel() async {
    _silenceTimer?.cancel();
    await _stt.cancel();
    final StreamController<AsrEvent>? out = _out;
    _out = null;
    if (out != null && !out.isClosed) await out.close();
  }

  /// If listening ends without a final result event, synthesize the final from
  /// the last partial so the pipeline never hangs.
  void _onStatus(String status) {
    debugPrint('[ASR] stt status: $status');
    if (status == 'done' || status == 'notListening') {
      _emitFinal();
    }
  }

  void _emitFinal() {
    _silenceTimer?.cancel();
    final StreamController<AsrEvent>? out = _out;
    if (out == null || out.isClosed || _finalSent) return;
    _finalSent = true;
    out.add(AsrFinal(_lastWords));
    out.close();
  }

  /// Resolve the speech-recognition locale id from the language registry.
  String _toLocaleId(LangCode code) => languageFor(code).sttLocale;
}
