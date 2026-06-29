/// Downloads + stores the bundled-offline speech models (Phase 1).
///
/// Phase 1 uses ONE multilingual Whisper model (sherpa-onnx, int8) that covers
/// English + Spanish + Thai (+ ~100 more) for offline recognition, plus the small
/// Silero VAD model for endpointing. Files are fetched on demand (one-time, while
/// online), stored in app support storage, and reused fully offline thereafter.
///
/// int8 files are downloaded individually (no fp32, no tar.bz2 extraction — bzip2
/// in pure Dart is slow). All sherpa-onnx specifics that touch the filesystem live
/// here; the recognizer (sherpa_recognizer.dart) just consumes the paths.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// App-wide shared instance (used by the recognizer + the download UI).
final OfflineModelStore offlineModelStore = OfflineModelStore();

class OfflineAsrPaths {
  const OfflineAsrPaths(this.encoder, this.decoder, this.tokens, this.vad);
  final String encoder;
  final String decoder;
  final String tokens;
  final String vad;
}

class OfflineModelStore {
  // Multilingual Whisper "base" (int8) — covers en/es/th + ~100 langs + offline
  // language-ID. ~ encoder+decoder ≈ 100-150 MB. Swap to "tiny" if too slow.
  static const Map<String, String> _files = <String, String>{
    'base-encoder.int8.onnx':
        'https://huggingface.co/csukuangfj/sherpa-onnx-whisper-base/resolve/main/base-encoder.int8.onnx',
    'base-decoder.int8.onnx':
        'https://huggingface.co/csukuangfj/sherpa-onnx-whisper-base/resolve/main/base-decoder.int8.onnx',
    'base-tokens.txt':
        'https://huggingface.co/csukuangfj/sherpa-onnx-whisper-base/resolve/main/base-tokens.txt',
    'silero_vad.onnx':
        'https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/silero_vad.onnx',
  };

  Directory? _dirCache;

  Future<Directory> _dir() async {
    if (_dirCache != null) return _dirCache!;
    final Directory base = await getApplicationSupportDirectory();
    final Directory m = Directory('${base.path}/offline_asr');
    if (!m.existsSync()) m.createSync(recursive: true);
    _dirCache = m;
    return m;
  }

  Future<bool> isInstalled() async {
    final Directory m = await _dir();
    for (final String name in _files.keys) {
      final File f = File('${m.path}/$name');
      if (!f.existsSync() || f.lengthSync() == 0) return false;
    }
    return true;
  }

  Future<OfflineAsrPaths> paths() async {
    final Directory m = await _dir();
    return OfflineAsrPaths(
      '${m.path}/base-encoder.int8.onnx',
      '${m.path}/base-decoder.int8.onnx',
      '${m.path}/base-tokens.txt',
      '${m.path}/silero_vad.onnx',
    );
  }

  /// Download any missing files. [onProgress] reports 0..1 by file count.
  /// Resumable-ish: a fully-written file is skipped; partials are re-fetched.
  Future<void> download({void Function(double)? onProgress}) async {
    final Directory m = await _dir();
    final http.Client client = http.Client();
    try {
      int done = 0;
      for (final MapEntry<String, String> e in _files.entries) {
        final File f = File('${m.path}/${e.key}');
        if (!(f.existsSync() && f.lengthSync() > 0)) {
          await _downloadFile(client, e.value, f);
        }
        done++;
        onProgress?.call(done / _files.length);
      }
    } finally {
      client.close();
    }
  }

  Future<void> _downloadFile(http.Client client, String url, File dest) async {
    debugPrint('[offlineModel] downloading $url');
    final http.Request req = http.Request('GET', Uri.parse(url))
      ..followRedirects = true;
    final http.StreamedResponse resp =
        await client.send(req).timeout(const Duration(minutes: 5));
    if (resp.statusCode != 200) {
      throw HttpException('Download ${resp.statusCode} for $url');
    }
    final File part = File('${dest.path}.part');
    final IOSink sink = part.openWrite();
    try {
      await resp.stream.pipe(sink);
    } finally {
      await sink.close();
    }
    if (part.lengthSync() == 0) {
      part.deleteSync();
      throw HttpException('Empty download for $url');
    }
    if (dest.existsSync()) dest.deleteSync();
    part.renameSync(dest.path);
    debugPrint('[offlineModel] saved ${dest.path} (${dest.lengthSync()} B)');
  }

  /// Remove all downloaded models (free space).
  Future<void> deleteAll() async {
    final Directory m = await _dir();
    if (m.existsSync()) m.deleteSync(recursive: true);
    _dirCache = null;
  }
}
