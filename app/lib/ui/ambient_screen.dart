/// Ambient / "Overhear" mode: listen continuously to speech around you (TV,
/// radio, an announcement) and stream translated subtitles in near-real-time.
///
/// One-directional and continuous: the platform recognizer auto-ends on each
/// pause, so we re-arm it in a loop. Each recognized chunk is translated (cloud
/// for speed/quality, ML Kit offline) and appended to a scrolling transcript.
/// Display-first — no TTS read-out (it would overlap the source audio and feed
/// back into the mic).
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../languages.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
import '../pipeline/adapters/hybrid_translator.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/adapters/platform_speech_recognizer.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/speech_recognizer.dart';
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
  final String sourceLang; // the language you're hearing
  final String targetLang; // your language

  @override
  State<AmbientScreen> createState() => _AmbientScreenState();
}

class _AmbientScreenState extends State<AmbientScreen> {
  final SpeechRecognizer _recognizer = PlatformSpeechRecognizer();
  late final Translator _translator = HybridTranslator(
    GoogleCloudTranslator(() => widget.prefs.googleApiKey),
    OfflineTranslator(),
    (_) => widget.prefs.googleApiKey.isNotEmpty,
  );
  final ScrollController _scroll = ScrollController();

  late String _source = widget.sourceLang;
  bool _running = false;
  String _partial = '';
  final List<_Line> _lines = [];
  StreamSubscription<AsrEvent>? _sub;

  @override
  void dispose() {
    _running = false;
    _sub?.cancel();
    _recognizer.cancel();
    _scroll.dispose();
    super.dispose();
  }

  void _toggle() {
    if (_running) {
      _running = false;
      _sub?.cancel();
      _recognizer.cancel();
      setState(() => _partial = '');
    } else {
      setState(() => _running = true);
      _listenLoop();
    }
  }

  void _listenLoop() {
    if (!_running) return;
    _sub = _recognizer.start(_source).listen(
      (AsrEvent e) {
        switch (e) {
          case AsrPartial(:final text):
            setState(() => _partial = text);
          case AsrFinal(:final text):
            _onChunk(text);
        }
      },
      onError: (_) => _rearm(),
      onDone: _rearm,
    );
  }

  void _rearm() {
    // The recognizer stops on each pause; restart it after a short beat so
    // listening feels continuous.
    if (!_running) return;
    Future<void>.delayed(const Duration(milliseconds: 250), () {
      if (_running) _listenLoop();
    });
  }

  Future<void> _onChunk(String text) async {
    final String t = text.trim();
    if (t.isEmpty) return;
    final _Line line = _Line(t, '…');
    setState(() {
      _lines.add(line);
      _partial = '';
    });
    _autoScroll();
    try {
      await for (final MtEvent e
          in _translator.translate(t, _source, widget.targetLang)) {
        if (e is MtFinal) {
          if (!mounted) return;
          setState(() => line.translation = e.text);
          _autoScroll();
        }
      }
    } catch (_) {
      if (mounted) setState(() => line.translation = '(translation failed)');
    }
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
      final bool wasRunning = _running;
      _running = false;
      _sub?.cancel();
      await _recognizer.cancel();
      setState(() => _source = picked);
      if (wasRunning) {
        setState(() => _running = true);
        _listenLoop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Listen / overhear')),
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
                      style: TextStyle(color: Theme.of(context).colorScheme.outline),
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
                                    color: Theme.of(context).colorScheme.outline)),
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
