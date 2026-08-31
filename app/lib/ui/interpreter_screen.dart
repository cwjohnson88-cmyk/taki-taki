/// Two-Earbud Interpreter — phone in the middle, each person wears ONE earbud
/// (a split pair). The phone's built-in mic hears both; it auto-detects which of
/// the two languages was spoken (or you lock a side), translates it into the
/// other, and plays the translation PANNED to the LISTENER's ear. So each person
/// hears ONLY the translation meant for them — never their own language, never
/// the original doubled (the thing that makes Google's version annoying).
///
/// Why phone mic (not earbud mic): the earbuds must stay in A2DP stereo for the
/// left/right panning to reach each ear; using an earbud mic forces mono SCO and
/// kills the panning.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../languages.dart';
import '../i18n/i18n.dart';
import '../taki.dart';
import 'taki_ui.dart';
import '../phrasebook/thai_gender.dart';
import '../pipeline/adapters/genderizing_translator.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_translator.dart';
import '../pipeline/adapters/language_id.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/adapters/dual_stream_recognizer.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/translator.dart';
import '../saved/conversation_saver.dart';
import '../saved/saved_store.dart';

class InterpreterScreen extends StatefulWidget {
  const InterpreterScreen({
    super.key,
    required this.prefs,
    required this.langA,
    required this.langB,
  });

  final AppPrefs prefs;
  final String langA; // LEFT earbud / person A
  final String langB; // RIGHT earbud / person B

  @override
  State<InterpreterScreen> createState() => _InterpreterScreenState();
}

/// A queued translation to speak, with the ear to send it to.
class _Utt {
  const _Utt(this.text, this.lang, this.balance);
  final String text;
  final String lang;
  final double balance; // -1 left, +1 right
}

class _Line {
  const _Line(this.original, this.translation, this.toLeft);
  final String original;
  final String translation;
  final bool toLeft; // translation went to the LEFT ear (person A)
}

class _InterpreterScreenState extends State<InterpreterScreen> {
  static final Color _c = takiFn('interpreter').base; // purple
  late String _langA = widget.langA;
  late String _langB = widget.langB;

  // Both languages listen at once, each on its own correct acoustic model — no
  // priming, no "who's talking?" guess, no cross-language garbage.
  late final DualStreamRecognizer _dual = DualStreamRecognizer(
    () => widget.prefs.googleApiKey,
    profanityFilter: false,
  );
  late final GoogleCloudTts _tts = GoogleCloudTts(
    () => widget.prefs.googleApiKey,
    forceMedia: true, // keep output on the A2DP earbuds (pannable), not speaker
    gain: () => widget.prefs.volumeBoost,
  );
  final OfflineTranslator _offline = OfflineTranslator();
  final LanguageId _langId = LanguageId();
  // Genderized like the take-turns loop: the owner's speech into Thai gets
  // ผม/ครับ (or ฉัน/ค่ะ) per the saved gender; Thai→other is untouched.
  late final Translator _translator = GenderizingTranslator(
    HybridTranslator(
      GoogleCloudTranslator(() => widget.prefs.googleApiKey),
      _offline,
      (_) => widget.prefs.googleApiKey.isNotEmpty,
    ),
    () => genderFromString(widget.prefs.ownerGender),
  );

  bool _running = false;
  // The locked-in languages = the recognizer lanes that run. Both by default
  // (two-way). Drop to one for a one-way conversation = half the streaming cost.
  late final Set<String> _active = <String>{_langA, _langB};
  String _partial = '';
  final List<_Line> _lines = <_Line>[];
  final ScrollController _scroll = ScrollController();

  StreamSubscription<DualSttPhrase>? _sub;
  final List<_Utt> _queue = <_Utt>[];
  bool _speaking = false;
  DateTime _muteUntil = DateTime.fromMillisecondsSinceEpoch(0);

  // Arbitration: both lanes finalize the same utterance ~together; collect them
  // briefly, then keep the one whose text really is its own language.
  final List<DualSttPhrase> _pending = <DualSttPhrase>[];
  Timer? _arbTimer;
  static const Duration _kArbWindow = Duration(milliseconds: 450);

  @override
  void dispose() {
    _running = false;
    _arbTimer?.cancel();
    _sub?.cancel();
    _dual.dispose();
    _tts.stop();
    _offline.dispose();
    _langId.close();
    _scroll.dispose();
    super.dispose();
  }

  bool get _hasKey => widget.prefs.googleApiKey.isNotEmpty;

  void _toggle() {
    if (_running) {
      setState(() => _running = false);
      _arbTimer?.cancel();
      _pending.clear();
      _sub?.cancel();
      _dual.stop();
      _tts.stop();
      _queue.clear();
      _speaking = false;
      setState(() => _partial = '');
    } else {
      setState(() => _running = true);
      _start();
    }
  }

  void _start() {
    final List<String> langs = _active.toList();
    _sub = _dual.start(langs).listen(
      (DualSttPhrase p) {
        if (!_running) return;
        if (_speaking || DateTime.now().isBefore(_muteUntil)) return;
        if (p.isFinal) {
          if (p.text.trim().isEmpty) return;
          _pending.add(p);
          // Arbitrate the moment every active lane has reported — no need to wait
          // out the window once both recognizers agree it's time. Only when a lane
          // stays silent (e.g. very different script heard nothing) do we fall back
          // to the short timer.
          final int lanes = _active.length;
          final int distinct = _pending.map((DualSttPhrase e) => e.lang).toSet().length;
          _arbTimer?.cancel();
          if (distinct >= lanes) {
            unawaited(_arbitrate());
          } else {
            _arbTimer = Timer(_kArbWindow, _arbitrate);
          }
        } else if (mounted) {
          setState(() => _partial = p.text);
        }
      },
      onError: (Object e) => debugPrint('[interp] $e'),
    );
  }

  /// Both lanes have reported (or the window elapsed). Keep the utterance whose
  /// transcript really is its own lane's language (text-ID), breaking ties by
  /// confidence. This is what turns two parallel recognizers into one correct
  /// answer — the wrong-language lane's garbage gets dropped here.
  Future<void> _arbitrate() async {
    final List<DualSttPhrase> cands = List<DualSttPhrase>.of(_pending);
    _pending.clear();
    if (cands.isEmpty || !_running) return;
    if (mounted) setState(() => _partial = '');

    DualSttPhrase? best;
    double bestScore = -1;
    bool bestMatch = false;
    String? bestId;
    for (final DualSttPhrase c in cands) {
      final String? id = await _langId.of(c.text);
      final bool match = id != null &&
          id.split('-').first.toLowerCase() == _baseMt(c.lang);
      // A text-ID match is decisive; otherwise rank by recognizer confidence.
      final double score = (match ? 100 : 0) + c.confidence;
      if (score > bestScore) {
        bestScore = score;
        best = c;
        bestMatch = match;
        bestId = id;
      }
    }
    if (best == null || !_running) return;
    // Single locked language: there's no competing lane, so the lone recognizer
    // would force the OTHER language's audio into its own and "translate" it back.
    // Reject anything text-ID confidently says is a DIFFERENT language; allow an
    // undetermined read (short/ambiguous) through on the lane's word.
    if (_active.length == 1 && !bestMatch && bestId != null) {
      debugPrint('[interp] dropped (locked ${best.lang}, heard $bestId) "${best.text}"');
      return;
    }
    await _handle(best.text.trim(), best.lang);
  }

  SavedStore? _saved;

  Future<void> _saveTranscript() async {
    if (_lines.isEmpty) return;
    _saved ??= await SavedStore.load();
    if (!mounted) return;
    final bool ok = await saveConversationWithDetails(
      context,
      _saved!,
      kind: 'Interpreter',
      langs: '${languageLabel(_langA)} ⇄ ${languageLabel(_langB)}',
      lines: _lines
          .map((_Line l) => <String, dynamic>{
                // Two speakers on opposite sides: a translation sent to the LEFT
                // ear came from the right-side speaker, and vice versa.
                'mine': !l.toLeft,
                'primary': l.translation,
                'secondary': l.original,
              })
          .toList(),
    );
    if (ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('int_transcriptSaved'))));
    }
  }

  String _otherOf(String lang) =>
      languageFor(lang).mtCode == languageFor(_langA).mtCode ? _langB : _langA;

  String _baseMt(String lang) =>
      languageFor(lang).mtCode.split('-').first.toLowerCase();

  Future<void> _handle(String text, String src) async {
    final String tgt = _otherOf(src);
    debugPrint('[interp] src=$src tgt=$tgt "$text"');
    // Person A = LEFT, Person B = RIGHT. The translation goes to the LISTENER's
    // ear: A spoke → B listens (right); B spoke → A listens (left).
    final bool toLeft = languageFor(tgt).mtCode == languageFor(_langA).mtCode;
    final double balance = toLeft ? -1.0 : 1.0;
    String translated = text;
    if (languageFor(src).mtCode != languageFor(tgt).mtCode) {
      try {
        await for (final MtEvent e in _translator.translate(text, src, tgt)) {
          if (e is MtFinal) translated = e.text;
        }
      } catch (_) {}
    }
    if (!mounted || !_running) return;
    setState(() {
      _lines.add(_Line(text, translated, toLeft));
      if (_lines.length > 200) _lines.removeAt(0);
    });
    _autoScroll();
    _queue.add(_Utt(translated, tgt, balance));
    unawaited(_drain());
  }

  Future<void> _drain() async {
    if (_speaking) return;
    _speaking = true;
    _arbTimer?.cancel();
    _pending.clear();
    _dual.muted = true; // don't transcribe our own output
    while (_queue.isNotEmpty && _running) {
      final _Utt u = _queue.removeAt(0);
      _tts.balance = u.balance; // pan to the listener's ear
      final Completer<void> done = Completer<void>();
      final StreamSubscription<SynthEvent> s = _tts
          .speak(u.text, u.lang, voiceGender: widget.prefs.ownerGender)
          .listen((SynthEvent e) {
        if (e is SynthCompleted && !done.isCompleted) done.complete();
      }, onError: (_) {
        if (!done.isCompleted) done.complete();
      });
      await done.future.timeout(const Duration(seconds: 20), onTimeout: () {});
      await s.cancel();
    }
    _speaking = false;
    _muteUntil = DateTime.now().add(const Duration(milliseconds: 700));
    Future<void>.delayed(const Duration(milliseconds: 700), () {
      if (!_speaking) _dual.muted = false;
    });
  }

  void _autoScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _teardown() async {
    _arbTimer?.cancel();
    _pending.clear();
    _sub?.cancel();
    await _dual.stop();
    _tts.stop();
    _queue.clear();
    _speaking = false;
  }

  /// Toggle a language lane on/off. Keep at least one active (an interpreter with
  /// no languages does nothing). Both on = two-way; one on = one-way (half cost).
  Future<void> _toggleActive(String code) async {
    final bool turningOff = _active.contains(code);
    if (turningOff && _active.length == 1) return; // never empty
    final bool wasRunning = _running;
    if (wasRunning) {
      _running = false;
      await _teardown();
    }
    setState(() {
      if (turningOff) {
        _active.remove(code);
      } else {
        _active.add(code);
      }
    });
    if (wasRunning) {
      setState(() => _running = true);
      _start();
    }
  }

  Future<void> _swapEars() async {
    final bool wasRunning = _running;
    if (wasRunning) {
      _running = false;
      await _teardown();
    }
    setState(() {
      final String t = _langA;
      _langA = _langB;
      _langB = t;
      // _active holds the same language codes — swapping ears doesn't change
      // which languages are on, just which ear each plays to.
    });
    if (wasRunning) {
      setState(() => _running = true);
      _start();
    }
  }

  Future<void> _pickLang(bool left) async {
    final String? code = await takiLanguageSheet(context,
        current: left ? _langA : _langB,
        accent: _c,
        title: left ? tr('int_leftEarbudLang') : tr('int_rightEarbudLang'));
    if (code == null || !mounted) return;
    final bool wasRunning = _running;
    if (wasRunning) {
      _running = false;
      await _teardown();
    }
    setState(() {
      if (left) {
        _langA = code;
        if (_langB == code) _langB = widget.langB;
      } else {
        _langB = code;
        if (_langA == code) _langA = widget.langA;
      }
      // Changing a language re-locks both on (the normal two-way setup).
      _active
        ..clear()
        ..addAll(<String>[_langA, _langB]);
    });
    if (wasRunning) {
      setState(() => _running = true);
      _start();
    }
  }

  @override
  Widget build(BuildContext context) {
    return TakiFrame(
      color: _c,
      title: tr('fn_interpreter'),
      subtitle: tr('int_subtitle'),
      body: !_hasKey
          ? Center(
              child: Padding(
                padding: EdgeInsets.all(28),
                child: Text(
                  tr('int_needsCloud'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: T.subtext, fontSize: 16, height: 1.5),
                ),
              ),
            )
          : Column(
              children: [
                _earBar(),
                _quickButtons(),
                SizedBox(
                  height: 34,
                  child: Center(
                    child: _running
                        ? const RecordingPill()
                        : const SizedBox.shrink(),
                  ),
                ),
                if (_partial.isNotEmpty)
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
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
                                  ? tr('int_listening')
                                  : tr('int_emptyHint'),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                  color: T.subtext, fontSize: 15, height: 1.5),
                            ),
                          ),
                        )
                      : ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
                          itemCount: _lines.length,
                          itemBuilder: (_, int i) => _lineCard(_lines[i]),
                        ),
                ),
                if (_lines.isNotEmpty)
                  Align(
                    alignment: Alignment.centerRight,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
                      child: TextButton.icon(
                        onPressed: _saveTranscript,
                        icon: Icon(Icons.bookmark_add_outlined,
                            color: T.fg(_c), size: 24),
                        label: Text(tr('int_saveTranscript'),
                            style: TextStyle(
                                color: T.fg(_c),
                                fontSize: 16,
                                fontWeight: FontWeight.w700)),
                      ),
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

  Widget _earBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
      child: Container(
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(T.rCard),
          border: Border.all(color: _c, width: 1.5),
        ),
        child: Row(
          children: [
            Expanded(child: _earTab(tr('int_leftEarbud'), _langA, () => _pickLang(true))),
            InkWell(
              onTap: _swapEars,
              borderRadius: BorderRadius.circular(20),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(Icons.swap_horiz_rounded, color: T.fg(_c), size: 26),
              ),
            ),
            Expanded(
                child: _earTab(tr('int_rightEarbud'), _langB, () => _pickLang(false))),
          ],
        ),
      ),
    );
  }

  Widget _earTab(String label, String code, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        child: Column(
          children: [
            Text(label,
                style: TextStyle(color: T.subtext, fontSize: 12)),
            const SizedBox(height: 2),
            Text(languageLabel(code),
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
    );
  }

  Widget _quickButtons() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Not a height-boxed ListView: a fixed cross-axis would force-clip
        // descenders in translated language names — size to content instead.
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              _chip(languageLabel(_langA), _active.contains(_langA),
                  () => _toggleActive(_langA)),
              _chip(languageLabel(_langB), _active.contains(_langB),
                  () => _toggleActive(_langB)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _chip(String label, bool active, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 8, top: 6, bottom: 6),
      child: Material(
        color: active ? _c : T.surface,
        borderRadius: BorderRadius.circular(T.rPill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(T.rPill),
              border: active ? null : Border.all(color: _c, width: 1.5),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _speakerIcon(active, active ? Colors.white : T.fg(_c)),
                const SizedBox(width: 6),
                Text(label,
                    maxLines: 1,
                    style: TextStyle(
                        color: active ? Colors.white : T.fg(_c),
                        fontSize: 16,
                        height: 1.1,
                        fontWeight: FontWeight.w800)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Speaker = the interpreter is listening for this language. Off = a red
  /// "no" circle-slash over the speaker — this side is muted, so the other
  /// (remaining active) language is assumed for every turn.
  Widget _speakerIcon(bool on, Color color) {
    if (on) return Icon(Icons.volume_up_rounded, size: 15, color: color);
    return SizedBox(
      width: 16,
      height: 16,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(Icons.volume_up_rounded, size: 12, color: color),
          Icon(Icons.block, size: 16, color: T.recDot),
        ],
      ),
    );
  }

  /// Tap a line to hear it again in the ear it was meant for. "Say that again"
  /// is the commonest repair move in a real conversation and only Quick Chat had it.
  Future<void> _replayLine(_Line l) async {
    final String text = l.translation.trim();
    if (text.isEmpty || _speaking) return; // never cut across a live turn
    await _tts.stop();
    // Pan to the ear it was originally sent to (-1 left / +1 right), matching
    // the live queue, so a replay lands in the same person's earbud.
    _tts.balance = l.toLeft ? -1.0 : 1.0;
    _tts
        .speak(text, l.toLeft ? _langA : _langB,
            voiceGender: widget.prefs.ownerGender)
        .listen((_) {}, onError: (Object _) {});
  }

  Widget _lineCard(_Line l) {
    return GestureDetector(
      onTap: () => _replayLine(l),
      child: Container(
      margin: const EdgeInsets.only(bottom: 9),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: _c, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l.toLeft ? tr('int_toLeftEar') : tr('int_toRightEar'),
              style: TextStyle(
                  color: T.fg(_c),
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5)),
          const SizedBox(height: 3),
          Text(l.translation,
              style: TextStyle(
                  color: T.text, fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 3),
          Text(l.original,
              style: TextStyle(fontSize: 14, color: T.subtext)),
        ],
      ),
      ),
    );
  }
}
