/// Teaching / Practice mode: say a phrase in your language and learn to say it
/// in the target language — the translation, pronunciation (with tone), a tip,
/// and hear it spoken in your own gender's voice so you can mimic it.
library;

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../brand.dart';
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
    return KFrame(
      title: 'Learn',
      onBack: () => Navigator.of(context).pop(),
      trailing: const Icon(Icons.bookmark_border, color: K.gold, size: 24),
      body: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
              decoration: BoxDecoration(
                color: K.cream,
                borderRadius: BorderRadius.circular(K.rPill),
                border: Border.all(color: K.gold, width: K.pillBorder),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text('Say ${languageName(widget.myLang)}',
                      style: const TextStyle(
                          color: K.navy, fontSize: 16, fontWeight: FontWeight.w600)),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 10),
                    child: Icon(Icons.arrow_forward, color: K.gold, size: 18),
                  ),
                  Text('Learn ${languageName(widget.theirLang)}',
                      style: const TextStyle(
                          color: K.navy, fontSize: 16, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _thinking
                  ? const Center(child: CircularProgressIndicator(color: K.gold))
                  : _error != null
                      ? Center(
                          child: Text(_error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: K.stop)))
                      : _result != null
                          ? _Lesson(heard: _heard, result: _result!)
                          : Center(
                              child: Text(
                                  _heard.isEmpty
                                      ? 'Tap "Say a phrase" and speak in ${languageName(widget.myLang)}.'
                                      : 'You said: $_heard',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                      color: K.navyMuted, fontSize: 15)),
                            ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: KActionButton(
                    icon: Icons.volume_up,
                    label: 'Hear it',
                    thick: false,
                    onTap: _result != null ? _play : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: KActionButton(
                    icon: _listening ? Icons.stop : Icons.mic,
                    iconColor: _listening ? K.stop : K.blue,
                    label: _listening ? 'Stop' : 'Say a phrase',
                    onTap: _listening ? _stopListen : _listen,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Lesson extends StatelessWidget {
  const _Lesson({required this.heard, required this.result});
  final String heard;
  final TeachingResult result;

  @override
  Widget build(BuildContext context) {
    final String tag = result.source == 'phrasebook'
        ? 'verified'
        : result.source == 'gemini'
            ? 'AI guide'
            : 'translation';
    return ListView(
      children: [
        Container(
          decoration: BoxDecoration(
            color: K.cream,
            borderRadius: BorderRadius.circular(K.rBox),
            border: Border.all(color: K.gold, width: K.boxBorder),
          ),
          padding: const EdgeInsets.all(15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (heard.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(heard,
                      style: const TextStyle(color: K.creamMuted, fontSize: 13)),
                ),
              SelectableText(result.translation,
                  style: const TextStyle(
                      color: K.navy, fontSize: 23, fontWeight: FontWeight.w600)),
              if (result.pronunciation.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEADFBF),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: SelectableText(result.pronunciation,
                      style: const TextStyle(
                          color: K.blue, fontSize: 16, fontWeight: FontWeight.w600)),
                ),
              ],
              if (result.tip.isNotEmpty) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Icon(Icons.lightbulb_outline, color: K.gold, size: 17),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(result.tip,
                          style: const TextStyle(
                              color: K.navy, fontSize: 13, height: 1.5)),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: K.navy,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(tag,
                      style: const TextStyle(color: K.gold, fontSize: 11)),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
