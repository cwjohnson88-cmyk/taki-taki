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
import '../languages.dart';
import '../i18n/i18n.dart';
import '../taki.dart';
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
import 'taki_ui.dart';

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
  static final Color _c = takiFn('message').base; // orange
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
  Timer? _debounce;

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
    _debounce?.cancel();
    _input.dispose();
    _synth.stop();
    super.dispose();
  }

  Future<void> _pasteFromClipboard() async {
    final ClipboardData? data = await Clipboard.getData(Clipboard.kTextPlain);
    final String t = data?.text ?? '';
    if (t.isEmpty) {
      _snack('Nothing to paste — copy a message first.');
      return;
    }
    _input.text = t;
    setState(() => _result = '');
    unawaited(_translate()); // auto-translate on paste
  }

  /// Auto-translate shortly after typing stops (no Translate button).
  void _onInputChanged(String v) {
    _debounce?.cancel();
    setState(() {}); // refresh the paste/clear icons
    if (v.trim().isEmpty) {
      setState(() => _result = '');
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 700), () => _translate());
  }

  Future<void> _pickLang({required bool from}) async {
    final String? code = await takiLanguageSheet(context,
        current: from ? _from : _into,
        accent: _c,
        title: from ? 'Message is in' : 'Translate into');
    if (code == null) return;
    setState(() {
      if (from) {
        _from = code;
      } else {
        _into = code;
      }
    });
    // Re-translate the message into the new language instead of blanking it.
    if (_input.text.trim().isNotEmpty) unawaited(_translate());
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

  void _copy() {
    if (_result.isEmpty) return;
    Clipboard.setData(ClipboardData(text: _result));
    _snack('Translation copied');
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

  Widget _boxIcon(IconData icon, String label, VoidCallback? onTap,
      {Color? color}) {
    final Color c = color ?? _c;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Opacity(
        opacity: onTap == null ? 0.4 : 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: c, size: 24),
              Text(label,
                  style: TextStyle(
                      color: c, fontSize: 11, fontWeight: FontWeight.w700)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return TakiFrame(
      color: _c,
      title: tr('fn_message'),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Column(
          children: [
            TakiLangBar(
              left: languageName(_from),
              right: languageName(_into),
              color: _c,
              onTapLeft: () => _pickLang(from: true),
              onTapRight: () => _pickLang(from: false),
              onSwap: () {
                setState(() {
                  final String t = _from;
                  _from = _into;
                  _into = t;
                });
                // Keep the bottom box: re-translate the message into the new
                // language (e.g. flip to type your language → theirs to send).
                if (_input.text.trim().isNotEmpty) unawaited(_translate());
              },
            ),
            const SizedBox(height: 6),
            // Their message goes in here.
            Expanded(child: _inputBox()),
            const SizedBox(height: 10),
            // The translation appears here automatically.
            Expanded(child: _resultBox()),
            const SizedBox(height: 10),
            _footer(),
          ],
        ),
      ),
    );
  }

  Widget _footer() {
    final bool has = _result.isNotEmpty;
    return Row(
      children: [
        Expanded(
          child: TakiButton(
            color: _c,
            filled: false,
            height: 50,
            icon: _speaking ? Icons.volume_up_rounded : Icons.volume_up_outlined,
            label: 'Read',
            onTap: has && !_speaking ? _readAloud : null,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: TakiButton(
            color: _c,
            filled: false,
            height: 50,
            icon: Icons.copy_rounded,
            label: 'Copy',
            onTap: has ? _copy : null,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: TakiButton(
            color: _c,
            height: 50,
            icon: Icons.bookmark_add_rounded,
            label: 'Save',
            onTap: has ? _save : null,
          ),
        ),
      ],
    );
  }

  Widget _inputBox() {
    final bool hasText = _input.text.isNotEmpty;
    return Container(
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: _c, width: 1.5),
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('MESSAGE · ${languageName(_from).toUpperCase()}',
              style: TextStyle(
                  color: _c,
                  fontFamily: 'Manrope',
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6)),
          Expanded(
            child: TextField(
              controller: _input,
              expands: true,
              maxLines: null,
              minLines: null,
              textAlignVertical: TextAlignVertical.top,
              keyboardType: TextInputType.multiline,
              style: TextStyle(
                  color: T.text,
                  fontSize: 21,
                  height: 1.35,
                  fontWeight: FontWeight.w600),
              decoration: InputDecoration(
                border: InputBorder.none,
                isCollapsed: true,
                contentPadding: EdgeInsets.only(top: 8),
                hintText: 'Tap to type — or paste a message',
                hintStyle: TextStyle(color: T.subtext, fontSize: 18),
              ),
              onChanged: _onInputChanged,
            ),
          ),
          Row(
            children: [
              _boxIcon(Icons.content_paste_rounded, 'Paste', _pasteFromClipboard),
              _boxIcon(_transcribing ? Icons.hourglass_top_rounded : Icons.mic_rounded,
                  'Voice', _transcribing ? null : _pickVoice),
              const Spacer(),
              if (hasText)
                _boxIcon(Icons.clear_rounded, 'Clear', () {
                  _debounce?.cancel();
                  _input.clear();
                  setState(() => _result = '');
                }, color: T.subtext),
            ],
          ),
        ],
      ),
    );
  }

  Widget _resultBox() {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: _c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: _c, width: 1.5),
      ),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('TRANSLATION · ${languageName(_into).toUpperCase()}',
              style: TextStyle(
                  color: _c,
                  fontFamily: 'Manrope',
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.6)),
          const SizedBox(height: 6),
          Expanded(
            child: SingleChildScrollView(
              child: _translating
                  ? Text('Translating…',
                      style: TextStyle(color: T.subtext, fontSize: 18))
                  : _result.isEmpty
                      ? Text('The translation will appear here.',
                          style: TextStyle(color: T.subtext, fontSize: 18))
                      : SelectableText(_result,
                          style: TextStyle(
                              color: T.text,
                              fontSize: 24,
                              height: 1.35,
                              fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }
}
