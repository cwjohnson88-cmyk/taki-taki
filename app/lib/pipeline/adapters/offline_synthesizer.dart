/// OFFLINE TTS adapter — platform TTS via `flutter_tts`.
///
/// On-device, free, no API key. flutter_tts PLAYS the audio itself (it does not
/// hand back PCM), so this adapter emits the lifecycle [SynthEvent]s the live
/// loop needs: [SynthStarted] (TTFA) and [SynthCompleted]. All flutter_tts
/// specifics stay in this file.
///
/// PERF: handlers are wired once and the engine is warmed in prepare() so the
/// first spoken turn isn't cold.
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../../languages.dart';
import '../pipeline_events.dart';
import '../preparable.dart';
import '../synthesizer.dart';
import 'local_tts_synthesizer.dart';
import 'mms_tts_store.dart';
import 'sherpa_mms_synthesizer.dart';

class OfflineSynthesizer implements Synthesizer, Preparable {
  OfflineSynthesizer() {
    // Desktop never speaks through flutter_tts (it crashes on Windows), so don't
    // even wire it up there — the MMS engine handles offline desktop voices.
    if (_isDesktop) return;
    _tts.awaitSpeakCompletion(true);
    _tts.setStartHandler(() {
      if (_active?.isClosed == false) _active!.add(const SynthStarted());
    });
    _tts.setCompletionHandler(() {
      final out = _active;
      _active = null;
      if (out?.isClosed == false) {
        out!.add(const SynthCompleted());
        out.close();
      }
    });
    _tts.setErrorHandler((dynamic msg) {
      final out = _active;
      _active = null;
      if (out?.isClosed == false) {
        out!.addError(StateError('TTS error: $msg'));
        out.close();
      }
    });
  }

  final FlutterTts _tts = FlutterTts();
  StreamController<SynthEvent>? _active;
  List<Map<String, String>>? _voices; // cached from getVoices

  static final bool _isDesktop =
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  final LocalTtsSynthesizer _desktopEngine = LocalTtsSynthesizer();
  // On-device MMS voice for the languages Google Cloud can't speak (Persian,
  // Khmer). Created lazily on first use (its model downloads ~114 MB then).
  SherpaMmsSynthesizer? _mms;

  /// Desktop: speak via the local MMS voice engine. NEVER falls back to
  /// flutter_tts on Windows — that plugin crashes hard there (native access
  /// violation in flutter_tts_plugin.dll). If MMS is down, complete silently so
  /// the turn/broadcast keeps running instead of taking the app down.
  Stream<SynthEvent> _desktopSpeak(String text, LangCode targetLang,
      {String? voiceGender, double rate = 1.0}) async* {
    try {
      yield* _desktopEngine.speak(text, targetLang,
          voiceGender: voiceGender, rate: rate);
    } catch (e) {
      debugPrint('[TTS] desktop MMS engine unavailable (no fallback): $e');
      yield const SynthStarted();
      yield const SynthCompleted();
    }
  }

  @override
  Future<void> prepare(Iterable<LangCode> languages) async {
    // Desktop never uses flutter_tts (it crashes on Windows — see _desktopSpeak)
    // and the MMS engine is a warm HTTP server, so there's nothing to pre-warm.
    if (_isDesktop) return;
    // Fully warm the engine here (behind the "preparing" spinner) so the FIRST
    // real turn doesn't pay the platform-TTS cold start (~2s on device). Each
    // voice cold-starts independently, so warm EVERY session language (the first
    // turn often speaks the OTHER language). Do it silently at volume 0; a real
    // token is required — an empty/space utterance doesn't spin the engine up.
    try {
      await _tts.setVolume(0.0);
      for (final LangCode code in languages) {
        await _tts.setLanguage(_toLocale(code));
        await _tts.speak('a'); // awaitSpeakCompletion is on → returns when done
      }
      await _tts.setVolume(1.0);
    } catch (_) {
      // Warm-up is best-effort; restore volume regardless.
      try {
        await _tts.setVolume(1.0);
      } catch (_) {}
    }
  }

  @override
  Stream<SynthEvent> speak(String text, LangCode targetLang,
      {String? voiceGender, double rate = 1.0}) {
    // Desktop has no system voice for most languages (no Thai/Khmer/etc. on
    // Windows) — speak via the local MMS voice engine instead. If it's not
    // running, fall through to flutter_tts (English-only on Windows).
    if (_isDesktop) {
      return _desktopSpeak(text, targetLang, voiceGender: voiceGender, rate: rate);
    }
    // Persian + Khmer have no system/cloud voice on the phone → speak them with
    // the on-device MMS engine (downloads its model on first use). Everything
    // else uses the platform voice.
    if (MmsTtsStore.supports(targetLang)) {
      return (_mms ??= SherpaMmsSynthesizer())
          .speak(text, targetLang, voiceGender: voiceGender, rate: rate);
    }
    return _flutterTtsSpeak(text, targetLang, voiceGender: voiceGender, rate: rate);
  }

  Stream<SynthEvent> _flutterTtsSpeak(String text, LangCode targetLang,
      {String? voiceGender, double rate = 1.0}) {
    final StreamController<SynthEvent> out = StreamController<SynthEvent>();
    _active = out;
    () async {
      try {
        final String locale = _toLocale(targetLang);
        await _tts.setLanguage(locale);
        // flutter_tts ~0.5 is the platform-normal speed on Android; scale by rate.
        await _tts.setSpeechRate((0.5 * rate).clamp(0.1, 1.0));
        // Pick a real gender-matched OFFLINE voice if the device has one. If it
        // doesn't (many devices only have a female/network voice per language),
        // nudge the pitch so male/female at least sound distinct — mild, to avoid
        // the scratchy full pitch-shift.
        final bool gendered = await _applyVoice(locale, voiceGender);
        final double pitch = (gendered || voiceGender == null)
            ? 1.0
            : (voiceGender == 'male' ? 0.85 : 1.12);
        await _tts.setPitch(pitch);
        await _tts.speak(text);
      } catch (e) {
        if (!out.isClosed) {
          out.addError(e);
          await out.close();
        }
      }
    }();
    return out.stream;
  }

  /// Pick an OFFLINE voice for [locale] matching [voiceGender] ('male'/'female').
  /// Returns true if a real GENDER-matched voice was applied (so the caller can
  /// skip the pitch-nudge fallback). Best-effort: depends on installed voices.
  Future<bool> _applyVoice(String locale, String? voiceGender) async {
    if (voiceGender == null) return false;
    final List<Map<String, String>> voices = await _loadVoices();
    final String loc = locale.toLowerCase().replaceAll('_', '-');
    String locOf(Map<String, String> v) =>
        (v['locale'] ?? '').toLowerCase().replaceAll('_', '-');
    // Voices for this exact locale, else the same base language (es-US → es-ES).
    List<Map<String, String>> cands =
        voices.where((v) => locOf(v) == loc).toList();
    if (cands.isEmpty) {
      final String base = loc.split('-').first;
      cands = voices.where((v) => locOf(v).split('-').first == base).toList();
    }
    if (cands.isEmpty) return false;

    // Prefer ON-DEVICE voices — a "-network" voice silently falls back to the
    // default (wrong) voice when offline.
    final List<Map<String, String>> offline = cands
        .where((v) => !(v['name'] ?? '').toLowerCase().contains('-network'))
        .toList();
    final List<Map<String, String>> pool = offline.isNotEmpty ? offline : cands;

    bool isFemale(Map<String, String> v) {
      final String n = (v['name'] ?? '').toLowerCase();
      final String g = (v['gender'] ?? '').toLowerCase();
      return g == 'female' || n.contains('female') || n.contains('#f');
    }

    bool isMale(Map<String, String> v) {
      final String n = (v['name'] ?? '').toLowerCase();
      final String g = (v['gender'] ?? '').toLowerCase();
      return g == 'male' ||
          (n.contains('male') && !n.contains('female')) ||
          n.contains('#m');
    }

    final bool wantFemale = voiceGender == 'female';
    bool genderMatched = true;
    Map<String, String>? pick = pool
        .where((v) => wantFemale ? isFemale(v) : isMale(v))
        .cast<Map<String, String>?>()
        .firstWhere((_) => true, orElse: () => null);

    if (pick == null) {
      // No voice we can identify as the wanted gender → caller pitch-nudges.
      genderMatched = false;
      pick = pool.isNotEmpty ? pool.first : null;
    }
    if (pick != null) {
      try {
        await _tts.setVoice({'name': pick['name']!, 'locale': pick['locale']!});
      } catch (_) {/* keep default */}
    }
    return genderMatched;
  }

  Future<List<Map<String, String>>> _loadVoices() async {
    if (_voices != null) return _voices!;
    try {
      final dynamic raw = await _tts.getVoices;
      final List<Map<String, String>> list = (raw as List)
          .map((e) => (e as Map)
              .map((k, v) => MapEntry(k.toString(), v.toString())))
          .toList();
      _voices = list;
      debugPrint('[tts] ${list.length} voices: '
          '${list.map((v) => '${v['locale']}/${v['name']}').take(60).join(', ')}');
    } catch (e) {
      debugPrint('[tts] getVoices failed: $e');
      _voices = const [];
    }
    return _voices!;
  }

  @override
  Future<void> stop() async {
    if (_isDesktop) {
      await _desktopEngine.stop();
      // RETURN — do NOT fall through to _tts.stop(). flutter_tts is registered
      // on Windows and its native stop() is the documented access-violation path
      // (it dereferences a moved-from result pointer). The constructor already
      // skips wiring the plugin on desktop, so there is nothing here to stop
      // anyway; calling it only risks the crash this whole class routes around.
      return;
    }
    await _mms?.stop();
    _active = null;
    await _tts.stop();
  }

  /// Resolve the TTS locale from the language registry.
  String _toLocale(LangCode code) => languageFor(code).ttsLocale;
}
