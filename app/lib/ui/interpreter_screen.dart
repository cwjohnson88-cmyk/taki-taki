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
import '../pipeline/adapters/streaming_mic_recognizer.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/translator.dart';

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

  late final StreamingMicRecognizer _mic = StreamingMicRecognizer(
    () => widget.prefs.googleApiKey,
    profanityFilter: false,
  )..allowBluetoothMic = false; // phone mic → earbuds stay A2DP stereo (pannable)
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
  String? _lockedLang; // null = Auto-detect between A and B
  String _primaryLang = ''; // language the recognition is currently tuned to
  String _partial = '';
  final List<_Line> _lines = <_Line>[];
  final ScrollController _scroll = ScrollController();

  StreamSubscription<SttPhrase>? _sub;
  final List<_Utt> _queue = <_Utt>[];
  bool _speaking = false;
  DateTime _muteUntil = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _watchdog;

  /// Recovers from a session primed for the wrong language. Every speech partial
  /// resets it; if NO recognition activity arrives for [_kStuck] (someone is
  /// talking but the session, tuned to the other language, hears nothing — common
  /// for very different scripts like Thai), swap the primary to the other
  /// language. During silence it harmlessly toggles which language leads.
  static const Duration _kStuck = Duration(seconds: 6);

  void _armWatchdog() {
    _watchdog?.cancel();
    if (!_running || _lockedLang != null) return;
    _watchdog = Timer(_kStuck, () {
      if (_running && _lockedLang == null && !_speaking) {
        _retune(_otherOf(_primaryLang));
      }
    });
  }

  @override
  void dispose() {
    _running = false;
    _watchdog?.cancel();
    _sub?.cancel();
    _mic.dispose();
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
      _watchdog?.cancel();
      _sub?.cancel();
      _mic.stop();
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
    _primaryLang = _lockedLang ?? _langA;
    _mic.autoLanguages = _lockedLang != null
        ? const <String>[]
        : <String>[languageFor(_otherOf(_primaryLang)).sttLocale.replaceAll('_', '-')];
    _sub = _mic.start(_primaryLang).listen(
      (SttPhrase p) {
        if (!_running) return;
        if (_speaking || DateTime.now().isBefore(_muteUntil)) return;
        if (p.isFinal) {
          if (mounted) setState(() => _partial = '');
          final String? detected =
              p.languageCode.isEmpty ? null : appCodeForStt(p.languageCode);
          final String t = p.text.trim();
          if (t.isEmpty) {
            if (_running && _lockedLang == null) {
              _retune(_otherOf(_primaryLang));
            }
            return;
          }
          unawaited(() async {
            // Resolve the language from the recognized TEXT, not Google's session
            // label — the label is biased toward whatever the session is primed
            // for, which mislabels (e.g. English heard as the primed Spanish/Thai
            // → spoken back into the wrong ear). The text content is reliable.
            final String src = await _resolveSrc(t, detected);
            if (!_running) return;
            // Turn-based: after each turn, re-tune to the OTHER person's language
            // (they speak next) on a fresh session — sidesteps Google's lock.
            if (_lockedLang == null) _retune(_otherOf(src));
            await _handle(t, src);
          }());
        } else {
          _armWatchdog(); // speech activity — not stuck
          if (mounted) setState(() => _partial = p.text);
        }
      },
      onError: (Object e) => debugPrint('[interp] $e'),
    );
    _armWatchdog();
  }

  /// Re-tune recognition to [lang] (fresh recognition, mic keeps running).
  void _retune(String lang) {
    _primaryLang = lang;
    _mic.autoLanguages = <String>[
      languageFor(_otherOf(lang)).sttLocale.replaceAll('_', '-')
    ];
    _mic.restartRecognition(lang: lang);
    _armWatchdog();
  }

  String _otherOf(String lang) =>
      languageFor(lang).mtCode == languageFor(_langA).mtCode ? _langB : _langA;

  String _baseMt(String lang) =>
      languageFor(lang).mtCode.split('-').first.toLowerCase();

  /// The real source language of [text]: identify it from the text content
  /// (reliable across the shared-alphabet and primed-wrong cases), only falling
  /// back to the STT session label if ID is undetermined or off-pair.
  Future<String> _resolveSrc(String text, String? sttDetected) async {
    if (_lockedLang != null) return _lockedLang!;
    final String? id = await _langId.of(text);
    if (id != null) {
      final String base = id.split('-').first.toLowerCase();
      if (base == _baseMt(_langA)) return _langA;
      if (base == _baseMt(_langB)) return _langB;
    }
    return _srcLang(sttDetected);
  }

  /// Which of the two languages this utterance is (locked, detected, or fall back
  /// to the tuned primary).
  String _srcLang(String? detected) {
    if (_lockedLang != null) return _lockedLang!;
    if (detected != null) {
      if (languageFor(detected).mtCode == languageFor(_langA).mtCode) return _langA;
      if (languageFor(detected).mtCode == languageFor(_langB).mtCode) return _langB;
    }
    return _primaryLang;
  }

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
    _watchdog?.cancel(); // mic muted while speaking → no partials to reset it
    _mic.muted = true; // don't transcribe our own output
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
      if (!_speaking) {
        _mic.muted = false;
        _armWatchdog(); // resume stuck-detection now that we're listening again
      }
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

  Future<void> _setLocked(String? code) async {
    if (_lockedLang == code) return;
    final bool wasRunning = _running;
    if (wasRunning) {
      _running = false;
      _sub?.cancel();
      await _mic.stop();
      _tts.stop();
      _queue.clear();
      _speaking = false;
    }
    setState(() => _lockedLang = code);
    if (wasRunning) {
      setState(() => _running = true);
      _start();
    }
  }

  Future<void> _swapEars() async {
    final bool wasRunning = _running;
    if (wasRunning) {
      _running = false;
      _sub?.cancel();
      await _mic.stop();
      _tts.stop();
      _queue.clear();
      _speaking = false;
    }
    setState(() {
      final String t = _langA;
      _langA = _langB;
      _langB = t;
      if (_lockedLang != null) _lockedLang = _otherOf(_lockedLang!);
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
      _sub?.cancel();
      await _mic.stop();
      _tts.stop();
      _queue.clear();
      _speaking = false;
    }
    setState(() {
      if (left) {
        _langA = code;
        if (_langB == code) _langB = widget.langB;
      } else {
        _langB = code;
        if (_langA == code) _langA = widget.langA;
      }
      _lockedLang = null;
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
    return SizedBox(
      height: 46,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          _chip('Auto', _lockedLang == null, () => _setLocked(null)),
          _chip(languageName(_langA), _lockedLang == _langA,
              () => _setLocked(_langA)),
          _chip(languageName(_langB), _lockedLang == _langB,
              () => _setLocked(_langB)),
        ],
      ),
    );
  }

  Widget _chip(String label, bool active, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.only(right: 8, top: 7, bottom: 7),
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
          child: Text(label,
              style: TextStyle(
                  color: active ? K.navy : K.cream,
                  fontSize: 16,
                  fontWeight: FontWeight.w700)),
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
