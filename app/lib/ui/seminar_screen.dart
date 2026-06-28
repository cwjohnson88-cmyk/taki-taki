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
import '../brand.dart';
import '../languages.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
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
    final String l = languageName(_lang);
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
    final String? code = await kLanguageSheet(context,
        current: _lang, title: 'Language');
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
      setState(() => _status =
          'Hosting needs a Google key (Settings) to recognize the speech.');
      return;
    }
    if (!await _ensurePermissions()) {
      setState(() => _status = 'Bluetooth/Location permission needed to host.');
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

  void _broadcast(String text) {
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
      setState(() => _status = 'Bluetooth/Location permission needed to join.');
      return;
    }
    _link = NearbyPeerLink.seminarListener();
    _linkSub = _link!.events.listen(_onListenerEvent);
    await _link!.discover('Listener · $_shortName');
    setState(() {
      _stage = _Stage.joining;
      _status = 'Looking for a nearby seminar…';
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
          _status = 'The seminar ended.';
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
    setState(() => _status = 'Connecting…');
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
        if (mounted) setState(() => line.translation = '(translation failed)');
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
      langs: languageName(_lang),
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
          .showSnackBar(const SnackBar(content: Text('Notes saved')));
    }
  }

  // ---------------- UI ----------------

  @override
  Widget build(BuildContext context) {
    return KFrame(
      title: 'Seminar',
      onBack: () => Navigator.of(context).pop(),
      trailing: _stage == _Stage.listening
          ? InkWell(
              onTap: () {
                setState(() => _readAloud = !_readAloud);
                if (!_readAloud) _synth.stop();
              },
              borderRadius: BorderRadius.circular(24),
              child: Icon(_readAloud ? Icons.headset_mic : Icons.subtitles,
                  color: K.gold, size: 44),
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
        const SizedBox(height: 8),
        _langPill(),
        const Spacer(),
        _bigButton(Icons.campaign, 'Host',
            'I\'m speaking — others hear it\nin their own language', _startHosting),
        const Spacer(),
        _bigButton(Icons.hearing, 'Join',
            'Hear a nearby talk\nin my language', _startListening),
        const Spacer(flex: 2),
        if (_status.isNotEmpty)
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(_status,
                textAlign: TextAlign.center,
                style: const TextStyle(color: K.gold, fontSize: 14)),
          ),
      ],
    );
  }

  Widget _langPill() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
      child: InkWell(
        onTap: _pickLang,
        borderRadius: BorderRadius.circular(K.rPill),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 14),
          decoration: BoxDecoration(
            color: K.cream,
            borderRadius: BorderRadius.circular(K.rPill),
            border: Border.all(color: K.gold, width: K.pillBorder),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.language, color: K.blue, size: 22),
              const SizedBox(width: 8),
              Text('My language: ${languageName(_lang)}',
                  style: const TextStyle(
                      color: K.navy, fontSize: 17, fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bigButton(
      IconData icon, String label, String sub, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(K.rTile),
      child: Container(
        width: 200,
        padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 12),
        decoration: BoxDecoration(
          color: K.cream,
          borderRadius: BorderRadius.circular(K.rTile),
          border: Border.all(color: K.gold, width: K.tileBorder),
        ),
        child: Column(
          children: [
            Icon(icon, color: K.blue, size: 48),
            const SizedBox(height: 8),
            Text(label,
                style: const TextStyle(
                    color: K.navy, fontSize: 22, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(sub,
                textAlign: TextAlign.center,
                style: const TextStyle(color: K.creamMuted, fontSize: 13)),
          ],
        ),
      ),
    );
  }

  Widget _hostView() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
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
                const Icon(Icons.campaign, color: K.blue, size: 22),
                const SizedBox(width: 8),
                Text('Speaking ${languageName(_lang)}',
                    style: const TextStyle(
                        color: K.navy,
                        fontSize: 16,
                        fontWeight: FontWeight.w600)),
                const Spacer(),
                Icon(Icons.people, color: K.blue, size: 20),
                const SizedBox(width: 4),
                Text('${_listeners.length}',
                    style: const TextStyle(
                        color: K.navy,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ),
        Expanded(child: _transcript(showOriginalOnly: true)),
        if (_partial.isNotEmpty) _partialLine(),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
          child: KActionButton(
            icon: _speaking ? Icons.stop : Icons.mic,
            iconColor: _speaking ? K.stop : K.blue,
            label: _speaking ? 'Stop' : 'Start speaking',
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
              style: const TextStyle(color: K.navyMuted, fontSize: 15)),
        ),
        Expanded(
          child: _found.isEmpty
              ? const Center(child: CircularProgressIndicator(color: K.gold))
              : ListView(
                  padding: const EdgeInsets.all(14),
                  children: [
                    for (final Peer p in _found)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: InkWell(
                          onTap: () => _connectTo(p),
                          borderRadius: BorderRadius.circular(K.rTile),
                          child: Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: K.cream,
                              borderRadius: BorderRadius.circular(K.rTile),
                              border:
                                  Border.all(color: K.gold, width: K.pillBorder),
                            ),
                            child: Row(
                              children: [
                                const Icon(Icons.campaign,
                                    color: K.blue, size: 28),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(p.name,
                                      style: const TextStyle(
                                          color: K.navy,
                                          fontSize: 17,
                                          fontWeight: FontWeight.w600)),
                                ),
                                const Icon(Icons.chevron_right,
                                    color: K.gold, size: 24),
                              ],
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
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
          child: Row(
            children: [
              Container(
                  width: 9,
                  height: 9,
                  decoration: const BoxDecoration(
                      color: Color(0xFF5DCAA5), shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    'Listening in ${languageName(_lang)}'
                    '${_hostName.isEmpty ? '' : ' · ${_hostName.replaceFirst('Seminar · ', '')}'}',
                    style: const TextStyle(
                        color: K.gold,
                        fontSize: 14,
                        fontWeight: FontWeight.w600)),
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
                icon:
                    const Icon(Icons.bookmark_add_outlined, color: K.gold, size: 26),
                label: const Text('Save notes',
                    style: TextStyle(
                        color: K.gold,
                        fontSize: 17,
                        fontWeight: FontWeight.w600)),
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
                  ? 'Tap “Start speaking” — your words are broadcast to everyone '
                      'who joined, each in their own language.'
                  : 'Waiting for the speaker… their words will appear here in '
                      '${languageName(_lang)}.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: K.navyMuted, fontSize: 15)),
        ),
      );
    }
    return ListView.builder(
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
              Text(showOriginalOnly ? l.original : l.translation,
                  style: const TextStyle(
                      color: K.navy, fontSize: 18, fontWeight: FontWeight.w600)),
              if (!showOriginalOnly && l.original.isNotEmpty) ...[
                const SizedBox(height: 3),
                Text(l.original,
                    style: const TextStyle(fontSize: 15, color: K.creamMuted)),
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
        const Icon(Icons.mic, color: K.gold, size: 16),
        const SizedBox(width: 6),
        Expanded(
          child: Text(_partial,
              style: const TextStyle(
                  color: K.navyMuted,
                  fontStyle: FontStyle.italic,
                  fontSize: 14)),
        ),
      ]),
    );
  }
}
