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

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../app_prefs.dart';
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
      _speakQueue.clear();
      _speaking = false;
      setState(() => _partial = '');
    } else {
      setState(() => _running = true);
      _cycle();
    }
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
      debugPrint('[ambient] translate failed: $e');
      if (mounted) setState(() => line.translation = '(translation failed)');
      return;
    }
    if (_readAloud && translation.isNotEmpty && _running) {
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
    final String? picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final AppLanguage l in kSupportedLanguages)
              ListTile(
                title: Text(l.name),
                trailing: l.code == _source ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(ctx, l.code),
              ),
          ],
        ),
      ),
    );
    if (picked != null && picked != _source) {
      setState(() => _source = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Listen / overhear'),
        actions: [
          IconButton(
            tooltip: _readAloud ? 'Speaking in earbuds' : 'Subtitles only',
            icon: Icon(_readAloud ? Icons.headset_mic : Icons.subtitles),
            onPressed: () {
              setState(() => _readAloud = !_readAloud);
              if (!_readAloud) _synth.stop();
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: OutlinedButton.icon(
              onPressed: _pickSource,
              icon: const Icon(Icons.hearing),
              label: Text(
                  'Hearing: ${languageName(_source)}  →  ${languageName(widget.targetLang)}'),
            ),
          ),
          if (_partial.isNotEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
              child: Text('🎙  $_partial',
                  style: TextStyle(color: Theme.of(context).colorScheme.outline)),
            ),
          Expanded(
            child: _lines.isEmpty
                ? Center(
                    child: Text(
                      _running
                          ? 'Listening…'
                          : 'Tap Start, then point the phone at the source.',
                      style:
                          TextStyle(color: Theme.of(context).colorScheme.outline),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.all(16),
                    itemCount: _lines.length,
                    itemBuilder: (_, i) {
                      final _Line l = _lines[i];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(l.translation,
                                style: const TextStyle(
                                    fontSize: 20, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 2),
                            Text(l.source,
                                style: TextStyle(
                                    fontSize: 13,
                                    color:
                                        Theme.of(context).colorScheme.outline)),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _toggle,
        icon: Icon(_running ? Icons.stop : Icons.hearing),
        label: Text(_running ? 'Stop' : 'Start'),
      ),
    );
  }
}
