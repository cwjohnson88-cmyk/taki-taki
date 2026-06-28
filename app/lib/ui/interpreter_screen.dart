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
import '../brand.dart';
import '../languages.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_translator.dart';
import '../pipeline/adapters/language_id.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/adapters/dual_stream_recognizer.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/translator.dart';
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
  late final Translator _translator = HybridTranslator(
    GoogleCloudTranslator(() => widget.prefs.googleApiKey),
    _offline,
    (_) => widget.prefs.googleApiKey.isNotEmpty,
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
    final DateTime now = DateTime.now();
    final String? name = await _askName(now);
    if (name == null) return; // cancelled
    _saved ??= await SavedStore.load();
    final String langs =
        '${languageName(_langA)} ⇄ ${languageName(_langB)}';
    await _saved!.addConversation(<String, dynamic>{
      'title': name.isEmpty ? 'Interpreter · $langs' : '$name · $langs',
      'name': name,
      'at': now.millisecondsSinceEpoch,
      'lines': _lines
          .map((_Line l) => <String, dynamic>{
                // Two speakers on opposite sides: a translation sent to the LEFT
                // ear came from the right-side speaker, and vice versa.
                'mine': !l.toLeft,
                'primary': l.translation,
                'secondary': l.original,
              })
          .toList(),
    });
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Transcript saved')));
  }

  /// Small drop-down dialog on save: shows the date and takes an OPTIONAL name so
  /// you remember who you talked with. Returns the name ('' if blank) or null if
  /// cancelled. Recent names appear as one-tap chips so you don't retype.
  Future<String?> _askName(DateTime now) async {
    final TextEditingController ctl = TextEditingController();
    _saved ??= await SavedStore.load();
    if (!mounted) {
      ctl.dispose();
      return null;
    }
    final List<String> recent = _recentNames();
    final String? result = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setLocal) =>
            AlertDialog(
          backgroundColor: K.cream,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(K.rBox),
            side: const BorderSide(color: K.gold, width: K.boxBorder),
          ),
          title: const Text('Save conversation',
              style: TextStyle(color: K.navy, fontWeight: FontWeight.w700)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_fmtDate(now),
                  style: const TextStyle(color: K.navyMuted, fontSize: 13)),
              const SizedBox(height: 14),
              TextField(
                controller: ctl,
                autofocus: true,
                textCapitalization: TextCapitalization.words,
                style: const TextStyle(color: K.navy),
                decoration: const InputDecoration(
                  labelText: 'Who you talked with (optional)',
                  labelStyle: TextStyle(color: K.navyMuted),
                  enabledBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: K.gold)),
                  focusedBorder: UnderlineInputBorder(
                      borderSide: BorderSide(color: K.blue, width: 2)),
                ),
                onSubmitted: (String v) => Navigator.pop(ctx, v.trim()),
              ),
              if (recent.isNotEmpty) ...[
                const SizedBox(height: 10),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: recent
                      .map((String n) => ActionChip(
                            label: Text(n,
                                style: const TextStyle(color: K.navy, fontSize: 13)),
                            backgroundColor: Colors.transparent,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(K.rPill),
                              side: const BorderSide(color: K.gold),
                            ),
                            onPressed: () =>
                                setLocal(() => ctl.text = n),
                          ))
                      .toList(),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel',
                  style: TextStyle(color: K.navyMuted)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
              child: const Text('Save',
                  style:
                      TextStyle(color: K.blue, fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
    ctl.dispose();
    return result;
  }

  /// Names used on recent saved conversations (most-recent first, de-duped).
  List<String> _recentNames() {
    final List<String> out = <String>[];
    for (final Map<String, dynamic> c in _saved?.conversations ?? const []) {
      final String n = (c['name'] ?? '') as String;
      if (n.isNotEmpty && !out.contains(n)) out.add(n);
      if (out.length >= 4) break;
    }
    return out;
  }

  String _fmtDate(DateTime d) {
    const List<String> m = <String>[
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final int h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    final String ap = d.hour < 12 ? 'AM' : 'PM';
    final String min = d.minute.toString().padLeft(2, '0');
    return '${m[d.month - 1]} ${d.day}, ${d.year} · $h:$min $ap';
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
    final String? code = await kLanguageSheet(context,
        current: left ? _langA : _langB,
        title: left ? 'Left earbud language' : 'Right earbud language');
    if (code == null) return;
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
    return KFrame(
      title: 'Interpreter',
      onBack: () => Navigator.of(context).pop(),
      body: !_hasKey
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(28),
                child: Text(
                  'The interpreter needs cloud translation.\nAdd a Google key in Settings.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: K.navyMuted, fontSize: 16, height: 1.5),
                ),
              ),
            )
          : Column(
              children: [
                _earBar(),
                _quickButtons(),
                if (_partial.isNotEmpty)
                  Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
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
                                  ? 'Listening — each person speaks their own language.'
                                  : 'Each person wears one earbud, phone in the middle.\nTap Start, then just talk.',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  color: K.navyMuted, fontSize: 15, height: 1.5),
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

  Widget _earBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
      child: Container(
        decoration: BoxDecoration(
          color: K.cream,
          borderRadius: BorderRadius.circular(K.rPill),
          border: Border.all(color: K.gold, width: K.pillBorder),
        ),
        child: Row(
          children: [
            Expanded(child: _earTab('◀ Left earbud', _langA, () => _pickLang(true))),
            InkWell(
              onTap: _swapEars,
              borderRadius: BorderRadius.circular(20),
              child: const Padding(
                padding: EdgeInsets.all(6),
                child: Icon(Icons.swap_horiz, color: K.gold, size: 26),
              ),
            ),
            Expanded(
                child: _earTab('Right earbud ▶', _langB, () => _pickLang(false))),
          ],
        ),
      ),
    );
  }

  Widget _earTab(String label, String code, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Column(
          children: [
            Text(label,
                style: const TextStyle(color: K.creamMuted, fontSize: 12)),
            const SizedBox(height: 2),
            Text(languageName(code),
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: K.navy, fontSize: 16, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }

  Widget _quickButtons() {
    final bool oneWay = _active.length == 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          height: 46,
          child: ListView(
            scrollDirection: Axis.horizontal,
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: [
              _chip(languageName(_langA), _active.contains(_langA),
                  () => _toggleActive(_langA)),
              _chip(languageName(_langB), _active.contains(_langB),
                  () => _toggleActive(_langB)),
            ],
          ),
        ),
        Text(
          oneWay
              ? 'One-way — only the lit language is heard (half cost)'
              : 'Both locked in — tap one off for one-way to save',
          style: const TextStyle(color: K.creamMuted, fontSize: 11),
        ),
      ],
    );
  }

  Widget _chip(String label, bool active, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 8, top: 7, bottom: 4),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(K.rPill),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: active ? K.gold : Colors.transparent,
            borderRadius: BorderRadius.circular(K.rPill),
            border: Border.all(color: K.gold, width: K.boxBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(active ? Icons.lock : Icons.lock_open,
                  size: 15, color: active ? K.navy : K.cream),
              const SizedBox(width: 6),
              Text(label,
                  style: TextStyle(
                      color: active ? K.navy : K.cream,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _lineCard(_Line l) {
    // Tint by which ear the translation went to (left = person A, right = B).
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
          Text(l.toLeft ? '▶ to LEFT ear' : 'to RIGHT ear ◀',
              style: const TextStyle(
                  color: K.blue, fontSize: 11, fontWeight: FontWeight.w700)),
          const SizedBox(height: 3),
          Text(l.translation,
              style: const TextStyle(
                  color: K.navy, fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Text(l.original,
              style: const TextStyle(fontSize: 14, color: K.creamMuted)),
        ],
      ),
    );
  }
}
