/// OFFLINE ASR adapter — on-device Whisper via `whisper_ggml_plus`.
///
/// SHELVED as the default: on target hardware (a Redmi) the prebuilt native lib
/// ran ~100s for a ~5s clip — accurate but far too slow for near-real-time, and
/// `tiny` was barely faster than `base`. The current default is the platform
/// recognizer (see platform_speech_recognizer). This adapter is kept, behind the
/// same interface, as the "true fully-offline" option for capable hardware.
///
/// It owns its capture: [start] opens the mic and buffers PCM; [finish] stops the
/// mic, writes a 16 kHz mono WAV, transcribes, emits one [AsrFinal], and DELETES
/// the temp file (nothing persisted — privacy firewall). No partials offline.
/// The model downloads once on first use. All vendor types stay in this file.
library;

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:whisper_ggml_plus/whisper_ggml_plus.dart';

import '../../audio/mic_capture_source.dart';
import '../pipeline_events.dart';
import '../preparable.dart';
import '../speech_recognizer.dart';

class OfflineSpeechRecognizer implements SpeechRecognizer, Preparable {
  OfflineSpeechRecognizer({
    this.model = WhisperModel.tiny,
    AudioCaptureSource? capture,
  }) : _capture = capture ?? RecordMicCapture();

  final WhisperModel model;
  final AudioCaptureSource _capture;
  final WhisperController _whisper = WhisperController();

  bool _modelReady = false;
  StreamController<AsrEvent>? _out;
  StreamSubscription<AudioChunk>? _sub;
  final BytesBuilder _pcm = BytesBuilder(copy: false);
  LangCode _sourceLang = 'en';

  @override
  Future<void> prepare(Iterable<LangCode> languages) => _ensureModel();

  @override
  Stream<AsrEvent> start(LangCode sourceLang) {
    final StreamController<AsrEvent> out = StreamController<AsrEvent>();
    _out = out;
    _sourceLang = sourceLang;
    _pcm.clear();

    () async {
      try {
        final Stream<AudioChunk> mic = await _capture.start();
        _sub = mic.listen(
          (chunk) => _pcm.add(chunk.bytes),
          onError: (Object e) {
            if (!out.isClosed) out.addError(e);
          },
        );
      } on MicPermissionDenied {
        if (!out.isClosed) {
          out.addError(MicPermissionDenied());
          await out.close();
        }
      } catch (e) {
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
    await _capture.stop();
    await _sub?.cancel();
    _sub = null;

    final StreamController<AsrEvent>? out = _out;
    if (out == null || out.isClosed) return;

    final Uint8List bytes = _pcm.toBytes();
    debugPrint('[ASR] buffered ${bytes.length} bytes; transcribing …');
    if (bytes.isEmpty) {
      out.add(const AsrFinal(''));
      await out.close();
      return;
    }

    await _ensureModel();
    final File wav = await _writePcmAsWav(bytes);
    try {
      final result = await _whisper.transcribe(
        model: model,
        audioPath: wav.path,
        lang: _sourceLang,
      );
      final String text = result?.transcription.text.trim() ?? '';
      debugPrint('[ASR] transcription result: "$text"');
      if (!out.isClosed) out.add(AsrFinal(text));
    } catch (e) {
      if (!out.isClosed) out.addError(e);
    } finally {
      if (await wav.exists()) await wav.delete();
      if (!out.isClosed) await out.close();
    }
  }

  @override
  Future<void> cancel() async {
    await _capture.stop();
    await _sub?.cancel();
    _sub = null;
    final StreamController<AsrEvent>? out = _out;
    _out = null;
    if (out != null && !out.isClosed) await out.close();
  }

  Future<void> _ensureModel() async {
    if (_modelReady) return;
    await _whisper.downloadModel(model);
    _modelReady = true;
  }

  /// Wrap raw PCM16 mono @16 kHz in a minimal WAV container Whisper can read.
  Future<File> _writePcmAsWav(Uint8List pcm) async {
    const int sampleRate = RecordMicCapture.sampleRate;
    const int channels = RecordMicCapture.numChannels;
    const int bitsPerSample = 16;
    final int byteRate = sampleRate * channels * bitsPerSample ~/ 8;
    final int blockAlign = channels * bitsPerSample ~/ 8;
    final int dataLen = pcm.length;

    final BytesBuilder b = BytesBuilder();
    void str(String s) => b.add(s.codeUnits);
    void u32(int v) =>
        b.add(Uint8List(4)..buffer.asByteData().setUint32(0, v, Endian.little));
    void u16(int v) =>
        b.add(Uint8List(2)..buffer.asByteData().setUint16(0, v, Endian.little));

    str('RIFF');
    u32(36 + dataLen);
    str('WAVE');
    str('fmt ');
    u32(16);
    u16(1);
    u16(channels);
    u32(sampleRate);
    u32(byteRate);
    u16(blockAlign);
    u16(bitsPerSample);
    str('data');
    u32(dataLen);
    b.add(pcm);

    final Directory dir = await getTemporaryDirectory();
    final File f = File('${dir.path}/turn_${identityHashCode(pcm)}.wav');
    await f.writeAsBytes(b.toBytes(), flush: true);
    return f;
  }
}
