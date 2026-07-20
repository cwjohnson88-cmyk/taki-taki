/// CLOUD MIC recognizer for ambient mode — captures the phone's BUILT-IN mic and
/// streams segments to Google Cloud Speech-to-Text.
///
/// Why this exists: the device speech recognizer doesn't let us choose the mic,
/// so connecting earbuds hands it the (in-ear) earbud mic — useless for hearing
/// a TV across the room. Here we own the capture via `record` and force the phone
/// mic: `manageBluetooth: false` refuses the Bluetooth SCO mic and leaves the
/// earbuds in high-quality A2DP media mode for the spoken read-out. Result: the
/// phone listens, the earbuds speak — full-duplex, no feedback.
///
/// Capture is continuous PCM16 @ 16 kHz. A simple energy VAD cuts the stream into
/// utterances on ~0.7 s silences; each utterance is sent to the cloud
/// `speech:recognize` REST endpoint and the transcript is emitted. All vendor
/// specifics (endpoint, request shape) stay in this file.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'http_shared.dart';
import 'package:record/record.dart';

import '../../languages.dart';

class CloudMicRecognizer {
  CloudMicRecognizer(this._apiKey);

  final String Function() _apiKey;
  final AudioRecorder _recorder = AudioRecorder();

  static const int _sampleRate = 16000;
  // VAD tuning (int16 PCM). Logged so it can be calibrated on real audio.
  static const double _speechRms = 550; // RMS above this = speech
  // Trailing silence that ends an utterance. Long enough to not clip the last
  // words of a sentence on a brief pause, short enough to stay responsive.
  static const int _hangMs = 600;
  static const int _minSpeechMs = 300; // ignore blips/clicks
  // Force-cut only for genuinely run-on speech with no pause. Normal sentences
  // finalize earlier on their natural pause (above), so this mostly bounds
  // worst-case latency without splitting typical sentences mid-word.
  static const int _maxSegMs = 6000;
  static const int _prerollMs = 300; // keep audio just before onset

  StreamController<String>? _out;
  StreamSubscription<Uint8List>? _sub;

  final BytesBuilder _seg = BytesBuilder(copy: false);
  final List<Uint8List> _preroll = [];
  int _prerollBytes = 0;
  bool _inSpeech = false;
  int _silenceMs = 0;
  int _segMs = 0;

  /// Begin continuous capture; emits one transcript string per detected
  /// utterance until [stop].
  Stream<String> start(String lang) {
    final StreamController<String> out = StreamController<String>();
    _out = out;
    final String langCode = languageFor(lang).sttLocale.replaceAll('_', '-');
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
        try {
          final List<InputDevice> devices = await _recorder.listInputDevices();
          for (final InputDevice d in devices) {
            if (d.type == InputDeviceType.builtIn) {
              mic = d;
              break;
            }
          }
          debugPrint('[cloudmic] inputs=${devices.map((d) => '${d.label}:${d.type.name}').toList()} '
              'forced=${mic?.label ?? 'default'}');
        } catch (e) {
          debugPrint('[cloudmic] listInputDevices failed: $e');
        }
        final Stream<Uint8List> pcm = await _recorder.startStream(
          RecordConfig(
            encoder: AudioEncoder.pcm16bits,
            sampleRate: _sampleRate,
            numChannels: 1,
            device: mic,
            // The crux: don't take the Bluetooth mic. Phone mic in, earbuds
            // stay in media mode for output.
            androidConfig: const AndroidRecordConfig(manageBluetooth: false),
            // Keep capturing even while our TTS read-out plays — otherwise the
            // recorder pauses on the first playback and never resumes.
            audioInterruption: AudioInterruptionMode.none,
          ),
        );
        _resetVad();
        _sub = pcm.listen(
          (data) => _onAudio(data, langCode),
          onError: (Object e) => debugPrint('[cloudmic] stream error: $e'),
          cancelOnError: false,
        );
      } catch (e) {
        debugPrint('[cloudmic] start failed: $e');
        if (!out.isClosed) {
          out.addError(e);
          await out.close();
        }
      }
    }();
    return out.stream;
  }

  void _resetVad() {
    _seg.clear();
    _preroll.clear();
    _prerollBytes = 0;
    _inSpeech = false;
    _silenceMs = 0;
    _segMs = 0;
  }

  void _onAudio(Uint8List data, String langCode) {
    final int ms = (data.length ~/ 2) * 1000 ~/ _sampleRate;
    final bool voiced = _rms(data) >= _speechRms;

    if (!_inSpeech) {
      // Maintain a short rolling pre-roll so we don't clip word onsets.
      _preroll.add(data);
      _prerollBytes += data.length;
      final int cap = _prerollMs * _sampleRate ~/ 1000 * 2;
      while (_prerollBytes > cap && _preroll.length > 1) {
        _prerollBytes -= _preroll.removeAt(0).length;
      }
      if (voiced) {
        _inSpeech = true;
        _silenceMs = 0;
        _segMs = 0;
        for (final Uint8List p in _preroll) {
          _seg.add(p);
          _segMs += (p.length ~/ 2) * 1000 ~/ _sampleRate;
        }
        _preroll.clear();
        _prerollBytes = 0;
        _seg.add(data);
        _segMs += ms;
      }
    } else {
      _seg.add(data);
      _segMs += ms;
      _silenceMs = voiced ? 0 : _silenceMs + ms;
      final bool ended = _silenceMs >= _hangMs;
      if (ended || _segMs >= _maxSegMs) {
        _finalizeSegment(langCode, forced: !ended);
      }
    }
  }

  void _finalizeSegment(String langCode, {bool forced = false}) {
    final Uint8List pcm = _seg.toBytes();
    final int durMs = _segMs;
    // On a mid-speech forced cut, carry a short tail into the next segment so a
    // word split by the cut still appears (whole) in the next recognition.
    const int overlapBytes = 400 * _sampleRate ~/ 1000 * 2; // ~400ms
    if (forced && pcm.length > overlapBytes) {
      _seg.clear();
      _preroll.clear();
      _prerollBytes = 0;
      _seg.add(Uint8List.sublistView(pcm, pcm.length - overlapBytes));
      _inSpeech = true;
      _silenceMs = 0;
      _segMs = overlapBytes ~/ 2 * 1000 ~/ _sampleRate;
    } else {
      _resetVad();
    }
    debugPrint('[cloudmic] segment ${durMs}ms${forced ? ' (forced)' : ''} (${pcm.length} bytes)');
    if (durMs < _minSpeechMs) return;
    unawaited(_recognizeAndEmit(pcm, langCode));
  }

  Future<void> _recognizeAndEmit(Uint8List pcm, String langCode) async {
    final StreamController<String>? out = _out;
    if (out == null || out.isClosed) return;
    final String text = await _recognize(pcm, langCode);
    debugPrint('[cloudmic] recognized "${text.length > 40 ? '${text.substring(0, 40)}…' : text}"');
    if (text.isNotEmpty && !out.isClosed) out.add(text);
  }

  double _rms(Uint8List bytes) {
    final int n = bytes.length ~/ 2;
    if (n == 0) return 0;
    final ByteData bd = ByteData.sublistView(bytes);
    double sum = 0;
    for (int i = 0; i < n; i++) {
      final double s = bd.getInt16(i * 2, Endian.little).toDouble();
      sum += s * s;
    }
    return math.sqrt(sum / n);
  }

  Future<String> _recognize(Uint8List pcm, String langCode) async {
    final String key = _apiKey();
    if (key.isEmpty) return '';
    try {
      final Uri uri = Uri.parse(
          'https://speech.googleapis.com/v1/speech:recognize?key=$key');
      final String body = jsonEncode({
        'config': {
          'encoding': 'LINEAR16',
          'sampleRateHertz': _sampleRate,
          'languageCode': langCode,
          'model': 'latest_short',
          'enableAutomaticPunctuation': true,
        },
        'audio': {'content': base64Encode(pcm)},
      });
      final http.Response res = await sharedHttp
          .post(uri,
              headers: {'Content-Type': 'application/json; charset=utf-8'},
              body: body)
          .timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        debugPrint('[cloudmic] STT ${res.statusCode}: ${res.body}');
        return '';
      }
      final Map<String, dynamic> j =
          jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
      final List<dynamic>? results = j['results'] as List<dynamic>?;
      if (results == null || results.isEmpty) return '';
      final StringBuffer sb = StringBuffer();
      for (final dynamic r in results) {
        final List<dynamic>? alts = (r as Map)['alternatives'] as List<dynamic>?;
        if (alts != null && alts.isNotEmpty) {
          sb.write((alts.first as Map)['transcript'] ?? '');
        }
      }
      return sb.toString().trim();
    } catch (e) {
      debugPrint('[cloudmic] recognize error: $e');
      return '';
    }
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    try {
      await _recorder.stop();
    } catch (_) {}
    final StreamController<String>? out = _out;
    _out = null;
    if (out != null && !out.isClosed) await out.close();
    _resetVad();
  }

  Future<void> dispose() async {
    await stop();
    await _recorder.dispose();
  }
}
