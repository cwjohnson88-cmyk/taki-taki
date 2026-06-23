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

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../../languages.dart';
import '../pipeline_events.dart';
import '../preparable.dart';
import '../synthesizer.dart';

class OfflineSynthesizer implements Synthesizer, Preparable {
  OfflineSynthesizer() {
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

  @override
  Future<void> prepare(Iterable<LangCode> languages) async {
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
    final StreamController<SynthEvent> out = StreamController<SynthEvent>();
    _active = out;
    () async {
      try {
        final String locale = _toLocale(targetLang);
        await _tts.setLanguage(locale);
        // flutter_tts ~0.5 is the platform-normal speed on Android; scale by rate.
        await _tts.setSpeechRate((0.5 * rate).clamp(0.1, 1.0));
        // Pick a real gender-matched voice when the device HAS one (natural).
        // We do NOT pitch-shift a single voice to fake gender — it sounds
        // scratchy/unnatural. Real gendered voices need installed voice data or
        // cloud TTS.
        await _tts.setPitch(1.0);
        await _applyVoice(locale, voiceGender);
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

  /// Pick a voice for [locale] matching [voiceGender] ('male'/'female') so the
  /// listener hears the right-sounding voice. Best-effort: depends on the
  /// device's installed voices; falls back to the default when it can't tell.
  Future<void> _applyVoice(String locale, String? voiceGender) async {
    if (voiceGender == null) return;
    final List<Map<String, String>> voices = await _loadVoices();
    final String loc = locale.toLowerCase().replaceAll('_', '-');
    final List<Map<String, String>> local = voices
        .where((v) =>
            (v['locale'] ?? '').toLowerCase().replaceAll('_', '-') == loc)
        .toList();
    if (local.isEmpty) return;

    bool isFemale(Map<String, String> v) {
      final String n = (v['name'] ?? '').toLowerCase();
      final String g = (v['gender'] ?? '').toLowerCase();
      return g == 'female' || n.contains('female') || n.contains('#f');
    }

    bool isMale(Map<String, String> v) {
      final String n = (v['name'] ?? '').toLowerCase();
      final String g = (v['gender'] ?? '').toLowerCase();
      return g == 'male' || (n.contains('male') && !n.contains('female')) ||
          n.contains('#m');
    }

    final bool wantFemale = voiceGender == 'female';
    Map<String, String>? pick = local
        .where((v) => wantFemale ? isFemale(v) : isMale(v))
        .cast<Map<String, String>?>()
        .firstWhere((_) => true, orElse: () => null);

    // Fallback: no explicit gender in names but multiple voices — pick a stable
    // distinct one per gender (last vs first) so at least the two differ.
    if (pick == null && local.length > 1) {
      pick = wantFemale ? local.last : local.first;
    }
    if (pick != null) {
      try {
        await _tts.setVoice({'name': pick['name']!, 'locale': pick['locale']!});
      } catch (_) {/* keep default */}
    }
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
    _active = null;
    await _tts.stop();
  }

  /// Resolve the TTS locale from the language registry.
  String _toLocale(LangCode code) => languageFor(code).ttsLocale;
}
