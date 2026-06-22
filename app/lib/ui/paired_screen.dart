/// Paired conversation mode — two phones, two earbuds, each person hears the
/// other in their own language. Offline link via Nearby Connections.
///
/// Flow: one phone Hosts (advertises), the other Joins (discovers → taps to
/// connect). After connecting they exchange a handshake (name + language). Then
/// each phone: hold-to-talk → recognize your speech → translate into the PEER's
/// language with YOUR gender → send. On receive: speak it in your ear (already in
/// your language) and show it. Text-only across the link.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../app_prefs.dart';
import '../languages.dart';
import '../phrasebook/thai_gender.dart';
import '../pipeline/adapters/gemini_translator.dart';
import '../pipeline/adapters/genderizing_translator.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/hybrid_translator.dart';
import '../pipeline/adapters/nearby_peer_link.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/adapters/platform_speech_recognizer.dart';
import '../pipeline/peer_link.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/speech_recognizer.dart';
import '../pipeline/synthesizer.dart';
import '../pipeline/translator.dart';

enum _Stage { role, hosting, joining, connected }

class _Msg {
  _Msg(this.mine, this.original, this.translation);
  final bool mine;
  final String original;
  final String translation;
}

class PairedScreen extends StatefulWidget {
  const PairedScreen({super.key, required this.prefs, required this.myLang});

  final AppPrefs prefs;
  final String myLang;

  @override
  State<PairedScreen> createState() => _PairedScreenState();
}

class _PairedScreenState extends State<PairedScreen> {
  final PeerLink _link = NearbyPeerLink();
  // pauseFor ~1.5s so a turn ends promptly on a natural pause (hands-free auto
  // turn-taking; tap mode still works — tap Stop or just pause).
  final SpeechRecognizer _recognizer =
      PlatformSpeechRecognizer(pauseFor: const Duration(milliseconds: 1500));
  late final Synthesizer _synth = HybridSynthesizer(
    GoogleCloudTts(() => widget.prefs.googleApiKey),
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty,
  );

  Gender get _myGender => genderFromString(widget.prefs.ownerGender);
  Gender _peerGender = Gender.male; // learned at handshake (default)

  // Translate MY speech into the peer's language, as a $myGender speaker.
  late final Translator _translator = HybridTranslator(
    GeminiTranslator(
      () => widget.prefs.geminiApiKey,
      () => _myGender,
      () => _peerGender,
    ),
    GenderizingTranslator(
      HybridTranslator(
        GoogleCloudTranslator(() => widget.prefs.googleApiKey),
        OfflineTranslator(),
        (_) => widget.prefs.googleApiKey.isNotEmpty,
      ),
      () => _myGender,
    ),
    (tgt) => widget.prefs.geminiApiKey.isNotEmpty && needsLlmForGender(tgt),
  );

  StreamSubscription<PeerEvent>? _linkSub;
  StreamSubscription<AsrEvent>? _asrSub;

  _Stage _stage = _Stage.role;
  String _status = '';
  final List<Peer> _found = [];
  String? _peerId;
  String _peerName = '';
  String _peerLang = '';
  bool _listening = false;
  String _partial = '';
  String _lastPartial = ''; // newest partial, used if no final lands on Stop
  bool _turnDone = false; // exactly-once guard per talk turn
  Timer? _talkWatchdog;
  // Hands-free (no earbuds): continuous listening + speaker output. The phone
  // goes deaf while it speaks an incoming translation, so it never hears itself.
  bool _handsFree = false;
  bool _playing = false; // currently speaking an incoming message out loud
  bool _loopRunning = false;
  final List<_Msg> _msgs = [];
  final ScrollController _scroll = ScrollController();

  String get _myName {
    final String l = languageName(widget.myLang);
    return l.length > 14 ? l.substring(0, 14) : l;
  }

  @override
  void initState() {
    super.initState();
    _linkSub = _link.events.listen(_onPeerEvent);
  }

  @override
  void dispose() {
    _loopRunning = false;
    _handsFree = false;
    _talkWatchdog?.cancel();
    _asrSub?.cancel();
    _recognizer.cancel();
    _linkSub?.cancel();
    _link.stop();
    _synth.stop();
    _scroll.dispose();
    super.dispose();
  }

  Future<bool> _ensurePermissions() async {
    final List<Permission> needed = [
      Permission.bluetoothAdvertise,
      Permission.bluetoothConnect,
      Permission.bluetoothScan,
      Permission.nearbyWifiDevices,
      Permission.location,
    ];
    final Map<Permission, PermissionStatus> r = await needed.request();
    debugPrint('[peer] perms: ${r.map((k, v) => MapEntry(k.toString().split('.').last, v.isGranted))}');
    // location is the only hard requirement on older Androids; the BT/wifi ones
    // may report "denied" on versions where they don't apply.
    final bool ok = (r[Permission.location]?.isGranted ?? false) ||
        (r[Permission.bluetoothScan]?.isGranted ?? false);
    if (!ok) setState(() => _status = 'Bluetooth/Location permission is required to pair.');
    return ok;
  }

  Future<void> _host() async {
    debugPrint('[peer] role=HOST name="$_myName"');
    if (!await _ensurePermissions()) return;
    setState(() {
      _stage = _Stage.hosting;
      _status = 'Waiting for the other phone to join…';
    });
    await _link.advertise(_myName);
  }

  Future<void> _join() async {
    debugPrint('[peer] role=JOIN name="$_myName"');
    if (!await _ensurePermissions()) return;
    setState(() {
      _stage = _Stage.joining;
      _status = 'Looking for a nearby phone…';
      _found.clear();
    });
    await _link.discover(_myName);
  }

  void _onPeerEvent(PeerEvent e) {
    switch (e) {
      case PeerFound(:final peer):
        if (!_found.any((p) => p.id == peer.id)) {
          setState(() => _found.add(peer));
        }
      case PeerLost(:final id):
        setState(() => _found.removeWhere((p) => p.id == id));
      case PeerConnecting(:final peer):
        setState(() => _status = 'Connecting to ${peer.name}…');
      case PeerConnected(:final peer):
        _peerId = peer.id;
        setState(() {
          _stage = _Stage.connected;
          _status = '';
        });
        _sendHandshake();
      case PeerDisconnected():
        setState(() {
          _stage = _Stage.role;
          _status = 'Disconnected.';
          _peerId = null;
        });
      case PeerData(:final bytes):
        _onData(bytes);
      case PeerError(:final message):
        setState(() => _status = message);
    }
  }

  void _connectTo(Peer p) {
    setState(() => _status = 'Connecting to ${p.name}…');
    _link.connect(_myName, p.id);
  }

  void _sendHandshake() {
    final String msg = jsonEncode({
      'hs': 1,
      'name': _myName,
      'lang': widget.myLang,
      'g': genderToString(_myGender),
    });
    _peerId.let((id) => _link.send(id, _bytes(msg)));
  }

  Future<void> _onData(Uint8List bytes) async {
    Map<String, dynamic> m;
    try {
      m = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    if (m['hs'] == 1) {
      setState(() {
        _peerName = (m['name'] as String?) ?? 'Partner';
        _peerLang = (m['lang'] as String?) ?? '';
        _peerGender = genderFromString((m['g'] as String?) ?? 'male');
      });
      return;
    }
    // A spoken message: 'o' = their language (original), 't' = my language.
    final String original = (m['o'] as String?) ?? '';
    final String translation = (m['t'] as String?) ?? '';
    final Gender g = genderFromString((m['g'] as String?) ?? 'male');
    if (translation.isEmpty) return;
    setState(() => _msgs.add(_Msg(false, original, translation)));
    _autoScroll();
    _speakIncoming(translation, g);
  }

  /// Speak an incoming translation out loud (my language, their gender's voice).
  /// In hands-free mode, go deaf while it plays so the mic can't hear the speaker.
  void _speakIncoming(String translation, Gender g) {
    if (_handsFree) {
      _playing = true;
      _asrSub?.cancel();
      _recognizer.cancel();
      if (mounted) setState(() => _partial = '');
    }
    void resume() {
      if (!_handsFree) return;
      _playing = false;
      _armListen();
    }

    _synth.speak(translation, widget.myLang, voiceGender: genderToString(g)).listen(
      (SynthEvent e) {
        if (e is SynthCompleted) resume();
      },
      onError: (_) => resume(),
      onDone: resume,
    );
  }

  // ---- hands-free continuous loop ----

  void _setHandsFree(bool on) {
    setState(() => _handsFree = on);
    if (on) {
      _talkWatchdog?.cancel();
      _listening = false;
      _loopRunning = true;
      _armListen();
    } else {
      _loopRunning = false;
      _asrSub?.cancel();
      _recognizer.cancel();
      setState(() => _partial = '');
    }
  }

  /// Listen for one utterance; on the natural pause (final) translate + send,
  /// then re-arm — unless we're currently speaking an incoming message.
  void _armListen() {
    if (!_handsFree || !_loopRunning || _playing || !mounted) return;
    _asrSub?.cancel();
    _lastPartial = '';
    if (mounted) setState(() => _listening = true);
    // Re-arm exactly once when this session ends — whether via a final result,
    // an error, or the (unreliable) done callback. Don't depend on onDone alone.
    bool ended = false;
    void endSession() {
      if (ended) return;
      ended = true;
      _rearmSoon();
    }

    debugPrint('[paired] hands-free: listening (${widget.myLang})');
    _asrSub = _recognizer.start(widget.myLang).listen(
      (AsrEvent e) {
        switch (e) {
          case AsrPartial(:final text):
            _lastPartial = text;
            if (mounted) setState(() => _partial = text);
          case AsrFinal(:final text):
            final String t = text.trim();
            if (mounted) setState(() => _partial = '');
            debugPrint('[paired] hands-free final: "$t"');
            if (t.isNotEmpty) unawaited(_translateAndSend(t));
            endSession();
        }
      },
      onError: (Object e) {
        debugPrint('[paired] hands-free asr error: $e');
        endSession();
      },
      onDone: endSession,
    );
  }

  void _rearmSoon() {
    if (mounted) setState(() => _listening = false);
    if (!_handsFree || !_loopRunning) return;
    Timer(const Duration(milliseconds: 300), () {
      if (_handsFree && _loopRunning && !_playing) _armListen();
    });
  }

  // ---- talking ----

  void _toggleTalk() {
    if (_listening) {
      // User taps Stop: unstick the UI immediately — do NOT wait on the
      // recognizer's final/done (which didn't fire reliably on some phones).
      setState(() => _listening = false);
      _recognizer.finish();
      // If a final doesn't arrive shortly, use the last partial so the turn
      // still goes through.
      final String fallback = _lastPartial;
      Timer(const Duration(milliseconds: 1200), () {
        if (!_turnDone) _finishTurn(fallback);
      });
      return;
    }
    _asrSub?.cancel();
    _lastPartial = '';
    _turnDone = false;
    setState(() {
      _listening = true;
      _partial = '';
    });
    _asrSub = _recognizer.start(widget.myLang).listen(
      (AsrEvent e) {
        switch (e) {
          case AsrPartial(:final text):
            _lastPartial = text;
            if (mounted) setState(() => _partial = text);
          case AsrFinal(:final text):
            _finishTurn(text);
        }
      },
      onError: (_) {
        if (mounted) setState(() => _listening = false);
      },
      onDone: () {
        if (mounted) setState(() => _listening = false);
      },
    );
    // Watchdog: never let the button stay stuck if neither a final nor a stop
    // tap ever lands (e.g. recognizer hangs).
    _talkWatchdog?.cancel();
    _talkWatchdog = Timer(const Duration(seconds: 12), () {
      if (_listening && !_turnDone) {
        _recognizer.finish();
        _finishTurn(_lastPartial);
      }
    });
  }

  /// Exactly-once end-of-turn: reset the UI, then translate + send.
  void _finishTurn(String text) {
    if (_turnDone) return;
    _turnDone = true;
    _talkWatchdog?.cancel();
    if (mounted) {
      setState(() {
        _listening = false;
        _partial = '';
      });
    }
    unawaited(_translateAndSend(text));
  }

  Future<void> _translateAndSend(String text) async {
    final String t = text.trim();
    if (t.isEmpty || _peerLang.isEmpty || _peerId == null) return;
    String translation = '';
    try {
      await for (final MtEvent e
          in _translator.translate(t, widget.myLang, _peerLang)) {
        if (e is MtFinal) translation = e.text;
      }
    } catch (_) {}
    if (translation.isEmpty) return;
    setState(() => _msgs.add(_Msg(true, t, translation)));
    _autoScroll();
    final String msg = jsonEncode({
      'o': t,
      't': translation,
      'g': genderToString(_myGender),
    });
    _link.send(_peerId!, _bytes(msg));
  }

  void _autoScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  Uint8List _bytes(String s) => Uint8List.fromList(utf8.encode(s));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_stage == _Stage.connected
            ? 'Talking with ${_peerName.isEmpty ? 'partner' : _peerName}'
            : 'Paired conversation'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: switch (_stage) {
          _Stage.role => _roleView(),
          _Stage.hosting => _waitingView('Hosting'),
          _Stage.joining => _joiningView(),
          _Stage.connected => _conversationView(),
        },
      ),
    );
  }

  Widget _roleView() {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text('Connect two phones to talk hands-free.\nBoth phones need Bluetooth on.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Theme.of(context).colorScheme.outline)),
        const SizedBox(height: 28),
        FilledButton.icon(
          onPressed: _host,
          icon: const Icon(Icons.wifi_tethering),
          label: const Text('Host'),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _join,
          icon: const Icon(Icons.search),
          label: const Text('Join'),
        ),
        const SizedBox(height: 12),
        const Text('One phone taps Host, the other taps Join.',
            textAlign: TextAlign.center),
        if (_status.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text(_status, style: const TextStyle(color: Colors.redAccent)),
        ],
      ],
    );
  }

  Widget _waitingView(String title) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(_status),
        ],
      ),
    );
  }

  Widget _joiningView() {
    return Column(
      children: [
        Row(children: [
          const SizedBox(
              width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 12),
          Expanded(child: Text(_status)),
        ]),
        const SizedBox(height: 16),
        Expanded(
          child: _found.isEmpty
              ? const Center(child: Text('No phones found yet…'))
              : ListView(
                  children: [
                    for (final Peer p in _found)
                      Card(
                        child: ListTile(
                          leading: const Icon(Icons.smartphone),
                          title: Text(p.name),
                          trailing: const Icon(Icons.link),
                          onTap: () => _connectTo(p),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _conversationView() {
    return Column(
      children: [
        Expanded(
          child: _msgs.isEmpty
              ? Center(
                  child: Text(
                      'Connected. Tap the button, speak, tap Stop — your partner hears it in ${_peerLang.isEmpty ? 'their language' : languageName(_peerLang)}.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Theme.of(context).colorScheme.outline)),
                )
              : ListView.builder(
                  controller: _scroll,
                  itemCount: _msgs.length,
                  itemBuilder: (_, i) {
                    final _Msg m = _msgs[i];
                    return Align(
                      alignment: m.mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        padding: const EdgeInsets.all(10),
                        constraints: BoxConstraints(
                            maxWidth: MediaQuery.of(context).size.width * 0.78),
                        decoration: BoxDecoration(
                          color: m.mine
                              ? Theme.of(context).colorScheme.primaryContainer
                              : Theme.of(context).colorScheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(m.mine ? m.translation : m.translation,
                                style: const TextStyle(
                                    fontSize: 17, fontWeight: FontWeight.w600)),
                            const SizedBox(height: 2),
                            Text(m.mine ? m.original : m.original,
                                style: TextStyle(
                                    fontSize: 13,
                                    color: Theme.of(context).colorScheme.outline)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
        if (_partial.isNotEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text('🎙  $_partial',
                style: TextStyle(color: Theme.of(context).colorScheme.outline)),
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Hands-free (no earbuds)'),
          subtitle: const Text('Listens continuously, speaks out loud'),
          value: _handsFree,
          onChanged: _peerLang.isEmpty ? null : _setHandsFree,
        ),
        const SizedBox(height: 4),
        if (_handsFree)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 16),
            decoration: BoxDecoration(
              color: _playing
                  ? Theme.of(context).colorScheme.tertiaryContainer
                  : _listening
                      ? Theme.of(context).colorScheme.primaryContainer
                      : Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(_playing
                    ? Icons.volume_up
                    : _listening
                        ? Icons.mic
                        : Icons.hourglass_empty),
                const SizedBox(width: 8),
                Text(_playing
                    ? 'Speaking…'
                    : _listening
                        ? 'Listening — just talk'
                        : '…'),
              ],
            ),
          )
        else
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _peerLang.isEmpty ? null : _toggleTalk,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 18),
                backgroundColor: _listening ? Colors.red : null,
              ),
              icon: Icon(_listening ? Icons.stop : Icons.mic),
              label: Text(_listening ? 'Stop' : 'Tap to talk'),
            ),
          ),
      ],
    );
  }
}

extension _Let<T> on T? {
  void let(void Function(T) f) {
    final T? v = this;
    if (v != null) f(v);
  }
}
