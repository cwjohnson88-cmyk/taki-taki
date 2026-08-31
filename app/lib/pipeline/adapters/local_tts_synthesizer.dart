/// DESKTOP offline TTS — plays speech from the local Taki TTS engine.
///
/// Windows/Linux ship no Thai/Khmer/etc. system voice, so flutter_tts can't
/// speak most languages. Instead the desktop runs a local voice engine
/// (desktop/tts_server: MMS-TTS + per-language word segmentation, all offline)
/// and this adapter POSTs text → gets a WAV → plays it on the audio device,
/// emitting the same [SynthEvent] lifecycle as every other synthesizer.
///
/// Engine absent → speak throws and the caller falls back (HybridSynthesizer →
/// flutter_tts), so the app degrades gracefully.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../languages.dart';
import '../pipeline_events.dart';
import '../synthesizer.dart';
import 'http_shared.dart';

class LocalTtsSynthesizer implements Synthesizer {
  LocalTtsSynthesizer({this.port = 47821, this.gain});

  final int port;
  final double Function()? gain;
  final AudioPlayer _player = AudioPlayer();
  StreamSubscription<void>? _completeSub;
  int _seq = 0;

  bool? _healthy;
  DateTime _checkedAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<bool> get available async {
    final DateTime now = DateTime.now();
    if (_healthy != null && now.difference(_checkedAt).inSeconds < 10) {
      return _healthy!;
    }
    _checkedAt = now;
    try {
      final resp = await sharedHttp
          .get(Uri.parse('http://127.0.0.1:$port/health'))
          .timeout(const Duration(milliseconds: 800));
      _healthy = resp.statusCode == 200;
    } catch (_) {
      _healthy = false;
    }
    return _healthy!;
  }

  @override
  Stream<SynthEvent> speak(String text, LangCode targetLang,
      {String? voiceGender, double rate = 1.0}) async* {
    if (!await available) {
      throw StateError('Taki TTS engine not running on :$port');
    }
    final String lang = languageFor(targetLang).mtCode;
    final resp = await sharedHttp
        .post(Uri.parse('http://127.0.0.1:$port/speak'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'text': text, 'lang': lang}))
        .timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) {
      throw StateError('TTS engine ${resp.statusCode}: '
          '${utf8.decode(resp.bodyBytes)}');
    }

    // Write the WAV to a rotating temp file and play it. Prepend a short silence
    // so the audio device's start-up latency (audioplayers on Windows clips the
    // first ~100ms) eats silence instead of the first syllable.
    final Uint8List padded = _prependSilence(resp.bodyBytes, 180);
    final Directory dir = await getTemporaryDirectory();
    final String path = '${dir.path}/taki_tts_${_seq++ % 4}.wav';
    await File(path).writeAsBytes(padded, flush: true);

    final Completer<void> done = Completer<void>();
    _playing = done; // so stop() can release this wait — see stop()
    await _completeSub?.cancel();
    _completeSub = _player.onPlayerComplete.listen((_) {
      if (!done.isCompleted) done.complete();
    });
    try {
      await _player.setVolume((gain?.call() ?? 1.0).clamp(0.0, 2.0));
    } catch (_) {}
    await _player.stop();
    await _player.play(DeviceFileSource(path));
    yield const SynthStarted();
    try {
      await done.future.timeout(const Duration(seconds: 30));
    } catch (_) {}
    yield const SynthCompleted();
  }

  @override
  Future<void> stop() async {
    try {
      await _player.stop();
    } catch (e) {
      debugPrint('[localTTS] stop: $e');
    }
    // Release the wait in speak(): AudioPlayer.stop() emits no onPlayerComplete,
    // so barge-in otherwise sat on the 30s timeout with the app frozen (an
    // `async*` only reacts to cancellation at its next yield).
    final Completer<void>? c = _playing;
    _playing = null;
    if (c != null && !c.isCompleted) c.complete();
  }

  /// The wait that [speak] is currently parked on, so [stop] can release it.
  Completer<void>? _playing;

  /// Insert [ms] of leading silence into a LINEAR16 WAV (after the `data` chunk
  /// header), updating the data + RIFF sizes. Frame-aligned; reads the real
  /// sample rate / channels / bit depth from `fmt `.
  Uint8List _prependSilence(Uint8List wav, int ms) {
    if (wav.length < 44) return wav;
    final ByteData bd = ByteData.sublistView(wav);
    int sampleRate = 16000, channels = 1, bits = 16;
    int pos = 12, dataStart = -1, dataSizePos = -1, dataSize = 0;
    while (pos + 8 <= wav.length) {
      final String id = String.fromCharCodes(wav, pos, pos + 4);
      final int size = bd.getUint32(pos + 4, Endian.little);
      if (id == 'fmt ') {
        channels = bd.getUint16(pos + 10, Endian.little);
        sampleRate = bd.getUint32(pos + 12, Endian.little);
        bits = bd.getUint16(pos + 22, Endian.little);
      } else if (id == 'data') {
        dataStart = pos + 8;
        dataSizePos = pos + 4;
        dataSize = size;
        break;
      }
      pos += 8 + size + (size.isOdd ? 1 : 0);
    }
    if (dataStart < 0) return wav;
    final int blockAlign = channels * (bits ~/ 8);
    int silence = (ms * sampleRate * blockAlign) ~/ 1000;
    silence -= silence % (blockAlign == 0 ? 1 : blockAlign);
    if (silence <= 0) return wav;
    final Uint8List out = Uint8List(wav.length + silence);
    out.setRange(0, dataStart, wav);
    out.setRange(dataStart + silence, out.length, wav, dataStart);
    final ByteData obd = ByteData.sublistView(out);
    obd.setUint32(dataSizePos, dataSize + silence, Endian.little);
    obd.setUint32(4, obd.getUint32(4, Endian.little) + silence, Endian.little);
    return out;
  }
}
