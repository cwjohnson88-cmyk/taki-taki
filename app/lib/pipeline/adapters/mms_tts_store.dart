/// Downloads + caches the on-device MMS voice models for the languages Google
/// Cloud TTS has NO voice for — Persian (fa) and Khmer (km). Each is a Meta MMS
/// VITS model (~114 MB) converted to ONNX; fetched on first use while online,
/// stored in app support storage, and reused fully offline thereafter. Consumed
/// by [SherpaMmsSynthesizer]. Too large to bundle in the app, so on-demand only.
library;

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class MmsVoicePaths {
  const MmsVoicePaths(this.model, this.tokens);
  final String model;
  final String tokens;
}

class MmsTtsStore {
  MmsTtsStore._();
  static final MmsTtsStore instance = MmsTtsStore._();

  /// The only two languages Google Cloud can't voice (see reference: TTS gaps).
  /// Persian uses the MMS "fas" model, Khmer the "khm" model.
  static const Map<String, String> _iso = <String, String>{
    'fa': 'fas',
    'km': 'khm',
  };
  static const String _base =
      'https://huggingface.co/willwade/mms-tts-multilingual-models-onnx/resolve/main';

  static bool supports(String lang) => _iso.containsKey(lang);

  Directory? _root;
  Future<Directory> _dirFor(String lang) async {
    _root ??= Directory(
        '${(await getApplicationSupportDirectory()).path}/mms_tts');
    final Directory d = Directory('${_root!.path}/$lang');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  Future<bool> isInstalled(String lang) async {
    if (!supports(lang)) return false;
    final Directory d = await _dirFor(lang);
    final File m = File('${d.path}/model.onnx');
    final File t = File('${d.path}/tokens.txt');
    return m.existsSync() && m.lengthSync() > 0 && t.existsSync();
  }

  /// Local paths for [lang], downloading the model on first use. Returns null if
  /// unsupported or the download fails (caller then stays silent / falls back).
  /// [onProgress] reports 0..1 across both files (model dominates).
  Future<MmsVoicePaths?> paths(String lang,
      {void Function(double)? onProgress}) async {
    final String? iso = _iso[lang];
    if (iso == null) return null;
    final Directory d = await _dirFor(lang);
    final File model = File('${d.path}/model.onnx');
    final File tokens = File('${d.path}/tokens.txt');
    try {
      if (!(tokens.existsSync() && tokens.lengthSync() > 0)) {
        await _download('$_base/$iso/tokens.txt', tokens, null);
      }
      if (!(model.existsSync() && model.lengthSync() > 0)) {
        await _download('$_base/$iso/model.onnx', model, onProgress);
      }
      return MmsVoicePaths(model.path, tokens.path);
    } catch (e) {
      debugPrint('[mms] download failed for $lang: $e');
      return null;
    }
  }

  Future<void> _download(
      String url, File dest, void Function(double)? onProgress) async {
    debugPrint('[mms] downloading $url');
    final http.Client client = http.Client();
    try {
      final http.Request req = http.Request('GET', Uri.parse(url))
        ..followRedirects = true;
      final http.StreamedResponse resp =
          await client.send(req).timeout(const Duration(minutes: 20));
      if (resp.statusCode != 200) {
        throw HttpException('MMS download ${resp.statusCode} for $url');
      }
      final int total = resp.contentLength ?? 0;
      int got = 0;
      final File part = File('${dest.path}.part');
      final IOSink sink = part.openWrite();
      try {
        await for (final List<int> chunk in resp.stream) {
          sink.add(chunk);
          got += chunk.length;
          if (total > 0) onProgress?.call(got / total);
        }
      } finally {
        await sink.close();
      }
      if (part.lengthSync() == 0) {
        part.deleteSync();
        throw const HttpException('Empty MMS download');
      }
      if (dest.existsSync()) dest.deleteSync();
      part.renameSync(dest.path);
      debugPrint('[mms] saved ${dest.path} (${dest.lengthSync()} B)');
    } finally {
      client.close();
    }
  }

  Future<void> deleteAll() async {
    _root ??= Directory(
        '${(await getApplicationSupportDirectory()).path}/mms_tts');
    if (_root!.existsSync()) _root!.deleteSync(recursive: true);
  }
}
