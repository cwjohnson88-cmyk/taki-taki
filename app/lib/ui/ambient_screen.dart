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
import '../brand.dart';
import '../languages.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/hybrid_translator.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/adapters/platform_speech_recognizer.dart';
import '../pipeline/adapters/streaming_mic_recognizer.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/speech_recognizer.dart';
import '../pipeline/synthesizer.dart';
import '../pipeline/translator.dart';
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
      allowBluetoothMic: widget.prefs.listenEarbudMic);
  late bool _earbudMic = widget.prefs.listenEarbudMic;
  StreamSubscription<SttPhrase>? _streamSub;
  bool get _useCloud => widget.prefs.googleApiKey.isNotEmpty;
  // Incremental read-out from streaming interims: Google holds the running
  // transcript as "interim" and only finalizes lazily, so we commit the unspoken
  // tail ourselves when the speaker pauses (~0.9s stable) or every ~3.5s on a
  // run-on. Keeps streaming accuracy + responsive output.
  int _spokenLen = 0; // chars of the current utterance already committed (monotonic)
  String _lastInterim = ''; // newest interim hypothesis
  DateTime _interimAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _ticker;
  late final Translator _translator = HybridTranslator(
    GoogleCloudTranslator(() => widget.prefs.googleApiKey),
    OfflineTranslator(),
    (_) => widget.prefs.googleApiKey.isNotEmpty,
  );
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
  bool _running = false;
  bool _readAloud = true;
  String _partial = '';
  final List<_Line> _lines = [];
  SavedStore? _saved;

  Future<void> _saveTranscript() async {
    if (_lines.isEmpty) return;
    _saved ??= await SavedStore.load();
    await _saved!.addConversation(<String, dynamic>{
      'title': 'Listen · ${languageName(_source)}',
      'at': DateTime.now().millisecondsSinceEpoch,
      'lines': _lines
          .map((l) => <String, dynamic>{
                'mine': false,
                'primary': l.translation,
                'secondary': l.source,
              })
          .toList(),
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Transcript saved')));
  }
  StreamSubscription<AsrEvent>? _sub;
  // Speaking runs concurrently with listening (full-duplex): phone mic listens,
  // earbuds speak — physically separated, so no feedback.
  final List<String> _speakQueue = [];
  bool _speaking = false;

  @override
  void dispose() {
    _running = false;
    _sub?.cancel();
    _recognizer.cancel();
    _streamSub?.cancel();
    _streamMic.dispose();
    _ticker?.cancel();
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
      _ticker?.cancel();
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
  /// Interim hypotheses show live; we commit the unspoken tail on a pause / run-on
  /// timer (see [_tick]) plus Google's own finals. Continuous and separate from
  /// the earbud output, so it hears the source while talking to you.
  void _startStream() {
    _spokenLen = 0;
    _lastInterim = '';
    _interimAt = DateTime.now();
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(milliseconds: 400), (_) => _tick());
    _streamSub = _streamMic.start(_source).listen(
      (SttPhrase p) {
        if (!_running) return;
        if (p.isFinal) {
          _commitFinal(p.text);
        } else {
          final String t = p.text.trim();
          if (t != _lastInterim) {
            // New utterance? If our committed position is past where the new
            // interim diverges from the previous one, the recognizer reset to a
            // fresh utterance — start over so we capture it from the BEGINNING
            // instead of skipping it (which dropped whole lines).
            if (_spokenLen > _commonPrefixLen(t, _lastInterim)) _spokenLen = 0;
            _lastInterim = t;
            _interimAt = DateTime.now();
          }
          // Show only what's NOT yet in a bubble, so committed words visibly move
          // into bubbles and the live tail never looks like it "disappeared".
          if (mounted) {
            setState(() =>
                _partial = t.length > _spokenLen ? t.substring(_spokenLen) : '');
          }
        }
      },
      onError: (Object e) => debugPrint('[ambient] stream error: $e'),
    );
  }

  // Run-on flush: once the uncommitted tail passes this many chars while the
  // speaker is STILL going, commit a settled chunk instead of waiting for a pause
  // — so a long monologue is captured in flowing pieces and nothing is lost.
  static const int _runOnChars = 160;
  // Leave the newest chars uncommitted on a run-on flush — they may still be
  // revised by the recognizer.
  static const int _tailGuard = 15;

  /// Last natural cut in t(from..limit]: just after a sentence end, else after a
  /// space; -1 if none (space-less scripts → caller raw-cuts).
  int _lastBoundary(String t, int from, int limit) {
    const String enders = '.!?。！？…';
    for (int i = limit - 1; i > from; i--) {
      if (enders.contains(t[i])) return i + 1;
    }
    final int sp = t.lastIndexOf(' ', limit - 1);
    return sp > from ? sp + 1 : -1;
  }

  /// Leading characters two strings share — tells a continued utterance (long
  /// shared prefix) from a fresh one (short/zero) when the interim changes.
  int _commonPrefixLen(String a, String b) {
    final int n = a.length < b.length ? a.length : b.length;
    int i = 0;
    while (i < n && a.codeUnitAt(i) == b.codeUnitAt(i)) {
      i++;
    }
    return i;
  }

  bool _isThaiCombining(int cu) =>
      cu == 0x0E31 ||
      (cu >= 0x0E34 && cu <= 0x0E3A) ||
      (cu >= 0x0E47 && cu <= 0x0E4E);

  /// Commit logic. On a PAUSE (~0.9s stable) → commit the rest of the utterance as
  /// one clean bubble. During a long RUN-ON (still talking, lots of new text) →
  /// flush a settled chunk at a natural boundary so it keeps up and loses nothing.
  /// [_spokenLen] only grows, marking exactly where we left off.
  void _tick() {
    if (!_running) return;
    final String t = _lastInterim;
    if (t.isEmpty) return;
    if (_spokenLen > t.length) _spokenLen = t.length; // interim shrank; align
    if (t.length <= _spokenLen) return;
    final int stableMs = DateTime.now().difference(_interimAt).inMilliseconds;
    final int pending = t.length - _spokenLen;

    int end;
    if (stableMs >= 900) {
      end = t.length; // paused → end of an utterance, commit the rest
    } else if (pending >= _runOnChars) {
      // Still talking, but a lot has piled up — flush a settled chunk now.
      final int limit = t.length - _tailGuard;
      if (limit <= _spokenLen) return;
      int cut = _lastBoundary(t, _spokenLen, limit);
      if (cut <= _spokenLen) {
        // No boundary in a long settled stretch (e.g. Thai/Chinese, no spaces) —
        // cut anyway so the monologue keeps flowing.
        cut = limit;
      }
      while (cut > _spokenLen &&
          cut < t.length &&
          _isThaiCombining(t.codeUnitAt(cut))) {
        cut--;
      }
      if (cut <= _spokenLen) return;
      end = cut;
    } else {
      return; // short and still talking → wait for the pause (one clean bubble)
    }
    final String newPart = t.substring(_spokenLen, end).trim();
    _spokenLen = end;
    // Live line now shows only the still-uncommitted tail (the part just sent
    // moved into a bubble) — so nothing on screen is "lost".
    if (mounted) {
      setState(() =>
          _partial = t.length > _spokenLen ? t.substring(_spokenLen) : '');
    }
    if (newPart.isEmpty) return;
    debugPrint('[ambient] commit ${stableMs >= 900 ? 'pause' : 'runon'} '
        '"${newPart.length > 40 ? '${newPart.substring(0, 40)}…' : newPart}"');
    unawaited(_handle(newPart));
  }

  /// Google finalized an utterance: commit any not-yet-committed tail as ONE
  /// bubble, then reset for the next utterance.
  void _commitFinal(String fullText) {
    final String t = fullText.trim();
    final String newPart =
        _spokenLen < t.length ? t.substring(_spokenLen).trim() : '';
    _spokenLen = 0;
    _lastInterim = '';
    if (mounted) setState(() => _partial = '');
    debugPrint('[ambient] FINAL-commit "${newPart.length > 40 ? '${newPart.substring(0, 40)}…' : newPart}"');
    if (newPart.isNotEmpty && _running) unawaited(_handle(newPart));
  }

  /// Continuous: keep listening utterance after utterance; translate + speak
  /// happen concurrently (fire-and-forget) so the mic never stops.
  Future<void> _cycle() async {
    while (_running) {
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
    if (mounted) setState(() => _lines.add(line));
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
    while (_speakQueue.isNotEmpty && _running) {
      await _speak(_speakQueue.removeAt(0));
    }
    _speaking = false;
  }

  Future<void> _speak(String text) async {
    final Stopwatch sw = Stopwatch()..start();
    final Completer<void> done = Completer<void>();
    final StreamSubscription<SynthEvent> s =
        _synth.speak(text, _target).listen(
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

  Future<void> _pickSource() async {
    final String? picked = await kLanguageSheet(context,
        current: _source, title: 'Language you are hearing');
    if (picked != null && picked != _source) {
      final bool wasRunning = _running;
      if (wasRunning) {
        _running = false;
        _streamSub?.cancel();
        await _streamMic.stop();
        await _recognizer.cancel();
      }
      setState(() {
        _source = picked;
        if (_target == picked) _target = widget.targetLang; // keep distinct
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
  }

  /// Pick the language to translate INTO (the displayed/spoken side). No capture
  /// restart needed — only the translator/voice target changes.
  Future<void> _pickTarget() async {
    final String? picked = await kLanguageSheet(context,
        current: _target, title: 'Translate into');
    if (picked == null || picked == _target) return;
    setState(() {
      _target = picked;
      if (_source == picked) _source = widget.sourceLang; // keep distinct
    });
  }

  @override
  Widget build(BuildContext context) {
    return KFrame(
      title: 'Listen',
      onBack: () => Navigator.of(context).pop(),
      trailing: InkWell(
        onTap: () {
          setState(() => _readAloud = !_readAloud);
          if (!_readAloud) _synth.stop();
        },
        borderRadius: BorderRadius.circular(24),
        child: Icon(_readAloud ? Icons.headset_mic : Icons.subtitles,
            color: K.gold, size: 44),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
            child: Container(
              decoration: BoxDecoration(
                color: K.cream,
                borderRadius: BorderRadius.circular(K.rPill),
                border: Border.all(color: K.gold, width: K.pillBorder),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: _pickSource,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Column(
                          children: [
                            const Text('Hearing',
                                style: TextStyle(
                                    color: K.creamMuted, fontSize: 12)),
                            const SizedBox(height: 2),
                            Text(languageName(_source),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    color: K.navy,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const Icon(Icons.arrow_forward, color: K.gold, size: 20),
                  Expanded(
                    child: InkWell(
                      onTap: _pickTarget,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Column(
                          children: [
                            const Text('Into',
                                style: TextStyle(
                                    color: K.creamMuted, fontSize: 12)),
                            const SizedBox(height: 2),
                            Text(languageName(_target),
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                    color: K.navy,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 2),
              child: InkWell(
                onTap: _toggleMicSource,
                borderRadius: BorderRadius.circular(K.rPill),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(K.rPill),
                    border: Border.all(color: K.gold, width: K.boxBorder),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(_earbudMic ? Icons.headset_mic : Icons.smartphone,
                          color: K.gold, size: 26),
                      const SizedBox(width: 9),
                      Text(_earbudMic ? 'Earbud mic' : 'Phone mic',
                          style: const TextStyle(
                              color: K.gold,
                              fontSize: 18,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(width: 9),
                      const Icon(Icons.swap_horiz, color: K.navyMuted, size: 22),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_lines.isNotEmpty)
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
                child: TextButton.icon(
                  onPressed: _saveTranscript,
                  icon: const Icon(Icons.bookmark_add_outlined,
                      color: K.gold, size: 26),
                  label: const Text('Save transcript',
                      style: TextStyle(
                          color: K.gold,
                          fontSize: 17,
                          fontWeight: FontWeight.w600)),
                ),
              ),
            ),
          if (_partial.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  const Icon(Icons.mic, color: K.gold, size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(_partial,
                        style: const TextStyle(
                            color: K.navyMuted,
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
                            ? 'Listening — point the phone at the source.'
                            : 'Tap Start, then point the phone at the source.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: K.navyMuted, fontSize: 15),
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
                    itemCount: _lines.length,
                    itemBuilder: (_, i) {
                      final _Line l = _lines[i];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 9),
                        padding: const EdgeInsets.all(13),
                        decoration: BoxDecoration(
                          color: K.cream,
                          borderRadius: BorderRadius.circular(K.rBox),
                          border: Border.all(color: K.gold, width: K.boxBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(l.translation,
                                style: const TextStyle(
                                    color: K.navy,
                                    fontSize: 18,
                                    fontWeight: FontWeight.w600)),
                            if (l.source.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(l.source,
                                  style: const TextStyle(
                                      fontSize: 15, color: K.creamMuted)),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
            child: KActionButton(
              icon: _running ? Icons.stop : Icons.hearing,
              iconColor: _running ? K.stop : K.blue,
              label: _running ? 'Stop' : 'Start',
              onTap: _toggle,
            ),
          ),
        ],
      ),
    );
  }
}
