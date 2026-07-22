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

    // Write the WAV to a rotating temp file and play it.
    final Directory dir = await getTemporaryDirectory();
    final String path = '${dir.path}/taki_tts_${_seq++ % 4}.wav';
    await File(path).writeAsBytes(resp.bodyBytes, flush: true);

    final Completer<void> done = Completer<void>();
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
  }
}
