/// Practice — flashcard quiz over your saved study phrases. For each card: see
/// the phrase in your language, try to recall it, reveal the answer, hear it
/// (normal or slow), optionally say it back to self-check, then mark Got it /
/// Again. Pulls live from the on-device SavedStore.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../brand.dart';
import '../languages.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/adapters/platform_speech_recognizer.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/speech_recognizer.dart';
import '../pipeline/synthesizer.dart';
import '../saved/saved_store.dart';

class PracticeScreen extends StatefulWidget {
  const PracticeScreen({super.key, required this.prefs});
  final AppPrefs prefs;

  @override
  State<PracticeScreen> createState() => _PracticeScreenState();
}

class _PracticeScreenState extends State<PracticeScreen> {
  late final Synthesizer _tts = HybridSynthesizer(
    GoogleCloudTts(() => widget.prefs.googleApiKey,
        gain: () => widget.prefs.volumeBoost),
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty,
  );
  final SpeechRecognizer _recognizer = PlatformSpeechRecognizer();

  bool _loading = true;
  int _total = 0;
  int _gotItCount = 0;
  final List<Map<String, dynamic>> _queue = [];
  bool _revealed = false;

  // Say-it self-check.
  bool _listening = false;
  String _said = '';
  String _lastPartial = '';
  bool _turnDone = false;
  StreamSubscription<AsrEvent>? _asrSub;
  Timer? _watchdog;

  Map<String, dynamic>? get _current => _queue.isEmpty ? null : _queue.first;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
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
    });
  }

  @override
  void dispose() {
    _watchdog?.cancel();
    _asrSub?.cancel();
    _recognizer.cancel();
    _tts.stop();
    super.dispose();
  }

  String _gender() => widget.prefs.ownerGender;

  void _play({bool slow = false}) {
    final Map<String, dynamic>? c = _current;
    if (c == null) return;
    final String text = (c['translation'] ?? '') as String;
    if (text.isEmpty) return;
    _tts.stop();
    _tts
        .speak(text, (c['tgt'] ?? 'en') as String,
            voiceGender: _gender(), rate: slow ? 0.6 : 1.0)
        .listen((_) {}, onError: (_) {});
  }

  void _reveal() {
    setState(() => _revealed = true);
    _play();
  }

  void _next({required bool gotIt}) {
    _stopSayNow();
    setState(() {
      final Map<String, dynamic> c = _queue.removeAt(0);
      if (gotIt) {
        _gotItCount++;
      } else {
        _queue.add(c); // try again later this round
      }
      _revealed = false;
      _said = '';
    });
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
    });
    _asrSub = _recognizer.start((c['tgt'] ?? 'en') as String).listen(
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
    _recognizer.finish();
    final String fallback = _lastPartial;
    Timer(const Duration(milliseconds: 1200), () {
      if (!_turnDone) _finishSay(fallback);
    });
  }

  void _stopSayNow() {
    _turnDone = true;
    _watchdog?.cancel();
    _asrSub?.cancel();
    _recognizer.cancel();
    if (_listening && mounted) setState(() => _listening = false);
  }

  void _finishSay(String text) {
    if (_turnDone) return;
    _turnDone = true;
    _watchdog?.cancel();
    _asrSub?.cancel();
    if (mounted) {
      setState(() {
        _listening = false;
        _said = text.trim();
      });
    }
  }

  /// Loose comparison: ignore case, spaces, and punctuation.
  bool _matches(String a, String b) {
    String norm(String s) => s
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\p{P}]', unicode: true), '');
    final String x = norm(a);
    final String y = norm(b);
    if (x.isEmpty || y.isEmpty) return false;
    return x == y || x.contains(y) || y.contains(x);
  }

  @override
  Widget build(BuildContext context) {
    return KFrame(
      title: 'Practice',
      onBack: () => Navigator.of(context).pop(),
      trailing: _total == 0
          ? null
          : Padding(
              padding: const EdgeInsets.only(right: 2),
              child: Text('$_gotItCount/$_total',
                  style: const TextStyle(
                      color: K.gold, fontSize: 15, fontWeight: FontWeight.w600)),
            ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: K.gold))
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
              const Icon(Icons.lightbulb_outline, color: K.navyMuted, size: 56),
              const SizedBox(height: 16),
              const Text(
                  'No saved phrases to practice yet.\nSave some from Learn first (tap the bookmark).',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: K.navyMuted, fontSize: 16, height: 1.5)),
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
              const Icon(Icons.emoji_events, color: K.gold, size: 64),
              const SizedBox(height: 18),
              Text('You practiced all $_total phrases.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: K.cream, fontSize: 20, fontWeight: FontWeight.w600)),
              const SizedBox(height: 26),
              SizedBox(
                width: 220,
                child: KActionButton(
                  icon: Icons.refresh,
                  label: 'Practice again',
                  onTap: () {
                    setState(() => _loading = true);
                    _load();
                  },
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: 220,
                child: KActionButton(
                  icon: Icons.check,
                  label: 'Done',
                  thick: false,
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
          // Prompt card (always visible).
          Container(
            padding: const EdgeInsets.fromLTRB(18, 20, 18, 20),
            decoration: BoxDecoration(
              color: K.cream,
              borderRadius: BorderRadius.circular(K.rTile),
              border: Border.all(color: K.gold, width: K.pillBorder),
            ),
            child: Column(
              children: [
                Text('How do you say, in ${languageName(tgt)}:',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: K.creamMuted, fontSize: 14)),
                const SizedBox(height: 8),
                Text(prompt.isEmpty ? '(${languageName(src)} phrase)' : prompt,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: K.navy,
                        fontSize: 24,
                        fontWeight: FontWeight.w700)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: _revealed
                ? _answer(translation, pron, tip)
                : Center(
                    child: Text('Say it in your head, then reveal.',
                        style: const TextStyle(
                            color: K.navyMuted, fontSize: 16)),
                  ),
          ),
          const SizedBox(height: 10),
          if (!_revealed)
            KActionButton(
                icon: Icons.visibility, label: 'Reveal answer', onTap: _reveal)
          else ...[
            Row(
              children: [
                Expanded(
                  child: KActionButton(
                    icon: Icons.volume_up,
                    label: 'Hear it',
                    thick: false,
                    onTap: () => _play(),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KActionButton(
                    icon: Icons.slow_motion_video,
                    label: 'Slower',
                    thick: false,
                    onTap: () => _play(slow: true),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KActionButton(
                    icon: _listening ? Icons.stop : Icons.mic,
                    iconColor: _listening ? K.stop : K.blue,
                    label: _listening ? 'Stop' : 'Say it',
                    thick: false,
                    onTap: _toggleSay,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: KActionButton(
                    icon: Icons.replay,
                    label: 'Again',
                    thick: false,
                    background: K.cream,
                    onTap: () => _next(gotIt: false),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: KActionButton(
                    icon: Icons.check_circle,
                    label: 'Got it',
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

  Widget _answer(String translation, String pron, String tip) {
    final String said = _said.trim();
    final bool? ok = said.isEmpty ? null : _matches(said, translation);
    return ListView(
      children: [
        Text(translation,
            textAlign: TextAlign.center,
            style: const TextStyle(
                color: K.cream, fontSize: 30, fontWeight: FontWeight.w700)),
        if (pron.isNotEmpty) ...[
          const SizedBox(height: 12),
          Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: K.navyPanel,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: K.gold, width: K.boxBorder),
              ),
              child: Text(pron,
                  style: const TextStyle(
                      color: K.gold,
                      fontSize: 18,
                      fontWeight: FontWeight.w600)),
            ),
          ),
        ],
        if (tip.isNotEmpty) ...[
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(Icons.lightbulb, color: K.gold, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(tip,
                    style: const TextStyle(
                        color: K.navyMuted, fontSize: 15, height: 1.4)),
              ),
            ],
          ),
        ],
        if (said.isNotEmpty) ...[
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: K.navyPanel,
              borderRadius: BorderRadius.circular(K.rBox),
              border: Border.all(
                  color: ok == true ? const Color(0xFF5DCAA5) : K.gold,
                  width: K.boxBorder),
            ),
            child: Row(
              children: [
                Icon(ok == true ? Icons.check_circle : Icons.hearing,
                    color: ok == true ? const Color(0xFF5DCAA5) : K.gold,
                    size: 22),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(ok == true ? 'Sounds right!' : 'You said:',
                          style: const TextStyle(
                              color: K.creamMuted, fontSize: 13)),
                      const SizedBox(height: 2),
                      Text(said,
                          style: const TextStyle(
                              color: K.cream, fontSize: 17)),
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
