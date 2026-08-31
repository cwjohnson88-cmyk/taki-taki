/// Downloads a language's pre-rendered flashcard audio ON DEMAND, so the app
/// ships with NONE of it.
///
/// WHY: the audio for 31 languages was bundled into the APK — 84 MB compressed,
/// delivered to every device. Someone who only wanted Thai still downloaded
/// Swahili, Ukrainian and Hebrew, pushing the install to ~138 MB. Now the app
/// carries no language audio at all: you get your own language on first run, and
/// any other language when you download or buy that pack.
///
/// One ZIP per language (~3 MB) rather than ~400 individual files — 400 HTTP
/// round-trips per language would be slow and flaky on a hotel wifi.
///
/// Files land in `<appSupport>/pack_audio/<mtCode>/<hash>.mp3`, using the SAME
/// FNV-1a hash the renderer and [GoogleCloudTts] already agree on, so a
/// downloaded clip is found by exactly the lookup that used to read the bundle.
library;

import 'dart:async';
import 'dart:convert' show jsonDecode;
import 'dart:io';
import 'dart:typed_data' show BytesBuilder;

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show AssetManifest, rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../languages.dart';
import '../pipeline_events.dart' show LangCode;

/// How far along a pack download is (0..1), or a terminal state.
class PackProgress {
  const PackProgress(this.lang, this.fraction, {this.done = false, this.error});
  final String lang;
  final double fraction;
  final bool done;
  final String? error;
}

class PackAudioStore {
  PackAudioStore._();
  static final PackAudioStore instance = PackAudioStore._();

  /// Where the packs are published. One `<mtCode>.zip` per language.
  ///
  /// Hugging Face is used because the app ALREADY fetches MMS voice models from
  /// there ([MmsTtsStore]) — same pattern, no new infrastructure — and unlike
  /// Play Asset Delivery it also serves sideloaded APKs and the Windows desktop
  /// build, which have no Play services at all.
  ///
  /// A 404 here is not fatal — [ensure] catches it and the app falls back to
  /// runtime synthesis — but DO upload the packs before shipping a build with
  /// the bundled audio stripped, or first run makes a pointless failed request.
  /// Packs sit at the REPO ROOT, not in a subfolder, so publishing is a plain
  /// drag-and-drop of 35 files in the browser with no folder structure to get
  /// wrong — the nesting was the one step that silently produced 404s.
  static const String baseUrl =
      'https://huggingface.co/datasets/cwjohnson88/taki-taki-packs/resolve/main';

  /// False while [baseUrl] is still a placeholder — nothing tries to download.
  static bool get enabled => !baseUrl.contains('<account>');

  Directory? _root;
  final Map<String, Future<bool>> _inFlight = <String, Future<bool>>{};

  Future<Directory> _dirFor(String mt) async {
    _root ??= Directory(
        '${(await getApplicationSupportDirectory()).path}/pack_audio');
    final Directory d = Directory('${_root!.path}/$mt');
    if (!d.existsSync()) d.createSync(recursive: true);
    return d;
  }

  /// Download size in bytes per language, from the bundled manifest, so the UI
  /// can say "4.2 MB" before committing the user to a download. Null when the
  /// manifest is missing or the language isn't published yet.
  Future<int?> downloadBytes(LangCode lang) async {
    final Map<String, int> m = await _manifest();
    return m[languageFor(lang).mtCode];
  }

  /// True when this language's audio is compiled INTO the app (a travel/offline
  /// build that re-adds `assets/lang_packs/audio/<mt>/` to pubspec), so there is
  /// nothing to download — the clips already ship in the APK.
  ///
  /// Without this the download prompt appears for a language whose audio is
  /// already present, offering the user a 4 MB download of bytes they've got.
  /// Playback was always correct (the bundle is checked directly); only the
  /// prompt was wrong.
  Future<bool> hasBundledAudio(LangCode lang) async {
    final String mt = languageFor(lang).mtCode;
    final Set<String> bundled = await _bundledAudioLangs();
    return bundled.contains(mt);
  }

  Set<String>? _bundledAudioCache;

  Future<Set<String>> _bundledAudioLangs() async {
    if (_bundledAudioCache != null) return _bundledAudioCache!;
    try {
      final AssetManifest manifest =
          await AssetManifest.loadFromAssetBundle(rootBundle);
      const String prefix = 'assets/lang_packs/audio/';
      final Set<String> langs = <String>{};
      for (final String key in manifest.listAssets()) {
        if (key.startsWith(prefix) && key.endsWith('.mp3')) {
          // assets/lang_packs/audio/<mt>/<hash>.mp3 -> <mt>
          langs.add(key.substring(prefix.length).split('/').first);
        }
      }
      _bundledAudioCache = langs;
    } catch (_) {
      _bundledAudioCache = const <String>{};
    }
    return _bundledAudioCache!;
  }

  Map<String, int>? _manifestCache;

  Future<Map<String, int>> _manifest() async {
    if (_manifestCache != null) return _manifestCache!;
    try {
      final String raw = await rootBundle
          .loadString('assets/lang_packs/audio_manifest.json');
      final Map<String, dynamic> j = jsonDecode(raw) as Map<String, dynamic>;
      _manifestCache = <String, int>{
        for (final MapEntry<String, dynamic> e in j.entries)
          e.key: ((e.value as Map<String, dynamic>)['bytes'] as num).toInt(),
      };
    } catch (_) {
      // No manifest bundled yet — sizes are simply unknown, not fatal.
      _manifestCache = const <String, int>{};
    }
    return _manifestCache!;
  }

  /// The local file a clip WOULD live at. Callers check `existsSync()`.
  Future<File> clipFile(String mt, String hash) async =>
      File('${(await _dirFor(mt)).path}/$hash.mp3');

  /// True once this language's pack has been downloaded and unpacked.
  Future<bool> isInstalled(LangCode lang) async {
    final String mt = languageFor(lang).mtCode;
    final Directory d = await _dirFor(mt);
    // A pack is "installed" only if the marker exists — a half-extracted folder
    // with some clips in it must NOT count, or the user gets silent gaps.
    return File('${d.path}/.complete').existsSync();
  }

  /// Bytes already stored for [lang] (for a Settings "manage storage" list).
  Future<int> installedBytes(LangCode lang) async {
    final Directory d = await _dirFor(languageFor(lang).mtCode);
    if (!d.existsSync()) return 0;
    int n = 0;
    for (final FileSystemEntity e in d.listSync()) {
      if (e is File) n += e.lengthSync();
    }
    return n;
  }

  /// Download + extract [lang]'s audio. Safe to call repeatedly: an installed
  /// pack returns immediately and concurrent calls share one download.
  ///
  /// Returns false (never throws) when the pack is unavailable or the network
  /// fails — the caller keeps working, just without pre-rendered clips.
  Future<bool> ensure(LangCode lang, {void Function(PackProgress)? onProgress}) {
    final String mt = languageFor(lang).mtCode;
    return _inFlight[mt] ??=
        _ensure(lang, mt, onProgress).whenComplete(() => _inFlight.remove(mt));
  }

  Future<bool> _ensure(LangCode lang, String mt,
      void Function(PackProgress)? onProgress) async {
    if (await isInstalled(lang)) {
      onProgress?.call(PackProgress(mt, 1, done: true));
      return true;
    }
    if (!enabled) {
      debugPrint('[packs] no pack host configured — runtime synthesis only');
      return false;
    }
    final Directory d = await _dirFor(mt);
    final http.Client client = http.Client();
    try {
      final http.Request req = http.Request('GET', Uri.parse('$baseUrl/$mt.zip'))
        ..followRedirects = true;
      final http.StreamedResponse resp =
          await client.send(req).timeout(const Duration(minutes: 5));
      if (resp.statusCode != 200) {
        throw HttpException('pack ${resp.statusCode} for $mt');
      }
      final int total = resp.contentLength ?? 0;
      final BytesBuilder buf = BytesBuilder(copy: false);
      await for (final List<int> chunk in resp.stream) {
        buf.add(chunk);
        if (total > 0) {
          onProgress?.call(PackProgress(mt, buf.length / total));
        }
      }
      final Archive zip = ZipDecoder().decodeBytes(buf.takeBytes());
      for (final ArchiveFile f in zip) {
        if (!f.isFile) continue;
        // Flatten: the zip may or may not carry a top-level folder, and a
        // crafted entry must never escape the pack directory.
        final String name = f.name.split('/').last;
        if (name.isEmpty || name.startsWith('.')) continue;
        File('${d.path}/$name').writeAsBytesSync(f.content as List<int>);
      }
      // Marker LAST — a crash mid-extract leaves the pack "not installed", so
      // the next attempt redoes it rather than serving a half-empty folder.
      File('${d.path}/.complete').writeAsStringSync('1');
      debugPrint('[packs] installed $mt (${zip.length} clips)');
      onProgress?.call(PackProgress(mt, 1, done: true));
      return true;
    } catch (e) {
      debugPrint('[packs] $mt failed: $e');
      onProgress?.call(PackProgress(mt, 0, done: true, error: '$e'));
      return false;
    } finally {
      client.close();
    }
  }

  /// Delete a downloaded pack (Settings → free up space).
  Future<void> remove(LangCode lang) async {
    final Directory d = await _dirFor(languageFor(lang).mtCode);
    if (d.existsSync()) d.deleteSync(recursive: true);
  }
}
