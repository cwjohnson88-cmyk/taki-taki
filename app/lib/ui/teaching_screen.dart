/// Teaching / Practice mode: say a phrase in your language and learn to say it
/// in the target language — the translation, pronunciation (with tone), a tip,
/// and hear it spoken in your own gender's voice so you can mimic it.
library;

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../languages.dart';
import '../phrasebook/phrasebook.dart';
import '../phrasebook/thai_gender.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/adapters/platform_speech_recognizer.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/speech_recognizer.dart';
import '../pipeline/synthesizer.dart';
import '../teaching/teacher.dart';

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
  final SpeechRecognizer _recognizer = PlatformSpeechRecognizer();
  late final Synthesizer _tts = HybridSynthesizer(
    GoogleCloudTts(() => widget.prefs.googleApiKey),
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty,
  );
  late final Teacher _teacher = Teacher(
    () => widget.prefs.geminiApiKey,
    () => widget.prefs.googleApiKey,
    widget.phrasebook,
  );

  bool _listening = false;
  bool _thinking = false;
  String _heard = '';
  TeachingResult? _result;
  String? _error;

  Gender get _gender => genderFromString(widget.prefs.ownerGender);

  @override
  void dispose() {
    _recognizer.cancel();
    _tts.stop();
    super.dispose();
  }

  Future<void> _listen() async {
    setState(() {
      _listening = true;
      _heard = '';
      _result = null;
      _error = null;
    });
    _recognizer.start(widget.myLang).listen((AsrEvent e) {
      switch (e) {
        case AsrPartial(:final text):
          setState(() => _heard = text);
        case AsrFinal(:final text):
          _onHeard(text);
      }
    }, onError: (Object e) {
      setState(() {
        _listening = false;
        _error = 'Could not hear you: $e';
      });
    });
  }

  Future<void> _stopListen() => _recognizer.finish();

  Future<void> _onHeard(String text) async {
    setState(() {
      _listening = false;
      _heard = text;
      _thinking = text.trim().isNotEmpty;
    });
    if (text.trim().isEmpty) return;
    final TeachingResult r =
        await _teacher.teach(text, widget.myLang, widget.theirLang, _gender);
    if (!mounted) return;
    setState(() {
      _thinking = false;
      _result = r;
    });
    _play();
  }

  void _play() {
    final TeachingResult? r = _result;
    if (r == null || r.translation.isEmpty) return;
    _tts.stop();
    _tts
        .speak(r.translation, widget.theirLang,
            voiceGender: genderToString(_gender))
        .listen((_) {}, onError: (_) {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
          title: Text('Learn ${languageName(widget.theirLang)}')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Say it in ${languageName(widget.myLang)} → learn to say it in '
              '${languageName(widget.theirLang)}',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _listening ? _stopListen : _listen,
              icon: Icon(_listening ? Icons.stop : Icons.mic),
              label: Text(_listening ? 'Stop' : 'Listen'),
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(56)),
            ),
            if (_heard.isNotEmpty) ...[
              const SizedBox(height: 16),
              Text('You said: $_heard',
                  style: Theme.of(context).textTheme.bodyLarge),
            ],
            if (_thinking)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            if (_result != null) ...[
              const SizedBox(height: 16),
              Expanded(child: _Lesson(result: _result!, onPlay: _play)),
            ],
          ],
        ),
      ),
    );
  }
}

class _Lesson extends StatelessWidget {
  const _Lesson({required this.result, required this.onPlay});
  final TeachingResult result;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    return ListView(
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  result.translation,
                  style: const TextStyle(
                      fontSize: 28, fontWeight: FontWeight.bold),
                ),
                if (result.pronunciation.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('Pronunciation',
                      style: Theme.of(context).textTheme.labelMedium),
                  SelectableText(
                    result.pronunciation,
                    style: const TextStyle(
                        fontSize: 18, fontStyle: FontStyle.italic),
                  ),
                ],
                if (result.tip.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('Tip', style: Theme.of(context).textTheme.labelMedium),
                  Text(result.tip),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: onPlay,
                      icon: const Icon(Icons.volume_up),
                      label: const Text('Play again'),
                    ),
                    const Spacer(),
                    Chip(
                      label: Text(result.source == 'phrasebook'
                          ? 'verified'
                          : result.source == 'gemini'
                              ? 'AI guide'
                              : 'translation'),
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
