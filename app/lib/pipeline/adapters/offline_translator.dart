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

import 'package:google_mlkit_translation/google_mlkit_translation.dart';

import '../../languages.dart';
import '../pipeline_events.dart';
import '../preparable.dart';
import '../translator.dart';

class OfflineTranslator implements Translator, Preparable {
  final OnDeviceTranslatorModelManager _models =
      OnDeviceTranslatorModelManager();

  /// Cache of live translators keyed by "src>tgt" so the model isn't reloaded
  /// each turn.
  final Map<String, OnDeviceTranslator> _cache = {};

  @override
  Stream<MtEvent> translate(
      String text, LangCode sourceLang, LangCode targetLang) async* {
    final OnDeviceTranslator translator =
        await _translatorFor(sourceLang, targetLang);
    // v1 translates the final ASR text. The stream return type leaves room for
    // prefix-translation (MtPartial) later without changing call sites.
    final String out = await translator.translateText(text);
    yield MtFinal(out);
  }

  /// Pre-download models AND warm both directions so the first turn is fast.
  @override
  Future<void> prepare(Iterable<LangCode> languages) async {
    final List<LangCode> langs = languages.toList();
    for (final LangCode code in langs) {
      await _ensureModel(_resolve(code));
    }
    // Warm a translator (and run one tiny translation) for each ordered pair.
    for (final LangCode a in langs) {
      for (final LangCode b in langs) {
        if (a == b) continue;
        final OnDeviceTranslator t = await _translatorFor(a, b);
        await t.translateText('hi'); // forces the model into memory now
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

    await _ensureModel(src);
    await _ensureModel(tgt);
    final OnDeviceTranslator t =
        OnDeviceTranslator(sourceLanguage: src, targetLanguage: tgt);
    _cache[key] = t;
    return t;
  }

  Future<void> _ensureModel(TranslateLanguage lang) async {
    if (!await _models.isModelDownloaded(lang.bcpCode)) {
      await _models.downloadModel(lang.bcpCode);
    }
  }

  /// Map our [LangCode] to ML Kit's enum: registry → MT base code → enum.
  /// Regional variants (e.g. es-MX) resolve through their shared mtCode (es).
  TranslateLanguage _resolve(LangCode code) {
    final String mt = languageFor(code).mtCode;
    for (final TranslateLanguage l in TranslateLanguage.values) {
      if (l.bcpCode == mt) return l;
    }
    throw ArgumentError('Unsupported offline MT language: $code (mt=$mt)');
  }
}
