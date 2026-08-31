/// Practice — flashcard quiz over your saved study phrases. For each card: see
/// the phrase in your language, try to recall it, reveal the answer, hear it
/// (normal or slow), optionally say it back to self-check, then mark Got it /
/// Again. Pulls live from the on-device SavedStore.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../i18n/i18n.dart';
import '../taki.dart';
import 'taki_ui.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/adapters/platform_speech_recognizer.dart';
import '../pipeline/adapters/streaming_mic_recognizer.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/speech_recognizer.dart';
import '../pipeline/synthesizer.dart';
import '../saved/saved_store.dart';
import '../text/word_segmenter.dart';
import 'spoken_text.dart';

class PracticeScreen extends StatefulWidget {
  const PracticeScreen({super.key, required this.prefs, this.only, this.onDelete});
  final AppPrefs prefs;

  /// When set, practice ONLY these phrases (e.g. a single one tapped in Saved)
  /// instead of the whole saved deck.
  final List<Map<String, dynamic>>? only;

  /// When set, a delete action appears (used when opened from Saved for one
  /// phrase) — called to remove it from the store; the screen then pops.
  final VoidCallback? onDelete;

  @override
  State<PracticeScreen> createState() => _PracticeScreenState();
}

class _PracticeScreenState extends State<PracticeScreen> {
  static final Color _c = takiFn('learn').base; // green (practice = Learn family)
  late final GoogleCloudTts _cloudTts = GoogleCloudTts(
      () => widget.prefs.googleApiKey,
      gain: () => widget.prefs.volumeBoost);
  late final Synthesizer _tts = HybridSynthesizer(
    _cloudTts,
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty,
  );
  final SpeechRecognizer _recognizer = PlatformSpeechRecognizer();
  // Uncensored cloud recognizer for the "Say it" self-check (so you see exactly
  // what you said, profanity included) when a key is set; platform otherwise.
  late final StreamingMicRecognizer _streamMic = StreamingMicRecognizer(
      () => widget.prefs.googleApiKey,
      profanityFilter: false);
  StreamSubscription<SttPhrase>? _streamSub;
  bool get _useCloudAsr => widget.prefs.googleApiKey.isNotEmpty;

  bool _loading = true;
  int _total = 0;
  int _gotItCount = 0;
  final List<Map<String, dynamic>> _queue = [];
  bool _revealed = false;
  List<String>? _units; // current phrase split into words (Thai/CJK via ICU)

  final SpeechHighlightController _hi = SpeechHighlightController();
  static const List<(double, String)> _speeds = [
    (1.0, '1×'),
    (0.75, '¾×'),
    (0.5, '½×'),
    (0.35, '⅓×'),
  ];
  int _speedIdx = 0;

  // Say-it self-check.
  bool _listening = false;
  String _said = '';
  Set<int> _litUnits = <int>{}; // word indices said correctly
  bool _allCorrect = false; // every speakable word said right
  String _lastPartial = '';
  bool _turnDone = false;
  StreamSubscription<AsrEvent>? _asrSub;
  Timer? _watchdog;

  Map<String, dynamic>? get _current => _queue.isEmpty ? null : _queue.first;

  /// Split the current phrase into words (async, via the platform segmenter) so
  /// the highlight moves word-by-word for Thai/CJK. Reset first so a stale
  /// segmentation from the previous card never shows.
  void _resegment() {
    _units = null;
    final Map<String, dynamic>? c = _current;
    if (c == null) return;
    final String text = ((c['translation'] ?? '') as String).trim();
    final String tgt = (c['tgt'] ?? 'en') as String;
    if (text.isEmpty) return;
    segmentWords(text, tgt).then((List<String> u) {
      if (mounted) setState(() => _units = u);
    });
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    // Single-phrase mode (tapped in Saved): practice just what was passed in.
    if (widget.only != null) {
      setState(() {
        _queue
          ..clear()
          ..addAll(widget.only!);
        _total = widget.only!.length;
        _gotItCount = 0;
        _revealed = false;
        _said = '';
        _loading = false;
      });
      _resegment();
      return;
    }
    SavedStore.load().then((SavedStore s) {
      if (!mounted) return;
      final List<Map<String, dynamic>> list = List.of(s.phrases)
        ..shuffle(Random(7));
      setState(() {
        _queue
          ..clear()
          ..addAll(list);
        _total = list.length;
        _gotItCount = 0;
        _revealed = false;
        _said = '';
        _loading = false;
      });
      _resegment();
    });
  }

  Future<void> _confirmDelete() async {
    final bool ok = await showDialog<bool>(
          context: context,
          builder: (BuildContext ctx) => AlertDialog(
            backgroundColor: T.surface,
            title: Text(tr('sav_deletePhrase'),
                style: TextStyle(color: T.text)),
            content: Text(tr('sav_deletePhraseBody'),
                style: TextStyle(color: T.subtext)),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: Text(tr('cancel'), style: TextStyle(color: T.subtext))),
              TextButton(
                  onPressed: () => Navigator.of(ctx).pop(true),
                  child: Text(tr('delete'),
                      style: const TextStyle(
                          color: Color(0xFFE5484D),
                          fontWeight: FontWeight.w800))),
            ],
          ),
        ) ??
        false;
    if (!ok) return;
    widget.onDelete?.call();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    _asrSub?.cancel();
    _streamSub?.cancel();
    _recognizer.cancel();
    _streamMic.dispose();
    _tts.stop();
    _hi.dispose();
    super.dispose();
  }

  String _gender() => widget.prefs.ownerGender;

  Future<void> _play({double? rate}) async {
    final Map<String, dynamic>? c = _current;
    if (c == null) return;
    final String text = (c['translation'] ?? '') as String;
    if (text.isEmpty) return;
    final String tgt = (c['tgt'] ?? 'en') as String;
    final double rt = rate ?? _speeds[_speedIdx].$1;
    final List<String> units = _units ?? syllabify(text, tgt);
    _tts.stop();
    _hi.stop();
    // EXACT per-unit timepoints (Google SSML marks) keep the highlight locked to
    // the audio for EVERY language — word-level units mean the marks fall on word
    // gaps (Thai/CJK too), so it reads naturally and never races ahead.
    MarkedSpeech? marked = await _cloudTts.prepareMarked(units, tgt,
        voiceGender: _gender(), rate: rt);
    // No timepoint voice for this gender (e.g. male Thai) → correct-gender
    // natural voice with a duration-proportional highlight.
    marked ??= await _cloudTts.prepareTimed(units, tgt,
        voiceGender: _gender(), rate: rt);
    if (!mounted) return;
    if (marked != null) {
      final MarkedSpeech m = marked;
      _cloudTts.playFile(m.path).listen((SynthEvent e) {
        if (e is SynthStarted) {
          _hi.startMarked(m.startSec);
        } else {
          _hi.onEvent(e); // progress re-anchors the highlight to real audio
        }
      }, onError: (_) => _hi.stop());
      return;
    }
    if (!mounted) return;
    _hi.startProgress(units, rate: rt);
    _tts
        .speak(text, tgt, voiceGender: _gender(), rate: rt)
        .listen(_hi.onEvent, onError: (_) => _hi.stop(), onDone: _hi.stop);
  }

  void _cycleSpeed() {
    setState(() => _speedIdx = (_speedIdx + 1) % _speeds.length);
  }

  void _reveal() {
    setState(() => _revealed = true);
    _play();
  }

  void _next({required bool gotIt}) {
    _stopSayNow();
    _hi.stop();
    setState(() {
      final Map<String, dynamic> c = _queue.removeAt(0);
      if (gotIt) {
        _gotItCount++;
      } else {
        _queue.add(c); // try again later this round
      }
      _revealed = false;
      _said = '';
      _litUnits = <int>{};
      _allCorrect = false;
    });
    _resegment();
  }

  // ---- Say-it (self-check) ----
  void _toggleSay() => _listening ? _stopSay() : _startSay();

  void _startSay() {
    final Map<String, dynamic>? c = _current;
    if (c == null) return;
    _turnDone = false;
    _lastPartial = '';
    setState(() {
      _listening = true;
      _said = '';
      _litUnits = <int>{};
      _allCorrect = false;
    });
    final String lang = (c['tgt'] ?? 'en') as String;
    if (_useCloudAsr) {
      _streamSub = _streamMic.start(lang).listen(
        (SttPhrase p) {
          if (!_listening) return;
          _lastPartial = p.text;
          if (p.isFinal) {
            if (p.text.trim().isNotEmpty) _finishSay(p.text);
          } else if (mounted) {
            setState(() => _said = p.text);
          }
        },
        onError: (Object e) {
          if (mounted) setState(() => _listening = false);
        },
      );
    } else {
      _asrSub = _recognizer.start(lang).listen(
        (AsrEvent e) {
          switch (e) {
            case AsrPartial(:final text):
              _lastPartial = text;
              if (mounted) setState(() => _said = text);
            case AsrFinal(:final text):
              _finishSay(text);
          }
        },
        onError: (Object e) {
          if (mounted) setState(() => _listening = false);
        },
        onDone: () => _finishSay(_lastPartial),
      );
    }
    _watchdog?.cancel();
    _watchdog = Timer(const Duration(seconds: 12), () {
      if (_listening && !_turnDone) {
        _recognizer.finish();
        _finishSay(_lastPartial);
      }
    });
  }

  void _stopSay() {
    setState(() => _listening = false);
    if (_useCloudAsr) {
      _streamMic.stop();
    } else {
      _recognizer.finish();
    }
    final String fallback = _lastPartial;
    Timer(const Duration(milliseconds: 1200), () {
      if (!_turnDone) _finishSay(fallback);
    });
  }

  void _stopSayNow() {
    _turnDone = true;
    _watchdog?.cancel();
    _asrSub?.cancel();
    _streamSub?.cancel();
    _streamMic.stop();
    _recognizer.cancel();
    if (_listening && mounted) setState(() => _listening = false);
  }

  void _finishSay(String text) {
    if (_turnDone) return;
    _turnDone = true;
    _watchdog?.cancel();
    _asrSub?.cancel();
    _streamSub?.cancel();
    _streamMic.stop();
    if (mounted) {
      setState(() {
        _listening = false;
        _said = text.trim();
        _scoreSaid();
      });
    }
  }

  /// Per-word self-check: light up each target word that appears in what was
  /// said; flag when every speakable word (ignoring punctuation) was correct.
  void _scoreSaid() {
    final List<String> units = _units ?? const <String>[];
    final String said = _normSay(_said);
    final Set<int> lit = <int>{};
    final List<int> speakable = <int>[];
    for (int i = 0; i < units.length; i++) {
      final String u = _normSay(units[i]);
      if (u.isEmpty) continue; // punctuation-only unit — nothing to say
      speakable.add(i);
      if (said.contains(u)) lit.add(i);
    }
    _litUnits = lit;
    _allCorrect = speakable.isNotEmpty && speakable.every(lit.contains);
  }

  String _normSay(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[\s\p{P}]', unicode: true), '');

  @override
  Widget build(BuildContext context) {
    return TakiFrame(
      color: _c,
      title: tr('practice'),
      // Mic-live indicator (compliance) — this screen only tinted a button.
      recording: _listening,
      trailing: widget.onDelete != null
          ? IconButton(
              icon: const Icon(Icons.delete_outline_rounded,
                  color: Color(0xFFE5484D), size: 26),
              onPressed: _confirmDelete,
            )
          : (_total == 0
              ? null
              : Padding(
                  padding: const EdgeInsets.only(right: 2),
                  child: Text('$_gotItCount/$_total',
                      style: TextStyle(
                          color: T.on(_c),
                          fontSize: 15,
                          fontWeight: FontWeight.w800)),
                )),
      body: _loading
          ? Center(child: CircularProgressIndicator(color: _c))
          : _total == 0
              ? _emptyState()
              : _queue.isEmpty
                  ? _doneState()
                  : _card(_current!),
    );
  }

  Widget _emptyState() => Center(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.lightbulb_outline_rounded,
                  color: T.subtext, size: 56),
              const SizedBox(height: 16),
              Text(
                  tr('prc_emptyState'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: T.subtext, fontSize: 16, height: 1.5)),
            ],
          ),
        ),
      );

  Widget _doneState() => Center(
        child: Padding(
          padding: const EdgeInsets.all(30),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.emoji_events_rounded, color: T.fg(_c), size: 64),
              const SizedBox(height: 18),
              Text(trv('prc_practicedAll', {'n': '$_total'}),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: T.text, fontSize: 20, fontWeight: FontWeight.w700)),
              const SizedBox(height: 26),
              SizedBox(
                width: 240,
                child: TakiButton(
                  color: _c,
                  icon: Icons.refresh_rounded,
                  label: tr('prc_practiceAgain'),
                  onTap: () {
                    setState(() => _loading = true);
                    _load();
                  },
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: 240,
                child: TakiButton(
                  color: _c,
                  icon: Icons.check_rounded,
                  label: tr('done'),
                  onTap: () => Navigator.of(context).pop(),
                ),
              ),
            ],
          ),
        ),
      );

  Widget _card(Map<String, dynamic> c) {
    final String prompt = (c['prompt'] ?? '') as String;
    final String translation = (c['translation'] ?? '') as String;
    final String pron = (c['pronunciation'] ?? '') as String;
    final String tip = (c['tip'] ?? '') as String;
    final String src = (c['src'] ?? 'en') as String;
    final String tgt = (c['tgt'] ?? 'en') as String;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
            decoration: BoxDecoration(
              color: T.surface,
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(color: _c, width: 1.5),
            ),
            child: Column(
              children: [
                Text(trv('prc_howDoYouSay', {'lang': languageLabel(tgt)}),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: T.subtext, fontSize: 14)),
                const SizedBox(height: 8),
                Text(prompt.isEmpty ? trv('prc_langPhrase', {'lang': languageLabel(src)}) : prompt,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                        color: T.text,
                        fontSize: 24,
                        fontWeight: FontWeight.w700)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: _revealed
                ? _answer(translation, pron, tip, tgt)
                : Center(
                    child: Text(tr('prc_sayInHead'),
                        style: TextStyle(color: T.subtext, fontSize: 16)),
                  ),
          ),
          const SizedBox(height: 10),
          if (!_revealed)
            TakiButton(
                color: _c,
                icon: Icons.visibility_rounded,
                label: tr('prc_revealAnswer'),
                onTap: _reveal)
          else ...[
            Row(
              children: [
                Expanded(
                    child: _playBtn(Icons.volume_up_rounded, tr('prc_hearIt'),
                        () => _play())),
                const SizedBox(width: 10),
                Expanded(
                    child: _playBtn(Icons.slow_motion_video_rounded,
                        trv('prc_speed', {'x': _speeds[_speedIdx].$2}), _cycleSpeed)),
                const SizedBox(width: 10),
                Expanded(
                    child: _playBtn(
                        _listening ? Icons.stop_rounded : Icons.mic_rounded,
                        _listening ? tr('stop') : tr('prc_sayIt'),
                        _toggleSay,
                        iconColor: _listening ? T.recDot : T.fg(_c))),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: TakiButton(
                    color: _c,
                    icon: Icons.replay_rounded,
                    label: tr('prc_again'),
                    onTap: () => _next(gotIt: false),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TakiButton(
                    color: _c,
                    icon: Icons.check_circle_rounded,
                    label: tr('prc_gotIt'),
                    onTap: () => _next(gotIt: true),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _playBtn(IconData icon, String label, VoidCallback onTap,
      {Color? iconColor}) {
    final Color ic = iconColor ?? T.fg(_c);
    return Material(
      color: T.surface,
      borderRadius: BorderRadius.circular(T.rCard),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(color: _c, width: 1.5),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: ic, size: 26),
              const SizedBox(height: 5),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label,
                    maxLines: 1,
                    style: TextStyle(
                        color: T.text,
                        fontSize: 15,
                        fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _answer(String translation, String pron, String tip, String tgt) {
    final String said = _said.trim();
    return ListView(
      children: [
        Container(
          decoration: BoxDecoration(
            color: T.surface,
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(color: _c, width: 1.5),
          ),
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SpokenText(
                  text: translation,
                  lang: tgt,
                  controller: _hi,
                  units: _units,
                  accent: _c,
                  lit: said.isEmpty ? null : _litUnits,
                  fontSize: 26),
              if (pron.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: _c.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(pron,
                      style: TextStyle(
                          color: T.on(_c),
                          fontSize: 16,
                          fontWeight: FontWeight.w700)),
                ),
              ],
              if (tip.isNotEmpty) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.lightbulb_rounded, color: T.fg(_c), size: 18),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(tip,
                          style: TextStyle(
                              color: T.text, fontSize: 13, height: 1.5)),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        if (said.isNotEmpty) ...[
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: T.surface,
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(
                  color: _allCorrect ? const Color(0xFF16A34A) : _c,
                  width: 1.5),
            ),
            child: Row(
              children: [
                Icon(
                    _allCorrect
                        ? Icons.check_circle_rounded
                        : Icons.hearing_rounded,
                    color: _allCorrect
                        ? const Color(0xFF16A34A)
                        : T.fg(_c),
                    size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_allCorrect ? tr('prc_soundsRight') : tr('prc_youSaid'),
                          style: TextStyle(color: T.subtext, fontSize: 13)),
                      const SizedBox(height: 2),
                      Text(said,
                          style: TextStyle(color: T.text, fontSize: 17)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
