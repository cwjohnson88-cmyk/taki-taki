/// Teaching / Practice mode: say a phrase in your language and learn to say it
/// in the target language — the translation, pronunciation (with tone), a tip,
/// and hear it spoken in your own gender's voice so you can mimic it.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../i18n/i18n.dart';
import '../taki.dart';
import 'taki_ui.dart';
import '../phrasebook/phrasebook.dart';
import '../phrasebook/thai_gender.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/adapters/platform_speech_recognizer.dart';
import '../pipeline/adapters/streaming_mic_recognizer.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/speech_recognizer.dart';
import '../pipeline/synthesizer.dart';
import '../saved/saved_store.dart';
import '../teaching/teacher.dart';
import '../text/word_segmenter.dart';
import 'practice_screen.dart';
import 'spoken_text.dart';

class TeachingScreen extends StatefulWidget {
  const TeachingScreen({
    super.key,
    required this.prefs,
    required this.phrasebook,
    required this.myLang,
    required this.theirLang,
  });

  final AppPrefs prefs;
  final Phrasebook phrasebook;
  final String myLang;
  final String theirLang;

  @override
  State<TeachingScreen> createState() => _TeachingScreenState();
}

class _TeachingScreenState extends State<TeachingScreen> {
  static final Color _c = takiFn('learn').base; // green
  final SpeechRecognizer _recognizer = PlatformSpeechRecognizer();
  // Cloud recognizer for Learn (uncensored — learn any word, profanity included).
  // Used when a Google key is set; falls back to the platform recognizer offline.
  late final StreamingMicRecognizer _streamMic = StreamingMicRecognizer(
      () => widget.prefs.googleApiKey,
      profanityFilter: false);
  StreamSubscription<SttPhrase>? _streamSub;
  bool get _useCloudAsr => widget.prefs.googleApiKey.isNotEmpty;
  late final GoogleCloudTts _cloudTts = GoogleCloudTts(
      () => widget.prefs.googleApiKey,
      gain: () => widget.prefs.volumeBoost);
  late final Synthesizer _tts = HybridSynthesizer(
    _cloudTts,
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty,
  );
  late final Teacher _teacher = Teacher(
    () => widget.prefs.geminiApiKey,
    () => widget.prefs.googleApiKey,
    widget.phrasebook,
  );

  late String _myLang = widget.myLang;
  late String _theirLang = widget.theirLang;
  bool _listening = false;
  bool _thinking = false;
  String _heard = '';
  String _lastPartial = '';
  bool _turnDone = false;
  StreamSubscription<AsrEvent>? _asrSub;
  Timer? _watchdog;
  TeachingResult? _result;
  List<String>? _units; // the translation split into words (Thai/CJK: via ICU)
  String? _error;
  SavedStore? _saved;
  bool _bookmarked = false;
  bool _breakingDown = false;
  final SpeechHighlightController _hi = SpeechHighlightController();

  Gender get _gender => genderFromString(widget.prefs.ownerGender);

  @override
  void initState() {
    super.initState();
    SavedStore.load().then((s) {
      if (mounted) _saved = s;
    });
  }

  Future<void> _bookmark() async {
    final TeachingResult? r = _result;
    if (r == null || r.translation.isEmpty) return;
    _saved ??= await SavedStore.load();
    await _saved!.addPhrase(<String, dynamic>{
      'prompt': _heard,
      'translation': r.translation,
      'pronunciation': r.pronunciation,
      'tip': r.tip,
      'src': _myLang,
      'tgt': _theirLang,
      'at': DateTime.now().millisecondsSinceEpoch,
    });
    if (!mounted) return;
    setState(() => _bookmarked = true);
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('lrn_savedToStudy'))));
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

  void _toggleListen() {
    if (_listening) {
      _stop();
    } else {
      _listen();
    }
  }

  void _listen() {
    _turnDone = false;
    _lastPartial = '';
    setState(() {
      _listening = true;
      _heard = '';
      _result = null;
      _error = null;
    });
    if (_useCloudAsr) {
      // Cloud STT with the profanity filter OFF — Learn must hear any word.
      _streamSub = _streamMic.start(_myLang).listen(
        (SttPhrase p) {
          if (!_listening) return;
          _lastPartial = p.text;
          if (p.isFinal) {
            if (p.text.trim().isNotEmpty) _finish(p.text);
          } else if (mounted) {
            setState(() => _heard = p.text);
          }
        },
        onError: (Object e) {
          if (mounted) {
            setState(() {
              _listening = false;
              _error = trv('lrn_couldNotHear', {'e': '$e'});
            });
          }
        },
      );
    } else {
      _asrSub = _recognizer.start(_myLang).listen(
        (AsrEvent e) {
          switch (e) {
            case AsrPartial(:final text):
              _lastPartial = text;
              if (mounted) setState(() => _heard = text);
            case AsrFinal(:final text):
              _finish(text);
          }
        },
        onError: (Object e) {
          if (mounted) {
            setState(() {
              _listening = false;
              _error = trv('lrn_couldNotHear', {'e': '$e'});
            });
          }
        },
        onDone: () => _finish(_lastPartial),
      );
    }
    // Safety: never leave the button stuck "listening".
    _watchdog?.cancel();
    _watchdog = Timer(const Duration(seconds: 15), () {
      if (_listening && !_turnDone) {
        _recognizer.finish();
        _finish(_lastPartial);
      }
    });
  }

  /// Stop tapped: reset the UI immediately and finalize whatever was heard.
  void _stop() {
    setState(() => _listening = false);
    if (_useCloudAsr) {
      _streamMic.stop();
    } else {
      _recognizer.finish();
    }
    final String fallback = _lastPartial;
    Timer(const Duration(milliseconds: 1200), () {
      if (!_turnDone) _finish(fallback);
    });
  }

  void _finish(String text) {
    if (_turnDone) return;
    _turnDone = true;
    _watchdog?.cancel();
    _asrSub?.cancel();
    _streamSub?.cancel();
    _streamMic.stop();
    final String t = text.trim();
    if (mounted) {
      setState(() {
        _listening = false;
        _heard = t;
        _thinking = t.isNotEmpty;
      });
    }
    if (t.isNotEmpty) unawaited(_teachIt(t));
  }

  Future<void> _teachIt(String text) async {
    final TeachingResult r =
        await _teacher.teach(text, _myLang, _theirLang, _gender);
    if (!mounted) return;
    // Split into words BEFORE showing, so Thai/CJK never flash a per-glyph
    // highlight; word_segmenter falls back gracefully if the platform can't.
    final List<String> units = await segmentWords(r.translation, _theirLang);
    if (!mounted) return;
    setState(() {
      _thinking = false;
      _result = r;
      _units = units;
      _bookmarked = false;
    });
    _play();
  }

  Future<void> _play({double? rate}) async {
    final TeachingResult? r = _result;
    if (r == null || r.translation.isEmpty) return;
    _breakingDown = false;
    final double rt = rate ?? _speeds[_speedIdx].$1;
    final List<String> units = _units ?? syllabify(r.translation, _theirLang);
    _tts.stop();
    _hi.stop();
    // EXACT per-unit timepoints (Google SSML marks) keep the highlight locked to
    // the audio — used for EVERY language now: word-level units mean the marks
    // fall on word gaps (Thai/CJK too), so the voice still reads naturally and
    // the highlight can't race ahead. Falls back to an estimate only if the
    // markable synth fails.
    MarkedSpeech? marked = await _cloudTts.prepareMarked(units, _theirLang,
        voiceGender: genderToString(_gender), rate: rt);
    // No timepoint voice for this gender (e.g. male Thai) → correct-gender
    // natural voice with a duration-proportional highlight.
    marked ??= await _cloudTts.prepareTimed(units, _theirLang,
        voiceGender: genderToString(_gender), rate: rt);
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
        .speak(r.translation, _theirLang,
            voiceGender: genderToString(_gender), rate: rt)
        .listen(_hi.onEvent, onError: (_) => _hi.stop(), onDone: _hi.stop);
  }

  /// Tap-cycle the playback speed (1× → ¾× → ½× → ⅓×). Only SETS the speed — it
  /// does NOT play; the next "Hear it" tap plays at the chosen speed.
  static const List<(double, String)> _speeds = [
    (1.0, '1×'),
    (0.75, '¾×'),
    (0.5, '½×'),
    (0.35, '⅓×'),
  ];
  int _speedIdx = 0; // start at normal speed

  void _cycleSpeed() {
    setState(() => _speedIdx = (_speedIdx + 1) % _speeds.length);
  }

  /// Speak the phrase broken into pieces — word-by-word where the language uses
  /// spaces, otherwise syllable-ish (grapheme clusters), with a gap between each.
  Future<void> _breakDown() async {
    final TeachingResult? r = _result;
    if (r == null || r.translation.isEmpty) return;
    // Same units the highlight uses, so each lights up as it's spoken.
    final List<String> units = _units ?? syllabify(r.translation.trim(), _theirLang);
    _tts.stop();
    setState(() => _breakingDown = true);
    final bool perChar = perCharLang(_theirLang);
    for (int i = 0; i < units.length; i++) {
      if (!mounted || !_breakingDown) break;
      _hi.setActiveIndex(i);
      // Speak the unit WITHOUT its punctuation — a trailing "?" would be read
      // aloud as a word ("point d'interrogation") by some voices.
      final String say = sayableUnit(units[i]);
      if (say.isEmpty) continue;
      try {
        // Word langs: marked voice (matches "Hear it"). Per-char langs: natural
        // synthesis (marks would read letter-by-letter).
        MarkedSpeech? m;
        if (!perChar) {
          m = await _cloudTts.prepareMarked(<String>[say], _theirLang,
              voiceGender: genderToString(_gender), rate: 0.7);
          if (!mounted || !_breakingDown) break;
        }
        if (m != null) {
          await _cloudTts.playFile(m.path).drain<void>();
        } else {
          await _tts
              .speak(say, _theirLang,
                  voiceGender: genderToString(_gender), rate: 0.7)
              .drain<void>();
        }
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 280));
    }
    _hi.stop();
    if (mounted) setState(() => _breakingDown = false);
  }

  void _openPractice() {
    Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => PracticeScreen(prefs: widget.prefs)));
  }

  /// A compact playback button: icon stacked over a single-line label, so the
  /// words always read cleanly (no awkward wrapping) in a tight 3-up row.
  Widget _playBtn(IconData icon, String label, VoidCallback onTap,
      {Color? iconColor}) {
    final Color ic = iconColor ?? T.fg(_c);
    return Expanded(
      child: Material(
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
      ),
    );
  }

  void _swapLangs() {
    setState(() {
      final String tmp = _myLang;
      _myLang = _theirLang;
      _theirLang = tmp;
      _result = null;
      _heard = '';
    });
  }

  Future<void> _pickLang({required bool mine}) async {
    final String? code = await takiLanguageSheet(context,
        current: mine ? _myLang : _theirLang,
        accent: _c,
        title: mine ? tr('lrn_youSpeak') : tr('lrn_youWantToLearn'));
    if (code == null || !mounted) return;
    setState(() {
      if (mine) {
        _myLang = code;
        if (_theirLang == code) _theirLang = widget.theirLang;
      } else {
        _theirLang = code;
        if (_myLang == code) _myLang = widget.myLang;
      }
      _result = null;
      _heard = '';
    });
  }

  @override
  Widget build(BuildContext context) {
    final Color on = T.on(_c);
    return TakiFrame(
      color: _c,
      title: tr('fn_learn'),
      // Mic-live indicator (compliance) — this screen only recolored a button.
      recording: _listening,
      trailing: InkWell(
        onTap: _result == null ? null : _bookmark,
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.all(6),
          child: Icon(
              _bookmarked ? Icons.bookmark_rounded : Icons.bookmark_border_rounded,
              color: _result == null ? T.subtext : on,
              size: 30),
        ),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              decoration: BoxDecoration(
                color: T.surface,
                borderRadius: BorderRadius.circular(T.rCard),
                border: Border.all(color: _c, width: 1.5),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: InkWell(
                      onTap: () => _pickLang(mine: true),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        child: Text(
                            trv('lrn_sayLang', {'lang': languageLabel(_myLang)}),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontFamily: 'Sora',
                                color: T.text,
                                fontSize: 16,
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: _listening ? null : _swapLangs,
                    borderRadius: BorderRadius.circular(20),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(Icons.swap_horiz_rounded, color: T.fg(_c), size: 26),
                    ),
                  ),
                  Expanded(
                    child: InkWell(
                      onTap: () => _pickLang(mine: false),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        child: Text(
                            trv('lrn_learnLang',
                                {'lang': languageLabel(_theirLang)}),
                            textAlign: TextAlign.center,
                            style: TextStyle(
                                fontFamily: 'Sora',
                                color: T.text,
                                fontSize: 16,
                                fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _thinking
                  ? Center(child: CircularProgressIndicator(color: _c))
                  : _error != null
                      ? Center(
                          child: Text(_error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: T.recText)))
                      : _result != null
                          ? _Lesson(
                              heard: _heard,
                              result: _result!,
                              controller: _hi,
                              lang: _theirLang,
                              color: _c,
                              units: _units)
                          : Center(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 20),
                                    child: Text(
                                        _heard.isEmpty
                                            ? trv('lrn_tapSayPhrase',
                                                {'lang': languageLabel(_myLang)})
                                            : trv('lrn_youSaid',
                                                {'text': _heard}),
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                            color: T.subtext,
                                            fontSize: 16,
                                            height: 1.4)),
                                  ),
                                  if (_heard.isEmpty) ...[
                                    const SizedBox(height: 24),
                                    SizedBox(
                                      width: 260,
                                      child: TakiButton(
                                        color: _c,
                                        icon: Icons.school_rounded,
                                        label: tr('lrn_practiceSaved'),
                                        onTap: _openPractice,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
            ),
            const SizedBox(height: 10),
            if (_result != null) ...[
              Row(
                children: [
                  _playBtn(Icons.volume_up_rounded, tr('lrn_hearIt'),
                      () => _play()),
                  const SizedBox(width: 10),
                  _playBtn(
                      Icons.slow_motion_video_rounded,
                      trv('lrn_speed', {'x': _speeds[_speedIdx].$2}),
                      _cycleSpeed),
                  const SizedBox(width: 10),
                  _playBtn(
                    _breakingDown
                        ? Icons.stop_rounded
                        : Icons.format_list_numbered_rounded,
                    _breakingDown ? tr('stop') : tr('lrn_breakItUp'),
                    _breakingDown
                        ? () => setState(() => _breakingDown = false)
                        : _breakDown,
                    iconColor: _breakingDown ? T.recDot : T.fg(_c),
                  ),
                ],
              ),
              const SizedBox(height: 10),
            ],
            TakiButton(
              color: _listening ? T.recDot : _c,
              icon: _listening ? Icons.stop_rounded : Icons.mic_rounded,
              label: _listening ? tr('stop') : tr('lrn_sayAPhrase'),
              onTap: _toggleListen,
            ),
          ],
        ),
      ),
    );
  }
}

class _Lesson extends StatelessWidget {
  const _Lesson({
    required this.heard,
    required this.result,
    required this.controller,
    required this.lang,
    required this.color,
    this.units,
  });
  final String heard;
  final TeachingResult result;
  final SpeechHighlightController controller;
  final String lang;
  final Color color;
  final List<String>? units;

  @override
  Widget build(BuildContext context) {
    final String tag = result.source == 'phrasebook'
        ? tr('lrn_tagVerified')
        : result.source == 'gemini'
            ? tr('lrn_tagAiGuide')
            : tr('lrn_tagTranslation');
    return ListView(
      children: [
        Container(
          decoration: BoxDecoration(
            color: T.surface,
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(color: color, width: 1.5),
          ),
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (heard.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(heard,
                      style: TextStyle(color: T.subtext, fontSize: 13)),
                ),
              SpokenText(
                  text: result.translation,
                  lang: lang,
                  controller: controller,
                  units: units,
                  accent: color,
                  fontSize: 26),
              if (result.pronunciation.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.10),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(result.pronunciation,
                      style: TextStyle(
                          color: T.on(color),
                          fontSize: 16,
                          fontWeight: FontWeight.w700)),
                ),
              ],
              if (result.tip.isNotEmpty) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.lightbulb_rounded, color: T.fg(color), size: 18),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(result.tip,
                          style: TextStyle(
                              color: T.text, fontSize: 13, height: 1.5)),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(tag,
                      style: TextStyle(
                          color: T.on(color),
                          fontSize: 11,
                          fontWeight: FontWeight.w700)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}