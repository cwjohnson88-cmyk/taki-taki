/// OFFLINE MT adapter — Google ML Kit on-device translation.
///
/// On-device, free, no API key. Per-language models download once (needs
/// connectivity that one time) then run fully offline — this is the Free/Tourist
/// tier engine (tier spec §2/§3). All ML Kit types stay inside this file.
///
/// PERF: translators are cached per direction and reused across turns (creating
/// one per turn reloaded the model into memory every time). prepare() also warms
/// both directions so the first real turn is hot.
///
/// NOTE: ML Kit is Android/iOS only — this adapter will not run on Windows/Linux
/// desktop. Test the offline MT path on Android.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:google_mlkit_translation/google_mlkit_translation.dart';

import '../../languages.dart';
import '../pipeline_events.dart';
import '../preparable.dart';
import '../translator.dart';
import 'madlad_translator.dart';

/// Thrown when a language has NO on-device ML Kit model, so the offline path
/// simply cannot serve it (Khmer, Punjabi and Cantonese today). Cloud MT still
/// covers these — this means "needs a connection", not "unsupported by the app".
/// Typed so callers can show that instead of a raw ArgumentError.
class OfflineMtUnsupported implements Exception {
  const OfflineMtUnsupported(this.code);

  /// The app language code (not the ML Kit code) so the UI can name it.
  final String code;

  @override
  String toString() => 'No on-device translation model for "$code"';
}

class OfflineTranslator implements Translator, Preparable {
  /// Desktop has no ML Kit — offline translation is the local MADLAD engine
  /// instead. Routing here keeps every call site (all the Hybrid stacks)
  /// untouched; each vendor still lives in its own adapter file.
  static final bool _isDesktop =
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  final MadladTranslator _desktopEngine = MadladTranslator();

  final OnDeviceTranslatorModelManager _models =
      OnDeviceTranslatorModelManager();

  /// Cache of live translators keyed by "src>tgt" so the model isn't reloaded
  /// each turn.
  final Map<String, OnDeviceTranslator> _cache = {};

  @override
  Stream<MtEvent> translate(
      String text, LangCode sourceLang, LangCode targetLang) async* {
    if (_isDesktop) {
      yield* _desktopEngine.translate(text, sourceLang, targetLang);
      return;
    }
    final OnDeviceTranslator translator =
        await _translatorFor(sourceLang, targetLang);
    // v1 translates the final ASR text. The stream return type leaves room for
    // prefix-translation (MtPartial) later without changing call sites.
    final String out = await translator.translateText(text);
    yield MtFinal(out);
  }

  /// Warm already-downloaded models; kick off missing downloads in the BACKGROUND.
  /// Never blocks on a download — offline that would hang the whole screen on
  /// "Preparing offline languages…". A model that isn't present just isn't warmed;
  /// it downloads next time there's a connection.
  @override
  Future<void> prepare(Iterable<LangCode> languages) async {
    if (_isDesktop) return; // the local engine keeps its model resident
    final List<LangCode> langs = languages.toList();
    final List<LangCode> ready = <LangCode>[];
    for (final LangCode code in langs) {
      final TranslateLanguage lang = _resolve(code);
      if (await _models.isModelDownloaded(lang.bcpCode)) {
        ready.add(code);
      } else {
        unawaited(_ensureModel(lang)); // background; offline it simply won't arrive
      }
    }
    // Warm only pairs whose BOTH models are already on the device.
    for (final LangCode a in ready) {
      for (final LangCode b in ready) {
        if (a == b) continue;
        try {
          final OnDeviceTranslator t = await _translatorFor(a, b);
          await t.translateText('hi');
        } catch (_) {}
      }
    }
  }

  Future<void> dispose() async {
    for (final OnDeviceTranslator t in _cache.values) {
      await t.close();
    }
    _cache.clear();
  }

  Future<OnDeviceTranslator> _translatorFor(
      LangCode sourceLang, LangCode targetLang) async {
    final TranslateLanguage src = _resolve(sourceLang);
    final TranslateLanguage tgt = _resolve(targetLang);
    // Key by the resolved MT codes so regional variants (es / es-MX → es) share
    // a single translator instead of loading the same model twice.
    final String key = '${src.bcpCode}>${tgt.bcpCode}';
    final OnDeviceTranslator? existing = _cache[key];
    if (existing != null) return existing;

    // Live turns must not hang on a download. If either model is missing, kick a
    // background download for next time and fail fast now (the caller surfaces a
    // clean "translation unavailable" instead of freezing).
    final bool srcReady = await _models.isModelDownloaded(src.bcpCode);
    final bool tgtReady = await _models.isModelDownloaded(tgt.bcpCode);
    if (!srcReady) unawaited(_ensureModel(src));
    if (!tgtReady) unawaited(_ensureModel(tgt));
    if (!srcReady || !tgtReady) {
      throw StateError(
          'Offline model not downloaded for $key — needs a one-time download while online.');
    }

    final OnDeviceTranslator t =
        OnDeviceTranslator(sourceLanguage: src, targetLanguage: tgt);
    _cache[key] = t;
    return t;
  }

  /// Best-effort model download — bounded so it can never hang the app offline.
  Future<void> _ensureModel(TranslateLanguage lang) async {
    try {
      if (await _models.isModelDownloaded(lang.bcpCode)) return;
      await _models
          .downloadModel(lang.bcpCode, isWifiRequired: false)
          .timeout(const Duration(seconds: 30));
    } catch (_) {/* offline / unavailable — translation falls back per-turn */}
  }

  /// Map our [LangCode] to ML Kit's enum: registry → MT base code → enum.
  /// Regional variants (e.g. es-MX) resolve through their shared mtCode (es).
  TranslateLanguage _resolve(LangCode code) {
    final TranslateLanguage? l = _mlKitFor(code);
    if (l == null) throw OfflineMtUnsupported(code);
    return l;
  }

  /// ML Kit's enum for [code], or null when it has no on-device model.
  static TranslateLanguage? _mlKitFor(LangCode code) {
    final String mt = languageFor(code).mtCode;
    for (final TranslateLanguage l in TranslateLanguage.values) {
      if (l.bcpCode == mt) return l;
    }
    return null;
  }

  /// Whether ML Kit ships an on-device model for [code]. Pure lookup, no
  /// platform check — false for Khmer/Punjabi/Cantonese. Prefer
  /// [supportsOffline] at call sites; this exists so the mapping itself stays
  /// testable on a desktop test host (where [supportsOffline] is always true).
  static bool hasOnDeviceModel(LangCode code) => _mlKitFor(code) != null;

  /// Whether this language can be translated WITHOUT a connection ON THIS
  /// PLATFORM. The UI uses it to say "needs internet" up front instead of
  /// failing mid-conversation. Desktop runs MADLAD rather than ML Kit, and that
  /// covers every language we ship.
  static bool supportsOffline(LangCode code) =>
      _isDesktop || hasOnDeviceModel(code);
}
