/// DESKTOP hold-to-talk recognizer — records mic PCM while held, transcribes it
/// with the local Whisper engine on release.
///
/// Windows/Linux have no usable built-in dictation (the legacy Windows recognizer
/// garbles everything), so the desktop captures raw mic audio via the `record`
/// package and POSTs a WAV to the local Whisper STT engine (desktop/stt_server,
/// faster-whisper, offline). Whisper isn't streaming, so this emits only the
/// final transcript — matching the SpeechRecognizer contract for non-partial
/// engines.
///
/// Engine down / mic error → emits AsrError and the caller can fall back.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import '../../languages.dart';
import '../pipeline_events.dart';
import '../speech_recognizer.dart';
import 'http_shared.dart';

class WhisperMicRecognizer implements SpeechRecognizer {
  WhisperMicRecognizer({this.port = 47822});

  final int port;
  static const int _sampleRate = 16000;

  final AudioRecorder _recorder = AudioRecorder();
  StreamSubscription<Uint8List>? _micSub;
  final BytesBuilder _pcm = BytesBuilder();
  StreamController<AsrEvent>? _out;
  String _lang = 'en';
  bool _recording = false;

  /// Bumped by every start() and cancel(). An async start closure compares its
  /// captured value against this before installing any state, so a cancel that
  /// lands mid-startup can't be undone by the closure it raced.
  int _generation = 0;

  @override
  Stream<AsrEvent> start(LangCode sourceLang) {
    _lang = languageFor(sourceLang).mtCode;
    final StreamController<AsrEvent> out = StreamController<AsrEvent>();
    _out = out;
    _pcm.clear();
    // Startup is async (permission + startStream), so cancel() can complete
    // BEFORE this closure resumes. Without a generation check the closure then
    // re-armed _recording/_micSub after teardown and the mic recorded forever,
    // with no indicator and no way to stop short of killing the app.
    final int gen = ++_generation;
    () async {
      try {
        if (!await _recorder.hasPermission()) {
          out.addError(StateError('microphone permission denied'));
          await out.close();
          return;
        }
        if (gen != _generation) return; // cancelled while asking permission
        final Stream<Uint8List> stream = await _recorder.startStream(
          const RecordConfig(
            encoder: AudioEncoder.pcm16bits,
            sampleRate: _sampleRate,
            numChannels: 1,
          ),
        );
        if (gen != _generation) {
          // Cancelled while the recorder was starting — it's live but orphaned.
          try {
            await _recorder.stop();
          } catch (_) {}
          return;
        }
        _recording = true;
        _micSub = stream.listen(_pcm.add,
            onError: (Object e) => debugPrint('[whisper] mic: $e'));
      } catch (e) {
        out.addError(StateError('mic start failed: $e'));
        await out.close();
      }
    }();
    return out.stream;
  }

  @override
  Future<void> finish() async {
    if (!_recording) return;
    _recording = false;
    await _stopMic();
    final StreamController<AsrEvent>? out = _out;
    final Uint8List pcm = _pcm.toBytes();
    _pcm.clear();
    if (out == null || out.isClosed) return;
    if (pcm.lengthInBytes < _sampleRate) {
      // < ~0.25s of audio → nothing worth transcribing.
      out.add(const AsrFinal(''));
      await out.close();
      return;
    }
    try {
      final Uint8List wav = _wrapWav(pcm);
      final resp = await sharedHttp
          .post(Uri.parse('http://127.0.0.1:$port/transcribe'),
              headers: {'Content-Type': 'audio/wav', 'X-Lang': _lang},
              body: wav)
          .timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200) {
        out.addError(StateError('STT engine ${resp.statusCode}'));
      } else {
        final String text =
            (jsonDecode(utf8.decode(resp.bodyBytes)) as Map)['text'] as String;
        out.add(AsrFinal(text.trim()));
      }
    } catch (e) {
      out.addError(StateError('transcribe failed: $e'));
    } finally {
      if (!out.isClosed) await out.close();
    }
  }

  @override
  Future<void> cancel() async {
    _generation++; // invalidate any in-flight start()
    _recording = false;
    await _stopMic();
    _pcm.clear();
    final StreamController<AsrEvent>? out = _out;
    _out = null;
    if (out != null && !out.isClosed) await out.close();
  }

  Future<void> _stopMic() async {
    try {
      await _micSub?.cancel();
      _micSub = null;
      if (await _recorder.isRecording()) await _recorder.stop();
    } catch (e) {
      debugPrint('[whisper] stop: $e');
    }
  }

  /// Wrap raw little-endian PCM16 mono @16k in a minimal WAV container.
  Uint8List _wrapWav(Uint8List pcm) {
    final int dataLen = pcm.lengthInBytes;
    final ByteData h = ByteData(44);
    void s(int off, String tag) {
      for (int i = 0; i < tag.length; i++) {
        h.setUint8(off + i, tag.codeUnitAt(i));
      }
    }

    s(0, 'RIFF');
    h.setUint32(4, 36 + dataLen, Endian.little);
    s(8, 'WAVE');
    s(12, 'fmt ');
    h.setUint32(16, 16, Endian.little); // PCM chunk size
    h.setUint16(20, 1, Endian.little); // PCM
    h.setUint16(22, 1, Endian.little); // mono
    h.setUint32(24, _sampleRate, Endian.little);
    h.setUint32(28, _sampleRate * 2, Endian.little); // byte rate
    h.setUint16(32, 2, Endian.little); // block align
    h.setUint16(34, 16, Endian.little); // bits/sample
    s(36, 'data');
    h.setUint32(40, dataLen, Endian.little);
    return Uint8List.fromList(h.buffer.asUint8List() + pcm);
  }
}
