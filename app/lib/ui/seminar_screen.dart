/// Seminar / Tour Guide — one HOST speaks in their language; many LISTENERS link
/// over Bluetooth/Wi-Fi (no internet) and each reads + hears it in THEIR OWN
/// language, building a saved transcript (notes) of the talk.
///
/// One-to-many, one-way: the host recognizes speech and BROADCASTS the text; each
/// listener translates it locally to their language, shows it as subtitles, reads
/// it aloud, and can save the whole thing. Text-only across the link (privacy
/// firewall holds; no audio crosses).
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../app_prefs.dart';
import '../languages.dart';
import '../i18n/i18n.dart';
import '../taki.dart';
import 'taki_ui.dart';
import '../pipeline/adapters/gemini_translator.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
import '../pipeline/adapters/slang_gloss_translator.dart';
import '../net/net_status.dart';
import '../phrasebook/thai_gender.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/hybrid_translator.dart';
import '../pipeline/adapters/nearby_peer_link.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/adapters/streaming_mic_recognizer.dart';
import '../pipeline/peer_link.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/synthesizer.dart';
import '../pipeline/translator.dart';
import '../safety/profanity.dart';
import '../saved/conversation_saver.dart';
import '../saved/saved_store.dart';

enum _Stage { role, hosting, joining, listening }

class _Line {
  _Line(this.original, this.translation);
  final String original;
  String translation;
}

class SeminarScreen extends StatefulWidget {
  const SeminarScreen({super.key, required this.prefs, required this.myLang});
  final AppPrefs prefs;
  final String myLang;

  @override
  State<SeminarScreen> createState() => _SeminarScreenState();
}

class _SeminarScreenState extends State<SeminarScreen> {
  static final Color _c = takiFn('seminar').base; // amber
  PeerLink? _link;
  StreamSubscription<PeerEvent>? _linkSub;
  _Stage _stage = _Stage.role;
  String _status = '';

  /// Host: the language being spoken. Listener: the language to read/hear in.
  late String _lang = widget.myLang;

  // ---- host ----
  late final StreamingMicRecognizer _mic =
      StreamingMicRecognizer(() => widget.prefs.googleApiKey);
  StreamSubscription<SttPhrase>? _micSub;
  bool _speaking = false;
  final Set<String> _listeners = {};

  // ---- listener ----
  final List<Peer> _found = [];
  String _hostName = '';
  // Slang comprehension + a Gemini LLM layer (like Listen): a speaker's slang
  // comes back as its meaning, not a literal reading. Gemini is 6s-capped and
  // falls back Google → offline so it can't stall the live captions.
  late final Translator _translator = SlangGlossTranslator(HybridTranslator(
    GeminiTranslator(
      () => widget.prefs.geminiApiKey,
      () => genderFromString(widget.prefs.ownerGender),
      () => null, // listening to a speaker — addressee gender n/a
      timeout: const Duration(seconds: 6),
    ),
    HybridTranslator(
      GoogleCloudTranslator(() => widget.prefs.googleApiKey),
      OfflineTranslator(),
      (_) => widget.prefs.googleApiKey.isNotEmpty,
    ),
    (_) =>
        widget.prefs.geminiApiKey.isNotEmpty && NetStatus.instance.isOnline,
  ));
  late final Synthesizer _synth = HybridSynthesizer(
    GoogleCloudTts(() => widget.prefs.googleApiKey,
        gain: () => widget.prefs.volumeBoost),
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty,
  );
  bool _readAloud = true;
  SavedStore? _saved;
  final List<String> _speakQueue = [];
  bool _draining = false;
  String _hostGender = 'male'; // the host's voice gender, from the broadcast

  // ---- shared ----
  String _partial = '';
  final List<_Line> _lines = [];
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _micSub?.cancel();
    _mic.dispose();
    _linkSub?.cancel();
    _link?.stop();
    _synth.stop();
    _scroll.dispose();
    super.dispose();
  }

  String get _shortName {
    final String l = languageLabel(_lang);
    return l.length > 14 ? l.substring(0, 14) : l;
  }

  Future<bool> _ensurePermissions() async {
    final Map<Permission, PermissionStatus> r = await [
      Permission.bluetoothAdvertise,
      Permission.bluetoothConnect,
      Permission.bluetoothScan,
      Permission.nearbyWifiDevices,
      Permission.location,
    ].request();
    return (r[Permission.location]?.isGranted ?? false) ||
        (r[Permission.bluetoothConnect]?.isGranted ?? false);
  }

  Future<void> _pickLang() async {
    final String? code = await takiLanguageSheet(context,
        current: _lang, accent: _c, title: tr('sem_languageSheetTitle'));
    if (code != null) setState(() => _lang = code);
  }

  void _autoScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  // ---------------- HOST ----------------

  Future<void> _startHosting() async {
    if (widget.prefs.googleApiKey.isEmpty) {
      setState(() => _status = tr('sem_hostingNeedsKey'));
      return;
    }
    if (!await _ensurePermissions()) {
      setState(() => _status = tr('sem_permsHost'));
      return;
    }
    _link = NearbyPeerLink.seminarHost();
    _linkSub = _link!.events.listen(_onHostEvent);
    await _link!.advertise('Seminar · $_shortName');
    setState(() {
      _stage = _Stage.hosting;
      _status = '';
    });
  }

  void _onHostEvent(PeerEvent e) {
    switch (e) {
      case PeerConnected(:final peer):
        setState(() => _listeners.add(peer.id));
      case PeerDisconnected(:final id):
        setState(() => _listeners.remove(id));
      case PeerError(:final message):
        setState(() => _status = message);
      case PeerFound() ||
            PeerLost() ||
            PeerConnecting() ||
            PeerData():
        break;
    }
  }

  void _toggleSpeaking() {
    if (_speaking) {
      setState(() => _speaking = false);
      _micSub?.cancel();
      _mic.stop();
      setState(() => _partial = '');
    } else {
      setState(() => _speaking = true);
      _micSub = _mic.start(_lang).listen(
        (SttPhrase p) {
          if (!_speaking) return;
          if (p.isFinal) {
            if (mounted) setState(() => _partial = '');
            final String t = p.text.trim();
            if (t.isNotEmpty) _broadcast(t);
          } else if (mounted) {
            setState(() => _partial = p.text);
          }
        },
        onError: (Object e) => debugPrint('[seminar] mic $e'),
      );
    }
  }

  void _broadcast(String raw) {
    // Content filter (Settings toggle, ON by default): strip strong language so
    // the audience never hears the host swear by accident. OFF = broadcast as-is.
    final String text =
        widget.prefs.censor.value ? stripProfanity(raw, _lang) : raw;
    if (text.trim().isEmpty) return;
    setState(() => _lines.add(_Line(text, ''))); // host sees its own transcript
    _autoScroll();
    // Include the host's gender so each listener speaks it in the right voice.
    final Uint8List bytes = Uint8List.fromList(utf8.encode(jsonEncode(
        <String, String>{'t': text, 's': _lang, 'g': widget.prefs.ownerGender})));
    for (final String id in _listeners) {
      _link?.send(id, bytes);
    }
  }

  // ---------------- LISTENER ----------------

  Future<void> _startListening() async {
    if (!await _ensurePermissions()) {
      setState(() => _status = tr('sem_permsJoin'));
      return;
    }
    _link = NearbyPeerLink.seminarListener();
    _linkSub = _link!.events.listen(_onListenerEvent);
    await _link!.discover('Listener · $_shortName');
    setState(() {
      _stage = _Stage.joining;
      _status = tr('sem_lookingForSeminar');
    });
  }

  void _onListenerEvent(PeerEvent e) {
    switch (e) {
      case PeerFound(:final peer):
        if (!_found.any((Peer p) => p.id == peer.id)) {
          setState(() => _found.add(peer));
        }
      case PeerLost(:final id):
        setState(() => _found.removeWhere((Peer p) => p.id == id));
      case PeerConnected():
        setState(() {
          _stage = _Stage.listening;
          _status = '';
        });
      case PeerDisconnected():
        setState(() {
          _stage = _Stage.role;
          _status = tr('sem_seminarEnded');
        });
      case PeerData(:final bytes):
        _onText(bytes);
      case PeerError(:final message):
        setState(() => _status = message);
      case PeerConnecting():
        break;
    }
  }

  void _connectTo(Peer p) {
    _hostName = p.name;
    _link?.connect('Listener · $_shortName', p.id);
    setState(() => _status = tr('sem_connecting'));
  }

  Future<void> _onText(Uint8List bytes) async {
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    final String text = (msg['t'] ?? '') as String;
    final String src = (msg['s'] ?? 'en') as String;
    _hostGender = (msg['g'] ?? _hostGender) as String; // host's voice
    if (text.trim().isEmpty) return;

    final _Line line = _Line(text, '…');
    setState(() => _lines.add(line));
    _autoScroll();

    String translation;
    if (languageFor(src).mtCode == languageFor(_lang).mtCode) {
      translation = text; // host already speaks my language
      if (mounted) setState(() => line.translation = text);
    } else {
      translation = '';
      try {
        await for (final MtEvent ev in _translator.translate(text, src, _lang)) {
          if (ev is MtFinal) {
            translation = ev.text;
            if (mounted) setState(() => line.translation = ev.text);
            _autoScroll();
          }
        }
      } catch (_) {
        if (mounted) setState(() => line.translation = tr('sem_translationFailed'));
        return;
      }
    }
    if (_readAloud && translation.isNotEmpty) {
      _speakQueue.add(translation);
      unawaited(_drain());
    }
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    while (_speakQueue.isNotEmpty) {
      while (_speakQueue.length > 3) {
        _speakQueue.removeAt(0); // stay current if we fall behind
      }
      final String t = _speakQueue.removeAt(0);
      final Completer<void> c = Completer<void>();
      final StreamSubscription<SynthEvent> s =
          _synth.speak(t, _lang, voiceGender: _hostGender).listen(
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
      await c.future.timeout(const Duration(seconds: 20), onTimeout: () {});
      await s.cancel();
    }
    _draining = false;
  }

  Future<void> _saveNotes() async {
    if (_lines.isEmpty) return;
    _saved ??= await SavedStore.load();
    if (!mounted) return;
    final bool ok = await saveConversationWithDetails(
      context,
      _saved!,
      kind: 'Seminar',
      langs: languageLabel(_lang),
      lines: _lines
          .map((l) => <String, dynamic>{
                'mine': false,
                'primary': l.translation,
                'secondary': l.original,
              })
          .toList(),
    );
    if (ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('sem_notesSaved'))));
    }
  }

  // ---------------- UI ----------------

  @override
  Widget build(BuildContext context) {
    final Color on = T.on(_c);
    return TakiFrame(
      color: _c,
      title: tr('fn_seminar'),
      trailing: _stage == _Stage.listening
          ? InkWell(
              onTap: () {
                setState(() => _readAloud = !_readAloud);
                if (!_readAloud) _synth.stop();
              },
              borderRadius: BorderRadius.circular(24),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Icon(
                    _readAloud
                        ? Icons.headset_mic_rounded
                        : Icons.subtitles_rounded,
                    color: on,
                    size: 30),
              ),
            )
          : null,
      body: switch (_stage) {
        _Stage.role => _roleView(),
        _Stage.hosting => _hostView(),
        _Stage.joining => _joiningView(),
        _Stage.listening => _listeningView(),
      },
    );
  }

  Widget _roleView() {
    return Column(
      children: [
        const SizedBox(height: 12),
        _langPill(),
        const Spacer(),
        _bigButton(Icons.campaign_rounded, tr('sem_host'),
            tr('sem_hostSub'), _startHosting),
        const Spacer(),
        _bigButton(Icons.hearing_rounded, tr('sem_join'),
            tr('sem_joinSub'), _startListening),
        const Spacer(flex: 2),
        if (_status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(_status,
                textAlign: TextAlign.center,
                style: TextStyle(color: T.fg(_c), fontSize: 14)),
          ),
      ],
    );
  }

  Widget _langPill() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Material(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _pickLang,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(color: _c, width: 1.5),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.language_rounded, color: T.fg(_c), size: 22),
                const SizedBox(width: 8),
                Text(trv('sem_myLanguage', {'lang': languageLabel(_lang)}),
                    style: TextStyle(
                        color: T.text,
                        fontSize: 17,
                        fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _bigButton(
      IconData icon, String label, String sub, VoidCallback onTap) {
    return Material(
      color: T.surface,
      borderRadius: BorderRadius.circular(T.rTile),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          width: 220,
          padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(T.rTile),
            border: Border.all(color: _c, width: 1.5),
          ),
          child: Column(
            children: [
              Icon(icon, color: T.fg(_c), size: 48),
              const SizedBox(height: 8),
              Text(label,
                  style: TextStyle(
                      fontFamily: 'Sora',
                      color: T.text,
                      fontSize: 22,
                      fontWeight: FontWeight.w800)),
              const SizedBox(height: 4),
              Text(sub,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: T.subtext, fontSize: 13)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _hostView() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 14),
            decoration: BoxDecoration(
              color: T.surface,
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(color: _c, width: 1.5),
            ),
            child: Row(
              children: [
                Icon(Icons.campaign_rounded, color: T.fg(_c), size: 22),
                const SizedBox(width: 8),
                Text(trv('sem_speaking', {'lang': languageLabel(_lang)}),
                    style: TextStyle(
                        color: T.text,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
                const Spacer(),
                Icon(Icons.people_rounded, color: T.fg(_c), size: 20),
                const SizedBox(width: 4),
                Text('${_listeners.length}',
                    style: TextStyle(
                        color: T.text,
                        fontSize: 16,
                        fontWeight: FontWeight.w800)),
              ],
            ),
          ),
        ),
        SizedBox(
          height: 30,
          child: Center(
            child: _speaking ? const RecordingPill() : const SizedBox.shrink(),
          ),
        ),
        Expanded(child: _transcript(showOriginalOnly: true)),
        if (_partial.isNotEmpty) _partialLine(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
          child: TakiButton(
            color: _speaking ? T.recDot : _c,
            icon: _speaking ? Icons.stop_rounded : Icons.mic_rounded,
            label: _speaking ? tr('stop') : tr('sem_startSpeaking'),
            onTap: _toggleSpeaking,
          ),
        ),
      ],
    );
  }

  Widget _joiningView() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(_status,
              textAlign: TextAlign.center,
              style: TextStyle(color: T.subtext, fontSize: 15)),
        ),
        Expanded(
          child: _found.isEmpty
              ? Center(child: CircularProgressIndicator(color: _c))
              : ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    for (final Peer p in _found)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: Material(
                          color: T.surface,
                          borderRadius: BorderRadius.circular(T.rCard),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => _connectTo(p),
                            child: Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(T.rCard),
                                border: Border.all(color: _c, width: 1.5),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.campaign_rounded,
                                      color: T.fg(_c), size: 28),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Text(p.name,
                                        style: TextStyle(
                                            color: T.text,
                                            fontSize: 17,
                                            fontWeight: FontWeight.w700)),
                                  ),
                                  Icon(Icons.chevron_right_rounded,
                                      color: T.fg(_c), size: 24),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _listeningView() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Container(
                  width: 9,
                  height: 9,
                  decoration: const BoxDecoration(
                      color: Color(0xFF16A34A), shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    trv('sem_listeningIn', {'lang': languageLabel(_lang)}) +
                        (_hostName.isEmpty
                            ? ''
                            : ' · ${_hostName.replaceFirst('Seminar · ', '')}'),
                    style: TextStyle(
                        color: T.subtext,
                        fontSize: 14,
                        fontWeight: FontWeight.w700)),
              ),
            ],
          ),
        ),
        if (_lines.isNotEmpty)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
              child: TextButton.icon(
                onPressed: _saveNotes,
                icon: Icon(Icons.bookmark_add_outlined, color: T.fg(_c), size: 24),
                label: Text(tr('sem_saveNotes'),
                    style: TextStyle(
                        color: T.fg(_c),
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        Expanded(child: _transcript(showOriginalOnly: false)),
      ],
    );
  }

  Widget _transcript({required bool showOriginalOnly}) {
    if (_lines.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(
              showOriginalOnly
                  ? tr('sem_hostEmpty')
                  : trv('sem_waiting', {'lang': languageLabel(_lang)}),
              textAlign: TextAlign.center,
              style: TextStyle(color: T.subtext, fontSize: 15)),
        ),
      );
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      itemCount: _lines.length,
      itemBuilder: (_, i) {
        final _Line l = _lines[i];
        return Container(
          margin: const EdgeInsets.only(bottom: 9),
          padding: const EdgeInsets.all(13),
          decoration: BoxDecoration(
            color: T.surface,
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(color: _c, width: 1.5),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(showOriginalOnly ? l.original : l.translation,
                  style: TextStyle(
                      color: T.text, fontSize: 18, fontWeight: FontWeight.w700)),
              if (!showOriginalOnly && l.original.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(l.original,
                    style: TextStyle(fontSize: 15, color: T.subtext)),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _partialLine() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
      child: Row(children: [
        Icon(Icons.mic_rounded, color: T.fg(_c), size: 16),
        const SizedBox(width: 6),
        Expanded(
          child: Text(_partial,
              style: TextStyle(
                  color: T.subtext,
                  fontStyle: FontStyle.italic,
                  fontSize: 14)),
        ),
      ]),
    );
  }
}
