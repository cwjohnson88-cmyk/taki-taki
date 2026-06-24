/// Message — translate a message someone sent you. Paste (or type) foreign text,
/// translate it into your language, hear it read aloud, and save it. A later
/// addition will let you drop in a VOICE message (WhatsApp/Messenger/voicemail)
/// and transcribe + translate it the same way.
library;

import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_prefs.dart';
import '../brand.dart';
import '../languages.dart';
import '../pipeline/adapters/file_speech_recognizer.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/hybrid_translator.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/synthesizer.dart';
import '../pipeline/translator.dart';
import '../saved/saved_store.dart';

class MessageScreen extends StatefulWidget {
  const MessageScreen({
    super.key,
    required this.prefs,
    required this.myLang,
    required this.theirLang,
    this.initialText,
    this.initialAudioPath,
  });
  final AppPrefs prefs;
  final String myLang;
  final String theirLang;

  /// Text shared into the app from another app (auto-translated on open).
  final String? initialText;

  /// Audio file shared in (a voice note) — transcribed + translated on open.
  final String? initialAudioPath;

  @override
  State<MessageScreen> createState() => _MessageScreenState();
}

class _MessageScreenState extends State<MessageScreen> {
  final TextEditingController _input = TextEditingController();
  late String _from = widget.theirLang; // language of the message I received
  late String _into = widget.myLang; // my language
  String _result = '';
  bool _translating = false;
  bool _speaking = false;
  bool _transcribing = false;

  late final FileSpeechRecognizer _fileStt =
      FileSpeechRecognizer(() => widget.prefs.googleApiKey);
  late final GoogleCloudTranslator _cloudMt =
      GoogleCloudTranslator(() => widget.prefs.googleApiKey);

  late final Translator _translator = HybridTranslator(
    GoogleCloudTranslator(() => widget.prefs.googleApiKey),
    OfflineTranslator(),
    (_) => widget.prefs.googleApiKey.isNotEmpty,
  );
  late final Synthesizer _synth = HybridSynthesizer(
    GoogleCloudTts(() => widget.prefs.googleApiKey,
        gain: () => widget.prefs.volumeBoost),
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty,
  );
  SavedStore? _saved;

  @override
  void initState() {
    super.initState();
    final String? t = widget.initialText;
    final String? a = widget.initialAudioPath;
    if (t != null && t.trim().isNotEmpty) {
      _input.text = t;
      WidgetsBinding.instance.addPostFrameCallback((_) => _translate());
    } else if (a != null && a.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _transcribePath(a));
    }
  }

  @override
  void dispose() {
    _input.dispose();
    _synth.stop();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);
    final String t = data?.text ?? '';
    if (t.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Clipboard is empty')));
      }
      return;
    }
    setState(() {
      _input.text = t;
      _result = '';
    });
  }

  Future<void> _pickLang({required bool from}) async {
    final String? code = await kLanguageSheet(context,
        current: from ? _from : _into,
        title: from ? 'Message is in' : 'Translate into');
    if (code == null) return;
    setState(() {
      if (from) {
        _from = code;
      } else {
        _into = code;
      }
      _result = '';
    });
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(msg)));
  }

  /// Pick a received voice message (WhatsApp/Telegram/voicemail audio file),
  /// transcribe it, drop the text in, and translate.
  Future<void> _pickVoice() async {
    if (widget.prefs.googleApiKey.isEmpty) {
      _snack('Voice-message translation needs the cloud (paid) version.');
      return;
    }
    if (_transcribing) return;
    final FilePickerResult? picked =
        await FilePicker.platform.pickFiles(type: FileType.audio);
    final String? path = picked?.files.single.path;
    if (path == null) return;
    await _transcribePath(path);
  }

  /// Transcribe an audio file at [path] (from the picker or a share), drop the
  /// text in, snap From to the heard language, and translate.
  Future<void> _transcribePath(String path) async {
    if (widget.prefs.googleApiKey.isEmpty) {
      _snack('Voice-message translation needs the cloud (paid) version.');
      return;
    }
    if (_transcribing) return;
    setState(() {
      _transcribing = true;
      _result = '';
      _input.clear();
    });
    try {
      final FileTranscription t = await _fileStt.transcribe(
        path,
        primaryLanguage: languageFor(_from).sttLocale.replaceAll('_', '-'),
        altLanguages: <String>[
          languageFor(_into).sttLocale.replaceAll('_', '-'),
        ],
      );
      // Snap the From language to whatever Google heard.
      final String? detected = appCodeForStt(t.languageCode);
      if (detected != null && detected != _into) _from = detected;
      _input.text = t.text;
      if (t.text.isEmpty) {
        _snack('Couldn\'t hear any speech in that clip.');
        setState(() {});
      } else {
        setState(() {});
        await _translate();
      }
    } on UnsupportedAudioFormat {
      _snack('That audio type isn\'t supported yet. Tip: play it on speaker '
          'and use Listen.');
    } catch (e) {
      _snack('Couldn\'t transcribe that clip.');
    } finally {
      if (mounted) setState(() => _transcribing = false);
    }
  }

  Future<void> _translate() async {
    final String text = _input.text.trim();
    if (text.isEmpty || _translating) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _translating = true;
      _result = '';
    });
    String out = '';
    try {
      if (widget.prefs.googleApiKey.isNotEmpty) {
        // Online: let Google auto-detect the source (a received message's
        // language is usually unknown) and snap the From label to it.
        final ({String text, String detectedSource}) r =
            await _cloudMt.translateAuto(text, _into);
        out = r.text;
        final String? detected = appCodeForMt(r.detectedSource);
        if (detected != null && detected != _into) _from = detected;
      } else {
        await for (final MtEvent e
            in _translator.translate(text, _from, _into)) {
          if (e is MtFinal) out = e.text;
        }
      }
    } catch (_) {
      // Fall back to the explicit From language via the hybrid translator.
      try {
        await for (final MtEvent e
            in _translator.translate(text, _from, _into)) {
          if (e is MtFinal) out = e.text;
        }
      } catch (_) {
        out = '';
      }
    }
    if (!mounted) return;
    setState(() {
      _translating = false;
      _result = out.isEmpty ? '(could not translate)' : out;
    });
  }

  Future<void> _readAloud() async {
    if (_result.isEmpty || _speaking) return;
    setState(() => _speaking = true);
    final Completer<void> c = Completer<void>();
    final StreamSubscription<SynthEvent> s = _synth.speak(_result, _into).listen(
      (SynthEvent e) {
        if (e is SynthCompleted && !c.isCompleted) c.complete();
      },
      onError: (_) {
        if (!c.isCompleted) c.complete();
      },
      onDone: () {
        if (!c.isCompleted) c.complete();
      },
    );
    await c.future.timeout(const Duration(seconds: 30), onTimeout: () {});
    await s.cancel();
    if (mounted) setState(() => _speaking = false);
  }

  Future<void> _save() async {
    if (_result.isEmpty) return;
    _saved ??= await SavedStore.load();
    await _saved!.addPhrase(<String, dynamic>{
      'prompt': _input.text.trim(),
      'translation': _result,
      'pronunciation': '',
      'tip': '',
      'src': _from,
      'tgt': _into,
      'at': DateTime.now().millisecondsSinceEpoch,
    });
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Saved')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return KFrame(
      title: 'Message',
      onBack: () => Navigator.of(context).pop(),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
        children: [
          KLangBar(
            left: languageName(_from),
            right: languageName(_into),
            onTapLeft: () => _pickLang(from: true),
            onTapRight: () => _pickLang(from: false),
            onSwap: () => setState(() {
              final String t = _from;
              _from = _into;
              _into = t;
              _result = '';
            }),
          ),
          const SizedBox(height: 6),
          // Translate a received voice message (audio file).
          KActionButton(
            icon: _transcribing ? Icons.hourglass_top : Icons.mic,
            iconColor: K.blue,
            label: _transcribing ? 'Transcribing…' : 'Voice message',
            onTap: _transcribing ? null : _pickVoice,
          ),
          const SizedBox(height: 6),
          Text('— or paste / type below —',
              textAlign: TextAlign.center,
              style: const TextStyle(color: K.creamMuted, fontSize: 13)),
          const SizedBox(height: 6),
          // Input box.
          Container(
            decoration: BoxDecoration(
              color: K.cream,
              borderRadius: BorderRadius.circular(K.rBox),
              border: Border.all(color: K.gold, width: K.boxBorder),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            child: TextField(
              controller: _input,
              maxLines: 6,
              minLines: 4,
              style: const TextStyle(
                  color: K.navy, fontSize: 18, height: 1.4),
              decoration: const InputDecoration(
                border: InputBorder.none,
                hintText: 'Paste or type the message here…',
                hintStyle: TextStyle(color: K.creamMuted, fontSize: 17),
              ),
              onChanged: (_) {
                if (_result.isNotEmpty) setState(() => _result = '');
              },
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: KActionButton(
                  icon: Icons.content_paste,
                  label: 'Paste',
                  thick: false,
                  onTap: _pasteFromClipboard,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: KActionButton(
                  icon: Icons.clear,
                  label: 'Clear',
                  thick: false,
                  onTap: _input.text.isEmpty
                      ? null
                      : () => setState(() {
                            _input.clear();
                            _result = '';
                          }),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          KActionButton(
            icon: _translating ? Icons.hourglass_top : Icons.translate,
            iconColor: K.blue,
            label: _translating ? 'Translating…' : 'Translate',
            onTap: _translating ? null : _translate,
          ),
          if (_result.isNotEmpty) ...[
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: K.cream,
                borderRadius: BorderRadius.circular(K.rBox),
                border: Border.all(color: K.gold, width: K.boxBorder),
              ),
              padding: const EdgeInsets.all(15),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(languageName(_into).toUpperCase(),
                      style: const TextStyle(
                          color: K.gold,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.5)),
                  const SizedBox(height: 6),
                  SelectableText(_result,
                      style: const TextStyle(
                          color: K.navy,
                          fontSize: 21,
                          height: 1.35,
                          fontWeight: FontWeight.w600)),
                ],
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  child: KActionButton(
                    icon: _speaking ? Icons.volume_up : Icons.volume_up_outlined,
                    label: _speaking ? 'Reading…' : 'Read aloud',
                    onTap: _speaking ? null : _readAloud,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: KActionButton(
                    icon: Icons.bookmark_add_outlined,
                    label: 'Save',
                    thick: false,
                    onTap: _save,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
