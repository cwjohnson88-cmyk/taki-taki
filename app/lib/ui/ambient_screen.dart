/// Listen / "Overhear" mode: listen to speech around you (a phrase someone says,
/// an announcement) and translate it — one clean bubble per utterance, and
/// optionally spoken into your earbuds.
///
/// Robust one-utterance cycle: listen for ONE utterance → translate → (if
/// read-aloud) speak it → listen again. Exactly one bubble is shown per thing
/// said; the recognizer ends each utterance on a short pause, and empty/silence
/// results add nothing. The mic is only on during the listen phase (half-duplex),
/// so the spoken read-out can't feed back in and produce gibberish.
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
  // One utterance at a time: the recognizer finalizes on a short pause, so each
  // thing said becomes exactly one line. (Cloud translation/voices still apply.)
  final SpeechRecognizer _recognizer =
      PlatformSpeechRecognizer(pauseFor: const Duration(milliseconds: 700));
  StreamSubscription<AsrEvent>? _sub;
  late final Translator _translator = HybridTranslator(
    GoogleCloudTranslator(() => widget.prefs.googleApiKey),
    OfflineTranslator(),
    (_) => widget.prefs.googleApiKey.isNotEmpty,
  );
  late final Synthesizer _synth = HybridSynthesizer(
    GoogleCloudTts(() => widget.prefs.googleApiKey),
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty,
  );
  final ScrollController _scroll = ScrollController();

  late String _source = widget.sourceLang;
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

  @override
  void dispose() {
    _running = false;
    _sub?.cancel();
    _recognizer.cancel();
    _synth.stop();
    _scroll.dispose();
    super.dispose();
  }

  void _toggle() {
    if (_running) {
      setState(() => _running = false);
      _sub?.cancel();
      _recognizer.cancel();
      _synth.stop();
      setState(() => _partial = '');
    } else {
      setState(() => _running = true);
      _cycle();
    }
  }

  /// Listen → translate → (read-aloud) speak → listen again. One bubble per
  /// utterance; the read-out is awaited so the mic is off while we speak.
  Future<void> _cycle() async {
    while (_running) {
      final String heard = await _listenOnce();
      if (!_running) break;
      final String t = heard.trim();
      if (t.isNotEmpty) {
        await _handle(t);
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
          debugPrint('[listen] recognizer error: $e');
          if (!c.isCompleted) c.complete(result);
        },
        onDone: () {
          if (!c.isCompleted) c.complete(result);
        },
      );
    } catch (e) {
      debugPrint('[listen] start failed: $e');
      if (!c.isCompleted) c.complete('');
    }
    final String out = await c.future
        .timeout(const Duration(seconds: 30), onTimeout: () => result);
    await _sub?.cancel();
    _sub = null;
    if (mounted) setState(() => _partial = '');
    return out;
  }

  /// Add ONE line for this utterance, translate it in place, then (if read-aloud)
  /// speak it — awaited, so listening doesn't resume until the read-out is done.
  Future<void> _handle(String text) async {
    final Stopwatch sw = Stopwatch()..start();
    final _Line line = _Line(text, '…');
    if (mounted) setState(() => _lines.add(line));
    _autoScroll();
    String translation = '';
    try {
      await for (final MtEvent e
          in _translator.translate(text, _source, widget.targetLang)) {
        if (e is MtFinal) {
          translation = e.text;
          if (mounted) setState(() => line.translation = e.text);
          _autoScroll();
        }
      }
    } catch (e) {
      debugPrint('[listen] translate failed: $e');
      if (mounted) setState(() => line.translation = '(translation failed)');
      return;
    }
    debugPrint('[listen] tr ${sw.elapsedMilliseconds}ms "$text" -> "$translation"');
    if (_readAloud && translation.isNotEmpty && _running) {
      await _speak(translation);
    }
  }

  Future<void> _speak(String text) async {
    final Completer<void> done = Completer<void>();
    final StreamSubscription<SynthEvent> s =
        _synth.speak(text, widget.targetLang).listen(
      (SynthEvent e) {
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
    await done.future.timeout(const Duration(seconds: 25), onTimeout: () {});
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
        await _recognizer.cancel();
      }
      setState(() => _source = picked);
      if (wasRunning) {
        setState(() => _running = true);
        _cycle();
      }
    }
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
            child: InkWell(
              onTap: _pickSource,
              borderRadius: BorderRadius.circular(K.rPill),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                decoration: BoxDecoration(
                  color: K.cream,
                  borderRadius: BorderRadius.circular(K.rPill),
                  border: Border.all(color: K.gold, width: K.pillBorder),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.hearing, color: K.blue, size: 20),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                          'Hearing ${languageName(_source)}  →  ${languageName(widget.targetLang)}',
                          style: const TextStyle(
                              color: K.navy,
                              fontSize: 16,
                              fontWeight: FontWeight.w600)),
                    ),
                  ],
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
