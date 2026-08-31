/// Ambient / "Overhear" mode: listen continuously to speech around you (TV,
/// radio, an announcement) and translate it live — as scrolling subtitles and,
/// optionally, spoken into your earbuds.
///
/// Runs a simple, robust cycle: listen for one utterance → translate → (if
/// read-aloud) speak it → listen again. The mic is only on during the listen
/// phase, so the spoken read-out can't feed back into it. Every await is bounded
/// so a stuck engine can't freeze the loop.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../languages.dart';
import '../net/net_status.dart';
import '../phrasebook/thai_gender.dart';
import '../i18n/i18n.dart';
import '../taki.dart';
import 'taki_ui.dart';
import '../pipeline/adapters/gemini_translator.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/hybrid_translator.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/adapters/slang_gloss_translator.dart';
import '../pipeline/adapters/platform_speech_recognizer.dart';
import '../pipeline/adapters/streaming_mic_recognizer.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/speech_recognizer.dart';
import '../pipeline/synthesizer.dart';
import '../pipeline/translator.dart';
import '../saved/conversation_saver.dart';
import '../saved/saved_store.dart';

class _Line {
  _Line(this.source, this.translation);
  final String source;
  String translation;
}

class AmbientScreen extends StatefulWidget {
  const AmbientScreen({
    super.key,
    required this.prefs,
    required this.sourceLang,
    required this.targetLang,
  });

  final AppPrefs prefs;
  final String sourceLang;
  final String targetLang;

  @override
  State<AmbientScreen> createState() => _AmbientScreenState();
}

class _AmbientScreenState extends State<AmbientScreen> {
  static final Color _c = takiFn('listen').base; // blue
  // Short pause threshold → finalize on sentence-level pauses so it stays
  // responsive instead of waiting for the speaker to finish a whole paragraph.
  final SpeechRecognizer _recognizer =
      PlatformSpeechRecognizer(pauseFor: const Duration(milliseconds: 700));
  // Cloud path (when a Google key is set): real-time gRPC streaming — same engine
  // and pickup as Phone Link. Mic source is user-toggleable: phone built-in mic
  // (default — earbuds stay in loud A2DP output) OR the earbud mic (pocketable,
  // quieter SCO). No loudness gate (gateRms 0) so ambient sound is picked up fully.
  late final StreamingMicRecognizer _streamMic = StreamingMicRecognizer(
      () => widget.prefs.googleApiKey,
      allowBluetoothMic: widget.prefs.listenEarbudMic,
      // Listen is for understanding what's said — show it accurately, no masking.
      profanityFilter: false);
  late bool _earbudMic = widget.prefs.listenEarbudMic;
  StreamSubscription<SttPhrase>? _streamSub;
  bool get _useCloud => widget.prefs.googleApiKey.isNotEmpty;
  // Two layers of slang understanding for overheard STREET speech:
  //  • SlangGlossTranslator (outer) — curated lexicon: whole-utterance slang is
  //    overridden with its meaning, in-sentence slang gets a gloss. Instant,
  //    offline, no latency.
  //  • Gemini (top of the engine chain, when a key is set + online) — the LLM
  //    interprets slang/idioms we HAVEN'T curated into their real meaning instead
  //    of a literal reading. 6s cap so a slow model can't stall the subtitles;
  //    it falls back to Google → offline.
  late final Translator _translator = SlangGlossTranslator(HybridTranslator(
    GeminiTranslator(
      () => widget.prefs.geminiApiKey,
      () => genderFromString(widget.prefs.ownerGender),
      () => null, // overhearing strangers — addressee gender unknown
      timeout: const Duration(seconds: 6),
    ),
    HybridTranslator(
      GoogleCloudTranslator(() => widget.prefs.googleApiKey),
      OfflineTranslator(),
      (_) => widget.prefs.googleApiKey.isNotEmpty,
    ),
    (_) =>
        widget.prefs.geminiApiKey.isNotEmpty && NetStatus.instance.isOnline,
  ));
  late final Synthesizer _synth = HybridSynthesizer(
    // mixWithOthers: don't grab audio focus, so the read-out doesn't pause the
    // concurrent phone-mic capture.
    GoogleCloudTts(() => widget.prefs.googleApiKey,
        mixWithOthers: true, gain: () => widget.prefs.volumeBoost),
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty,
  );
  final ScrollController _scroll = ScrollController();

  late String _source = widget.sourceLang;
  late String _target = widget.targetLang; // language to translate INTO
  // Languages to listen for (auto-detect among these). Empty = Any (broad).
  late List<String> _listenLangs = widget.prefs.listenLangs;
  String _primaryLang = ''; // the language the recognition is currently tuned to
  // Locked to ONE language (a quick button) = pure single-language recognition,
  // rock-solid. null = Auto (detect among the listening set / Any).
  String? _lockedLang;
  bool _running = false;
  bool _readAloud = true;
  String _partial = '';
  final List<_Line> _lines = [];
  SavedStore? _saved;

  /// Tap a subtitle line to hear it again. The room doesn't repeat itself, so
  /// this is the only second chance at something you half-caught.
  Future<void> _replayLine(_Line l) async {
    final String text = l.translation.trim();
    if (text.isEmpty || _speaking) return; // don't cut across the live read-out
    await _synth.stop();
    _synth.speak(text, _target).listen((_) {}, onError: (Object _) {});
  }

  Future<void> _saveTranscript() async {
    if (_lines.isEmpty) return;
    _saved ??= await SavedStore.load();
    if (!mounted) return;
    final bool ok = await saveConversationWithDetails(
      context,
      _saved!,
      kind: 'Listen',
      langs: '${languageLabel(_source)} → ${languageLabel(_target)}',
      lines: _lines
          .map((l) => <String, dynamic>{
                'mine': false,
                'primary': l.translation,
                'secondary': l.source,
              })
          .toList(),
    );
    if (ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('lis_transcriptSaved'))));
    }
  }
  StreamSubscription<AsrEvent>? _sub;
  // Speaking runs concurrently with listening (full-duplex): phone mic listens,
  // earbuds speak — physically separated, so no feedback.
  final List<String> _speakQueue = [];
  bool _speaking = false;
  // While reading aloud (+ a short tail), ignore the mic so we don't pick up and
  // re-translate our own voice (echo) — especially with language auto-detect on.
  DateTime _muteUntil = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void dispose() {
    _running = false;
    _sub?.cancel();
    _recognizer.cancel();
    _streamSub?.cancel();
    _streamMic.dispose();
    _synth.stop();
    _scroll.dispose();
    super.dispose();
  }

  void _toggle() {
    if (_running) {
      setState(() => _running = false);
      _sub?.cancel();
      _recognizer.cancel();
      _streamSub?.cancel();
      _streamMic.stop();
      _synth.stop();
      _speakQueue.clear();
      _speaking = false;
      setState(() => _partial = '');
    } else {
      setState(() => _running = true);
      if (_useCloud) {
        _startStream();
      } else {
        _cycle();
      }
    }
  }

  /// Switch mic source: phone built-in mic (loud A2DP earbud output) ⇄ earbud mic
  /// (pocketable, quieter SCO). Restarts capture if running so it takes effect.
  Future<void> _toggleMicSource() async {
    final bool next = !_earbudMic;
    setState(() => _earbudMic = next);
    await widget.prefs.setListenEarbudMic(next);
    _streamMic.allowBluetoothMic = next;
    if (_running && _useCloud) {
      _streamSub?.cancel();
      await _streamMic.stop();
      if (_running) _startStream();
    }
  }

  /// Cloud path: phone built-in mic → Google streaming STT → translate + speak.
  /// The live line shows Google's in-progress interim; we commit ONE bubble per
  /// Google FINAL — each final is a complete, stable utterance. We deliberately do
  /// NOT chunk the interim ourselves: Google revises it constantly (it's not
  /// append-only), so any offset-based chunking duplicated or dropped text. Finals
  /// never overlap, so this captures the whole dialogue, in order, no loss/repeats.
  /// Up to 3 alternative languages (Google's auto-detect limit) the speech might
  /// be in — the listener's own language + the most common, minus the current one.
  /// The alternative languages Google should auto-detect among (besides the
  /// primary `_source`). When the user has chosen a listening set, it's exactly
  /// those (minus the primary) — a small, known set = far more accurate. With one
  /// chosen language this is empty → no auto-detect at all (rock-solid single
  /// language). Empty chosen set = "Any": a broad best-effort list.
  static const List<String> _kBroadOrder = <String>[
    'en', 'es', 'ru', 'th', 'zh', 'ja', 'ar', 'hi', 'fr', 'pt', 'de', 'ko'
  ];

  /// When recognition is stuck (garbled reads that keep coming back as the tuned
  /// language), rotate the primary to the next candidate so the next read isn't
  /// biased toward the stuck language.
  String _nextPrimary() {
    final List<String> set = _listenLangs.isNotEmpty ? _listenLangs : _kBroadOrder;
    if (set.isEmpty) return _primaryLang;
    final int i = set.indexWhere(
        (String c) => languageFor(c).mtCode == languageFor(_primaryLang).mtCode);
    return set[(i + 1) % set.length];
  }

  List<String> _autoCandidates() {
    if (_lockedLang != null) return const <String>[]; // locked = no auto-detect
    final List<String> pool = _listenLangs.isNotEmpty ? _listenLangs : _kBroadOrder;
    final Set<String> seen = <String>{languageFor(_source).mtCode};
    final List<String> out = <String>[];
    final List<String> ordered =
        _listenLangs.isNotEmpty ? pool : <String>[_target, ...pool];
    for (final String code in ordered) {
      final String mt = languageFor(code).mtCode;
      if (seen.contains(mt)) continue;
      seen.add(mt);
      out.add(languageFor(code).sttLocale.replaceAll('_', '-'));
      if (out.length >= 3) break;
    }
    return out;
  }

  void _startStream() {
    // Keep the primary inside the chosen listening set (so detection is among
    // exactly the languages the user expects).
    if (_listenLangs.isNotEmpty && !_listenLangs.contains(_source)) {
      _source = _listenLangs.first;
    }
    _primaryLang = _source; // the language this recognition is tuned to
    // Auto-detect the spoken language among the candidates; if Google hears a
    // different one, the "Hearing" label switches to it automatically.
    _streamMic.autoLanguages = _autoCandidates();
    _streamSub = _streamMic.start(_source).listen(
      (SttPhrase p) {
        if (!_running) return;
        // Drop anything heard while we're reading aloud (+ tail) — that's our own
        // voice echoing back, not new speech.
        if (_speaking || DateTime.now().isBefore(_muteUntil)) return;
        if (p.isFinal) {
          if (mounted) setState(() => _partial = '');
          final String? detected =
              p.languageCode.isEmpty ? null : appCodeForStt(p.languageCode);
          if (detected != null && detected != _source && mounted) {
            setState(() => _source = detected); // _handle uses _source below
          }
          final String t = p.text.trim();
          if (t.isNotEmpty) unawaited(_handle(t));
          // Google locks each recognition session to its first language. Re-detect
          // ONLY when the heard language differs from what the stream is tuned to
          // (a real switch) — not every utterance, so a steady speaker doesn't
          // churn/lag/accumulate. On a CONFIDENT switch, settle the primary onto
          // the new language (so sustained speech in it then runs restart-free);
          // on a low-confidence one, re-detect but keep the primary (don't chase a
          // mis-label). Single-language sets have no alternatives → never restart.
          // A switched language often comes back MISLABELED as the tuned one, so
          // the detected language alone can't reveal a switch (it sticks). Two
          // triggers, both leaving a steady CONFIDENT speaker untouched:
          //  • different language detected -> switch the primary to it.
          //  • garbled read (low confidence) even if labeled the same language ->
          //    likely a mis-heard switch -> ROTATE the primary to another
          //    candidate so the next read isn't biased toward the stuck language.
          if (_running && _streamMic.autoLanguages.isNotEmpty) {
            final bool langChanged = detected != null &&
                languageFor(detected).mtCode !=
                    languageFor(_primaryLang).mtCode;
            final bool garbled = p.confidence > 0 && p.confidence < 0.6;
            if (langChanged) {
              _primaryLang = detected;
              _streamMic.autoLanguages = _autoCandidates();
              _streamMic.restartRecognition(lang: detected);
            } else if (garbled) {
              _primaryLang = _nextPrimary();
              _streamMic.autoLanguages = _autoCandidates();
              _streamMic.restartRecognition(lang: _primaryLang);
            }
          }
        } else if (mounted) {
          setState(() => _partial = p.text);
        }
      },
      onError: (Object e) => debugPrint('[ambient] stream error: $e'),
    );
  }

  /// Continuous: keep listening utterance after utterance; translate + speak
  /// happen concurrently (fire-and-forget) so the mic never stops.
  Future<void> _cycle() async {
    while (_running) {
      // Don't listen while reading aloud (+ tail) — avoids hearing our own voice.
      if (_speaking || DateTime.now().isBefore(_muteUntil)) {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        continue;
      }
      final String heard = await _listenOnce();
      if (!_running) break;
      final String t = heard.trim();
      if (t.isNotEmpty) {
        unawaited(_handle(t)); // don't block listening on translate/speak
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
  }

  /// One utterance; resolves with the final transcript (or '' on pause/error).
  Future<String> _listenOnce() async {
    final Completer<String> c = Completer<String>();
    String result = '';
    if (mounted) setState(() => _partial = '');
    try {
      _sub = _recognizer.start(_source).listen(
        (AsrEvent e) {
          switch (e) {
            case AsrPartial(:final text):
              if (mounted) setState(() => _partial = text);
            case AsrFinal(:final text):
              result = text;
          }
        },
        onError: (Object e) {
          debugPrint('[ambient] recognizer error: $e');
          if (!c.isCompleted) c.complete(result);
        },
        onDone: () {
          if (!c.isCompleted) c.complete(result);
        },
      );
    } catch (e) {
      debugPrint('[ambient] start failed: $e');
      if (!c.isCompleted) c.complete('');
    }
    final String out = await c.future
        .timeout(const Duration(seconds: 30), onTimeout: () => result);
    await _sub?.cancel();
    _sub = null;
    debugPrint('[ambient] heard ${out.length} chars');
    return out;
  }

  Future<void> _handle(String text) async {
    final Stopwatch sw = Stopwatch()..start();
    final _Line line = _Line(text, '…');
    // Listen is the app's longest-running mode (it loops while _running), so an
    // uncapped list grew for the whole session — a lecture or a long dinner
    // could OOM a low-RAM phone. Same 200-line cap Interpreter already uses.
    if (mounted) {
      setState(() {
        _lines.add(line);
        if (_lines.length > 200) _lines.removeAt(0);
      });
    }
    _autoScroll();
    String translation = '';
    try {
      await for (final MtEvent e
          in _translator.translate(text, _source, _target)) {
        if (e is MtFinal) {
          translation = e.text;
          if (mounted) setState(() => line.translation = e.text);
          _autoScroll();
        }
      }
    } catch (e) {
      debugPrint('[ambient] translate failed: $e');
      if (mounted) setState(() => line.translation = '(translation failed)');
      return;
    }
    debugPrint('[ambient] tr ${sw.elapsedMilliseconds}ms "$text" -> "$translation"');
    if (_readAloud && translation.isNotEmpty && _running) {
      // Keep it LIVE: if the read-out is falling behind, drop the oldest backlog
      // so we stay current with the source instead of lagging minutes behind.
      while (_speakQueue.length >= 3) {
        _speakQueue.removeAt(0);
      }
      _speakQueue.add(translation);
      unawaited(_drainSpeak());
    }
  }

  /// Speak queued translations one at a time (so they don't overlap each other),
  /// concurrently with ongoing listening.
  Future<void> _drainSpeak() async {
    if (_speaking) return;
    _speaking = true;
    _streamMic.muted = true; // feed the recognizer silence while we talk
    while (_speakQueue.isNotEmpty && _running) {
      await _speak(_speakQueue.removeAt(0));
    }
    _speaking = false;
    // Keep ignoring the mic briefly so the speaker's tail / recognizer lag doesn't
    // sneak the read-out back in, then resume real audio.
    _muteUntil = DateTime.now().add(const Duration(milliseconds: 900));
    Future<void>.delayed(const Duration(milliseconds: 900), () {
      if (!_speaking) _streamMic.muted = false;
    });
  }

  Future<void> _speak(String text) async {
    final Stopwatch sw = Stopwatch()..start();
    final Completer<void> done = Completer<void>();
    final StreamSubscription<SynthEvent> s =
        _synth
            .speak(text, _target, voiceGender: widget.prefs.ownerGender)
            .listen(
      (SynthEvent e) {
        if (e is SynthStarted) debugPrint('[ambient] TTS first-audio ${sw.elapsedMilliseconds}ms');
        if (e is SynthCompleted && !done.isCompleted) done.complete();
      },
      onError: (_) {
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
    );
    // Hard cap so a stuck player can never freeze the loop.
    await done.future
        .timeout(const Duration(seconds: 25), onTimeout: () {});
    await s.cancel();
  }

  void _autoScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  /// Quick buttons: lock to ONE language (rock-solid single-language recognition)
  /// or null for Auto (detect among the set). Restarts capture if running.
  Future<void> _setLocked(String? code) async {
    if (_lockedLang == code) return;
    final bool wasRunning = _running;
    if (wasRunning) {
      _running = false;
      _streamSub?.cancel();
      await _streamMic.stop();
      await _recognizer.cancel();
    }
    setState(() {
      _lockedLang = code;
      if (code != null) {
        _source = code;
        if (_target == code) _target = widget.targetLang; // keep distinct
      }
    });
    if (wasRunning) {
      setState(() => _running = true);
      if (_useCloud) {
        _startStream();
      } else {
        _cycle();
      }
    }
  }

  /// Languages shown as quick buttons: the chosen listening set, or the home pair
  /// if none chosen yet.
  List<String> _chipLangs() {
    if (_listenLangs.isNotEmpty) return _listenLangs;
    final List<String> pair = <String>[widget.targetLang, widget.sourceLang];
    return pair.toSet().toList();
  }

  Widget _langChip(String label, bool active, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 8, top: 7, bottom: 7),
      child: Material(
        color: active ? _c : T.surface,
        borderRadius: BorderRadius.circular(T.rPill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(T.rPill),
              border: active ? null : Border.all(color: _c, width: 1.5),
            ),
            child: Text(label,
                style: TextStyle(
                    color: active ? Colors.white : T.fg(_c),
                    fontSize: 16,
                    fontWeight: FontWeight.w800)),
          ),
        ),
      ),
    );
  }

  /// Choose which languages to listen for (auto-detect among just these — much
  /// more accurate than guessing among many). Empty = Any language.
  Future<void> _pickListenLangs() async {
    final List<String>? picked = await takiMultiLanguageSheet(context,
        selected: _listenLangs, accent: _c, title: tr('lis_languagesToListenFor'));
    if (picked == null) return;
    await widget.prefs.setListenLangs(picked);
    final bool wasRunning = _running;
    if (wasRunning) {
      _running = false;
      _streamSub?.cancel();
      await _streamMic.stop();
      await _recognizer.cancel();
    }
    setState(() {
      _listenLangs = picked;
      // If the locked language was removed, drop the lock (back to Auto).
      if (_lockedLang != null && !picked.contains(_lockedLang)) {
        _lockedLang = null;
      }
      // Point the source at the first chosen language so the primary is in-set.
      if (picked.isNotEmpty && !picked.contains(_source)) _source = picked.first;
      if (_target == _source) _target = widget.targetLang; // keep distinct
    });
    if (wasRunning) {
      setState(() => _running = true);
      if (_useCloud) {
        _startStream();
      } else {
        _cycle();
      }
    }
  }

  /// Pick the language to translate INTO (the displayed/spoken side). No capture
  /// restart needed — only the translator/voice target changes.
  Future<void> _pickTarget() async {
    final String? picked = await takiLanguageSheet(context,
        current: _target, accent: _c, title: tr('lis_translateInto'));
    if (picked == null || picked == _target) return;
    setState(() {
      _target = picked;
      if (_source == picked) _source = widget.sourceLang; // keep distinct
    });
  }

  /// Swap "Hearing" and "Into" (the arrow between them). The source language
  /// drives recognition, so restart the capture if it's running.
  Future<void> _swapLangs() async {
    final bool wasRunning = _running;
    if (wasRunning) {
      _running = false;
      _streamSub?.cancel();
      await _streamMic.stop();
      await _recognizer.cancel();
    }
    setState(() {
      final String tmp = _source;
      _source = _target;
      _target = tmp;
    });
    if (wasRunning) {
      setState(() => _running = true);
      if (_useCloud) {
        _startStream();
      } else {
        _cycle();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final Color on = T.on(_c);
    return TakiFrame(
      color: _c,
      title: tr('fn_listen'),
      trailing: InkWell(
        onTap: () {
          setState(() => _readAloud = !_readAloud);
          if (!_readAloud) _synth.stop();
        },
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(
              _readAloud ? Icons.headset_mic_rounded : Icons.subtitles_rounded,
              color: on,
              size: 30),
        ),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
            child: Container(
              decoration: BoxDecoration(
                color: T.surface,
                borderRadius: BorderRadius.circular(T.rCard),
                border: Border.all(color: _c, width: 1.5),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: _pickListenLangs,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Column(
                          children: [
                            // One specific language selected = the big label
                            // below already says it — no "(any)"/count hint.
                            if (_listenLangs.length != 1) ...[
                              Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.auto_awesome, color: T.fg(_c), size: 11),
                                  const SizedBox(width: 3),
                                  Text(
                                      _listenLangs.isEmpty
                                          ? tr('lis_hearingAny')
                                          : trv('lis_hearingN',
                                              {'n': '${_listenLangs.length}'}),
                                      style: TextStyle(
                                          color: T.subtext, fontSize: 12)),
                                ],
                              ),
                              const SizedBox(height: 2),
                            ],
                            Text(languageLabel(_source),
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    fontFamily: 'Sora',
                                    color: T.text,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: _swapLangs,
                    borderRadius: BorderRadius.circular(20),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(Icons.swap_horiz_rounded, color: T.fg(_c), size: 26),
                    ),
                  ),
                  Expanded(
                    child: InkWell(
                      onTap: _pickTarget,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Column(
                          children: [
                            Text(tr('lis_into'),
                                style:
                                    TextStyle(color: T.subtext, fontSize: 12)),
                            const SizedBox(height: 2),
                            Text(languageLabel(_target),
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontFamily: 'Sora',
                                    color: T.text,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Not a height-boxed ListView: a fixed cross-axis would force-clip
          // descenders in translated language names once their line box is
          // taller than the box (varies by language/font) — size to content.
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                _langChip(tr('lis_auto'), _lockedLang == null, () => _setLocked(null)),
                for (final String code in _chipLangs())
                  _langChip(languageLabel(code), _lockedLang == code,
                      () => _setLocked(code)),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Material(
                    color: T.surface,
                    borderRadius: BorderRadius.circular(T.rPill),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: _pickListenLangs,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(T.rPill),
                          border: Border.all(color: _c, width: 1.5),
                        ),
                        child: Icon(Icons.edit_rounded, color: T.fg(_c), size: 20),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 2),
              child: Material(
                color: T.surface,
                borderRadius: BorderRadius.circular(T.rPill),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _toggleMicSource,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(T.rPill),
                      border: Border.all(color: _c, width: 1.5),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                            _earbudMic
                                ? Icons.headset_mic_rounded
                                : Icons.smartphone_rounded,
                            color: T.fg(_c),
                            size: 24),
                        const SizedBox(width: 9),
                        Text(_earbudMic ? tr('lis_earbudMic') : tr('lis_phoneMic'),
                            style: TextStyle(
                                color: T.fg(_c),
                                fontSize: 17,
                                fontWeight: FontWeight.w800)),
                        const SizedBox(width: 9),
                        Icon(Icons.swap_horiz_rounded,
                            color: T.subtext, size: 22),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          SizedBox(
            height: 34,
            child: Center(
              child: _running ? const RecordingPill() : const SizedBox.shrink(),
            ),
          ),
          if (_lines.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
                child: TextButton.icon(
                  onPressed: _saveTranscript,
                  icon: Icon(Icons.bookmark_add_outlined, color: T.fg(_c), size: 24),
                  label: Text(tr('lis_saveTranscript'),
                      style: TextStyle(
                          color: T.fg(_c),
                          fontSize: 16,
                          fontWeight: FontWeight.w700)),
                ),
              ),
            ),
          if (_partial.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  Icon(Icons.mic_rounded, color: T.fg(_c), size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(_partial,
                        style: TextStyle(
                            color: T.subtext,
                            fontStyle: FontStyle.italic,
                            fontSize: 14)),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _lines.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        _running
                            ? tr('lis_listeningPoint')
                            : tr('lis_tapStartPoint'),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: T.subtext, fontSize: 15),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
                    itemCount: _lines.length,
                    itemBuilder: (_, i) {
                      final _Line l = _lines[i];
                      // Latest line = tinted blue; older = surface.
                      final bool latest = i == _lines.length - 1;
                      return GestureDetector(
                        // Tap a subtitle to hear it again — the room won't
                        // repeat itself, so this is the only second chance.
                        onTap: () => _replayLine(l),
                        child: Container(
                        margin: const EdgeInsets.only(bottom: 9),
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color:
                              latest ? _c.withValues(alpha: 0.10) : T.surface,
                          borderRadius: BorderRadius.circular(T.rCard),
                          border: Border.all(color: _c, width: 1.5),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(l.translation,
                                style: TextStyle(
                                    color: T.text,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w700)),
                            if (l.source.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(l.source,
                                  style: TextStyle(
                                      fontSize: 15, color: T.subtext)),
                            ],
                          ],
                        ),
                      ),
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
            child: TakiButton(
              color: _running ? T.recDot : _c,
              icon: _running ? Icons.stop_rounded : Icons.hearing_rounded,
              label: _running ? tr('stop') : tr('start'),
              onTap: _toggle,
            ),
          ),
        ],
      ),
    );
  }
}
