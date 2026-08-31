/// PREMIUM cloud STT for Taki·Taki (the Desktop Pro accuracy engine).
///
/// Deepgram nova-3 streaming over a WebSocket — professional-grade, low-latency,
/// accurate across 31 of the app's 33 languages (verified against the live API;
/// see memory reference_deepgram_stt_matrix). The mic is captured locally as
/// PCM16 @16k mono via the `record` package and streamed to Deepgram; interim
/// hypotheses come back as [AsrPartial], the finalized utterance as [AsrFinal].
///
/// Model/language: ALWAYS nova-3 with the EXPLICIT per-language code — never
/// `multi`, which returns garbage on Thai. Two languages Deepgram doesn't cover
/// (Khmer `km`, Swahili `sw`) make [start] error immediately so the hybrid
/// wrapper falls back to the offline engine for that turn.
///
/// Vendor-neutral outside this file: nothing Deepgram-specific leaks past here.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import '../../languages.dart';
import '../pipeline_events.dart';
import '../speech_recognizer.dart';

class DeepgramStreamingRecognizer implements SpeechRecognizer {
  DeepgramStreamingRecognizer(this._apiKey,
      {this.model = 'nova-3', this.autoEndpoint = true, this.continuous = false});

  final String Function() _apiKey;
  final String model;

  /// When true (Quick Chat), a natural pause ends the turn (Deepgram
  /// `speech_final`, like the device recognizer's silence auto-end). When false
  /// (hold-to-talk), only [finish] ends the turn — so a mid-utterance pause
  /// while the button is held doesn't cut the turn short.
  final bool autoEndpoint;

  /// When true (Classroom Broadcast Hub host), each `speech_final` emits an
  /// [AsrFinal] for that utterance but KEEPS the stream open — the speaker talks
  /// for the whole session and every sentence is broadcast as it lands. Requires
  /// [autoEndpoint] true. The stream only closes on [finish]/[cancel].
  final bool continuous;
  static const int _sampleRate = 16000;

  /// The app's 33 languages minus the two Deepgram can't do (km, sw). Map keys
  /// are the app `mtCode`s; values are the Deepgram language codes. Identity for
  /// almost all — kept explicit so an unsupported language is a lookup miss, not
  /// a silent bad request.
  static const Map<String, String> _dg = <String, String>{
    'ar': 'ar', 'bn': 'bn', 'cs': 'cs', 'da': 'da', 'de': 'de', 'el': 'el',
    'en': 'en', 'es': 'es', 'fa': 'fa', 'fi': 'fi', 'fr': 'fr', 'he': 'he',
    'hi': 'hi', 'id': 'id', 'it': 'it', 'ja': 'ja', 'ko': 'ko', 'ms': 'ms',
    'nl': 'nl', 'no': 'no', 'pl': 'pl', 'pt': 'pt', 'ru': 'ru', 'sv': 'sv',
    'th': 'th', 'tl': 'tl', 'tr': 'tr', 'uk': 'uk', 'ur': 'ur', 'vi': 'vi',
    'zh': 'zh',
    // NOT supported by Deepgram (any model): km (Khmer), sw (Swahili).
  };

  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _micSub;
  WebSocket? _ws;
  StreamController<AsrEvent>? _out;
  String _finalized = ''; // concatenation of is_final segments this turn
  String _interim = ''; // latest not-yet-final hypothesis
  bool _closed = false;

  /// Bumped by every start() and cancel(). The async start closure compares its
  /// captured value before installing the socket/mic, so a cancel that lands
  /// mid-startup can't be undone by the closure it raced.
  int _generation = 0;

  /// Whether Deepgram can recognize [sourceLang] at all (false → hybrid falls
  /// back to the offline engine, e.g. Khmer/Swahili).
  static bool supports(LangCode sourceLang) =>
      _dg.containsKey(languageFor(sourceLang).mtCode);

  @override
  Stream<AsrEvent> start(LangCode sourceLang) {
    final StreamController<AsrEvent> out = StreamController<AsrEvent>();
    _out = out;
    _finalized = '';
    _interim = '';
    _closed = false;

    final String mt = languageFor(sourceLang).mtCode;
    final String? lang = _dg[mt];
    final String key = _apiKey().trim();

    // Startup is slow (WebSocket connect is allowed 8s, plus mic permission), so
    // cancel() routinely completes before this closure resumes. Each await point
    // re-checks the generation; otherwise the closure re-armed _ws and the mic
    // AFTER teardown — recording indefinitely and streaming audio to Deepgram
    // with nothing left able to stop it.
    final int gen = ++_generation;
    () async {
      try {
        if (lang == null) {
          throw StateError('deepgram: unsupported language "$mt"');
        }
        if (key.isEmpty) {
          throw StateError('deepgram: no api key');
        }
        if (!await _recorder.hasPermission()) {
          throw StateError('microphone permission denied');
        }

        final Uri uri = Uri.parse(
          'wss://api.deepgram.com/v1/listen'
          '?model=$model'
          '&language=$lang'
          '&encoding=linear16'
          '&sample_rate=$_sampleRate'
          '&channels=1'
          '&interim_results=true'
          '&smart_format=true'
          '&endpointing=${autoEndpoint ? '300' : 'false'}',
        );
        if (gen != _generation) return; // cancelled before we opened the socket
        final WebSocket ws = await WebSocket.connect(
          uri.toString(),
          headers: <String, dynamic>{'Authorization': 'Token $key'},
        ).timeout(const Duration(seconds: 8));
        if (gen != _generation) {
          // Cancelled while connecting — close the orphan rather than adopt it.
          try {
            await ws.close();
          } catch (_) {}
          return;
        }
        _ws = ws;
        ws.listen(_onMessage,
            onError: (Object e) => _fail(e), onDone: _onSocketDone);

        // Start the mic and pump PCM frames into the socket.
        final Stream<Uint8List> mic = await _recorder.startStream(
          const RecordConfig(
            encoder: AudioEncoder.pcm16bits,
            sampleRate: _sampleRate,
            numChannels: 1,
          ),
        );
        if (gen != _generation) {
          try {
            await _recorder.stop();
          } catch (_) {}
          try {
            await ws.close();
          } catch (_) {}
          return;
        }
        _micSub = mic.listen(
          (Uint8List chunk) {
            if (ws.readyState == WebSocket.open) ws.add(chunk);
          },
          onError: (Object e) => debugPrint('[deepgram] mic: $e'),
        );
      } catch (e) {
        _fail(e);
      }
    }();

    return out.stream;
  }

  void _onMessage(dynamic raw) {
    final StreamController<AsrEvent>? out = _out;
    if (out == null || out.isClosed) return;
    if (raw is! String) return;
    Map<String, dynamic> m;
    try {
      m = jsonDecode(raw) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final String type = (m['type'] as String?) ?? 'Results';
    if (type != 'Results') return; // Metadata / SpeechStarted etc. — ignore

    final Map<String, dynamic>? channel = m['channel'] as Map<String, dynamic>?;
    final List<dynamic>? alts = channel?['alternatives'] as List<dynamic>?;
    final String transcript = (alts != null && alts.isNotEmpty)
        ? ((alts.first as Map)['transcript'] as String? ?? '')
        : '';
    final bool isFinal = m['is_final'] == true;
    final bool speechFinal = m['speech_final'] == true;

    if (isFinal) {
      if (transcript.trim().isNotEmpty) {
        _finalized = '${_finalized.trim()} ${transcript.trim()}'.trim();
      }
      _interim = '';
    } else {
      _interim = transcript;
    }

    final String live = '$_finalized $_interim'.trim();
    if (autoEndpoint && speechFinal) {
      // End of utterance → final for the turn (mirror the device recognizer's
      // silence auto-end). Ignore a premature empty endpoint.
      if (_finalized.trim().isEmpty && live.isEmpty) return;
      out.add(AsrFinal(_finalized.trim()));
      if (continuous) {
        // Keep listening — reset for the next sentence, stream stays open.
        _finalized = '';
        _interim = '';
      } else {
        out.close();
        unawaited(_teardown());
      }
    } else if (live.isNotEmpty) {
      out.add(AsrPartial(live));
    }
  }

  void _onSocketDone() {
    final StreamController<AsrEvent>? out = _out;
    if (out != null && !out.isClosed) {
      // Socket closed without a speech_final (e.g. we asked to close) — flush
      // whatever we have as the final.
      out.add(AsrFinal(_finalized.trim()));
      out.close();
    }
    unawaited(_teardown());
  }

  void _fail(Object e) {
    final StreamController<AsrEvent>? out = _out;
    if (out != null && !out.isClosed) {
      out.addError(e is StateError ? e : StateError('deepgram: $e'));
    }
    unawaited(_teardown());
  }

  @override
  Future<void> finish() async {
    // Manual end-of-turn (hold-to-talk release). Stop the mic, ask Deepgram to
    // finalize, and emit the best transcript we have now — don't wait on the net.
    await _stopMic();
    try {
      _ws?.add(jsonEncode(<String, String>{'type': 'CloseStream'}));
    } catch (_) {}
    final StreamController<AsrEvent>? out = _out;
    if (out != null && !out.isClosed) {
      final String text = '$_finalized $_interim'.trim();
      out.add(AsrFinal(text));
      await out.close();
    }
    unawaited(_teardown());
  }

  @override
  Future<void> cancel() async {
    _generation++; // invalidate any in-flight start()
    final StreamController<AsrEvent>? out = _out;
    _out = null;
    if (out != null && !out.isClosed) await out.close();
    await _teardown();
  }

  Future<void> _stopMic() async {
    try {
      await _micSub?.cancel();
      _micSub = null;
      if (await _recorder.isRecording()) await _recorder.stop();
    } catch (e) {
      debugPrint('[deepgram] stopMic: $e');
    }
  }

  Future<void> _teardown() async {
    if (_closed) return;
    _closed = true;
    await _stopMic();
    try {
      await _ws?.close();
    } catch (_) {}
    _ws = null;
    _out = null;
  }
}
