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
import 'dart:io' show Platform;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../app_prefs.dart';
import '../languages.dart';
import '../i18n/i18n.dart';
import '../taki.dart';
import 'taki_ui.dart';
import '../phrasebook/thai_gender.dart';
import '../pipeline/adapters/gemini_translator.dart';
import '../pipeline/adapters/slang_gloss_translator.dart';
import '../pipeline/adapters/genderizing_translator.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/hybrid_translator.dart';
import '../pipeline/adapters/peer_translator.dart';
import '../license/license_service.dart';
import '../pipeline/adapters/composite_peer_link.dart';
import '../pipeline/adapters/deepgram_streaming_recognizer.dart';
import '../pipeline/adapters/hybrid_speech_recognizer.dart';
import '../pipeline/adapters/lan_peer_link.dart';
import '../pipeline/adapters/nearby_peer_link.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/adapters/platform_speech_recognizer.dart';
import '../pipeline/adapters/whisper_mic_recognizer.dart';
import '../pipeline/adapters/streaming_mic_recognizer.dart';
import '../pipeline/peer_link.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/speech_recognizer.dart';
import '../pipeline/synthesizer.dart';
import '../pipeline/translator.dart';
import '../safety/profanity.dart';
import '../saved/conversation_saver.dart';
import '../saved/saved_store.dart';
import '../services/background_link.dart';

enum _Stage { role, hosting, joining, connected }

class _Msg {
  _Msg(this.mine, this.original, this.translation);
  final bool mine;
  final String original;
  final String translation;
}

class PairedScreen extends StatefulWidget {
  const PairedScreen(
      {super.key, required this.prefs, required this.myLang, this.autoHost = false});

  final AppPrefs prefs;
  final String myLang;

  /// Start hosting immediately (Counter Mode desktops: the clerk's machine is
  /// always the host — skip the role screen; also used by TAKI_AUTOHOST dev
  /// launches for automated testing).
  final bool autoHost;

  @override
  State<PairedScreen> createState() => _PairedScreenState();
}

class _PairedScreenState extends State<PairedScreen> {
  static final Color _c = takiFn('phonelink').base; // cyan
  // Desktop (Counter Mode) has no Google Nearby — it hosts over the LAN.
  // Phones run BOTH transports so one list shows nearby phones AND computers.
  static final bool _isDesktop =
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  final PeerLink _link = _isDesktop
      ? LanPeerLink.paired()
      : CompositePeerLink(
          <PeerLink>[NearbyPeerLink.paired(), LanPeerLink.paired()]);
  // Tap-to-talk. Desktop (Counter Mode) uses the PREMIUM cloud STT — Deepgram
  // nova-3 streaming (professional accuracy, live partials while held) — with a
  // Deepgram key set + online; else local Whisper (offline, also Khmer/Swahili).
  // autoEndpoint:false so a pause mid-hold doesn't cut the turn — the release
  // (finish()) is the boundary. Phones use the platform recognizer.
  late final SpeechRecognizer _recognizer = _isDesktop
      ? HybridSpeechRecognizer(
          DeepgramStreamingRecognizer(() => widget.prefs.deepgramApiKey,
              autoEndpoint: false),
          WhisperMicRecognizer(),
          () => widget.prefs.deepgramApiKey.isNotEmpty && _proCloudOk(),
        )
      : PlatformSpeechRecognizer(pauseFor: const Duration(milliseconds: 1500));
  // Hands-free uses the cloud streaming recognizer (continuous; the platform one
  // times out / gets throttled when re-armed in a loop). allowBluetoothMic so an
  // earbud mic is used when earbuds are in (talk with the phone in your pocket).
  late final StreamingMicRecognizer _streamMic = StreamingMicRecognizer(
      () => widget.prefs.googleApiKey,
      allowBluetoothMic: true,
      // Loudness gate on the phone mic (no earbuds): only close/direct speech is
      // recognized, so the other person across the table isn't picked up.
      gateRms: 900);
  late final GoogleCloudTts _cloudTts = GoogleCloudTts(
      () => widget.prefs.googleApiKey,
      gain: () => widget.prefs.volumeBoost);
  late final Synthesizer _synth = HybridSynthesizer(
    _cloudTts,
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty && _proCloudOk(),
  );

  /// Desktop Pro premium cloud engines are license-gated; phones (free app) are
  /// always allowed (the license only applies to the desktop edition).
  bool _proCloudOk() => !_isDesktop || LicenseService.instance.licensed.value;

  Gender get _myGender => genderFromString(widget.prefs.ownerGender);
  Gender _peerGender = Gender.male; // learned at handshake (default)

  // Translate MY speech into the peer's language, as a $myGender speaker.
  // Slang comprehension wraps the engine: the speaker's whole-utterance slang is
  // sent to the other phone as its MEANING (in the recipient's language), not a
  // literal reading; slang inside a sentence gets a compact gloss appended.
  late final Translator _translator = SlangGlossTranslator(HybridTranslator(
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
  ));

  // Incoming 'raw' text (sender had no engine): WE translate it into our
  // language — plain hybrid, no gender wrap (the sender's gender is applied
  // separately for Thai).
  /// True when the peer offered to translate for us AND we can't ourselves.
  bool _peerSharesCloud = false;

  /// Buddy-Pass, ask side: routes our text through the peer's subscription.
  late final PeerTranslator _peerTranslator = PeerTranslator(
    send: (String json) async => _peerId.let((id) => _link.send(id, _bytes(json))),
  );

  /// Buddy-Pass, answer side: translate for a friend on OUR subscription.
  ///
  /// Refuses unless we are genuinely entitled — a peer can claim anything, so
  /// the check lives HERE rather than trusting that we only get asked when we
  /// advertised. Answering with an empty `t` is an explicit "I can't", which
  /// makes their side fall back to its own offline engine immediately instead
  /// of waiting out the timeout.
  Future<void> _answerPeerTranslation(Map<String, dynamic> m) async {
    final int? id = (m['id'] as num?)?.toInt();
    if (id == null) return;
    String out = '';
    if (widget.prefs.cloudEntitled) {
      final String o = (m['o'] as String?) ?? '';
      final String sl = (m['sl'] as String?) ?? _peerLang;
      final String tl = (m['tl'] as String?) ?? widget.myLang;
      if (o.isNotEmpty) {
        try {
          await for (final MtEvent e in _rxTranslator.translate(o, sl, tl)) {
            if (e is MtFinal) out = e.text;
          }
        } catch (_) {/* answer empty — they fall back locally */}
      }
    }
    _peerId.let((pid) => _link.send(
        pid, _bytes(jsonEncode({PeerMt.answer: 1, 'id': id, 't': out}))));
  }

  late final Translator _rxTranslator = HybridTranslator(
    GoogleCloudTranslator(() => widget.prefs.googleApiKey),
    OfflineTranslator(),
    (_) => widget.prefs.googleApiKey.isNotEmpty,
  );
  final TextEditingController _typeCtl = TextEditingController();

  StreamSubscription<PeerEvent>? _linkSub;
  StreamSubscription<AsrEvent>? _asrSub;

  _Stage _stage = _Stage.role;
  String _status = '';
  final List<Peer> _found = [];
  String? _peerId;
  String _peerName = '';
  String _peerLang = '';
  bool _listening = false;
  // True when the CURRENT hold-to-talk session is using the on-device / Deepgram
  // recognizer (either because there's no cloud key, or the cloud mic failed and
  // we fell back). Drives how _endHold stops + reads the transcript.
  bool _usingDeviceMic = false;
  String _partial = '';
  String _lastPartial = ''; // newest partial — sent on release
  Timer? _talkWatchdog;
  // Hands-free (no earbuds): continuous CLOUD streaming + speaker output. The
  // phone goes deaf while it speaks an incoming translation, so it never hears
  // itself; cross-talk is filtered because each phone recognizes only its lang.
  bool _handsFree = false;
  bool _playing = false; // currently speaking an incoming message out loud
  StreamSubscription<SttPhrase>? _hfSub;
  String _hfInterim = '';
  DateTime _hfChangedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Timer? _hfTicker;
  int _hfSpokenLen = 0; // chars of the current (growing) utterance already sent
  // "Partner is talking" — a heartbeat each side sends while its user speaks.
  DateTime _lastTalkSent = DateTime.fromMillisecondsSinceEpoch(0);
  bool _partnerTalking = false;
  Timer? _partnerTalkClear;
  final List<_Msg> _msgs = [];
  final ScrollController _scroll = ScrollController();
  SavedStore? _saved;

  Future<void> _saveTranscript() async {
    if (_msgs.isEmpty) return;
    _saved ??= await SavedStore.load();
    if (!mounted) return;
    final bool ok = await saveConversationWithDetails(
      context,
      _saved!,
      kind: 'Phone Link',
      langs:
          '${languageLabel(widget.myLang)} ⇄ ${languageLabel(_peerLang)}',
      lines: _msgs
          .map((m) => <String, dynamic>{
                'mine': m.mine,
                'primary': m.translation,
                'secondary': m.original,
              })
          .toList(),
    );
    if (ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('pl_transcriptSaved'))));
    }
  }

  String get _myName {
    // Prefer the person's own first name (set at first run / Settings) so the
    // other side can show WHO they're talking with. Fall back to the machine
    // name on a desktop terminal (tells a joining phone which computer this is)
    // or the language label as a last resort.
    final String name = widget.prefs.studentName.trim();
    final String l = name.isNotEmpty
        ? name
        : (_isDesktop ? Platform.localHostname : languageLabel(widget.myLang));
    return l.length > 20 ? l.substring(0, 20) : l;
  }

  @override
  void initState() {
    super.initState();
    _linkSub = _link.events.listen(_onPeerEvent);
    if (widget.autoHost) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _host());
    }
  }

  @override
  void dispose() {
    _handsFree = false;
    _partnerTalkClear?.cancel();
    _hfTicker?.cancel();
    _hfSub?.cancel();
    _streamMic.dispose();
    _talkWatchdog?.cancel();
    _asrSub?.cancel();
    _recognizer.cancel();
    _typeCtl.dispose();
    _linkSub?.cancel();
    _link.stop();
    _synth.stop();
    _scroll.dispose();
    if (!_isDesktop) BackgroundLink.stop(); // Android foreground service only
    super.dispose();
  }

  Future<bool> _ensurePermissions() async {
    if (_isDesktop) return true; // LAN transport needs no runtime permissions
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
    if (!ok && mounted) setState(() => _status = tr('pl_permissionRequired'));
    return ok;
  }

  /// The pairing code shown by the host / typed by the joiner. Empty until a
  /// session starts. Without it, anything on the same wifi could join a live
  /// Counter Mode conversation, read it, and inject text spoken aloud.
  String _pairCode = '';

  Future<void> _host() async {
    debugPrint('[peer] role=HOST name="$_myName"');
    // Fresh code per session, shown large so the customer can read it off.
    _pairCode = LanPeerLink.newPairingCode();
    _applyPairCode();
    // Nearby needs the permissions; the LAN side works without them, so a
    // denial no longer aborts — a computer/phone on the same Wi-Fi still works.
    await _ensurePermissions();
    // The permission sheet is modal — the user can leave while it's up.
    if (!mounted) return;
    setState(() {
      _stage = _Stage.hosting;
      // On a computer the "other phone" wording is wrong — it's waiting for the
      // customer's phone to connect.
      _status = tr(_isDesktop ? 'pl_waitingForPhone' : 'pl_waitingForJoin');
    });
    await _link.advertise(_myName);
  }

  /// Give the code to the transport(s). Nearby does its own pairing, so this
  /// only affects the LAN link (Composite forwards it for us on phones).
  void _applyPairCode() {
    final PeerLink l = _link;
    if (l is LanPeerLink) {
      l.sessionPin = _pairCode.isEmpty ? null : _pairCode;
    } else if (l is CompositePeerLink) {
      l.sessionPin = _pairCode.isEmpty ? null : _pairCode;
    }
  }

  Future<void> _join() async {
    debugPrint('[peer] role=JOIN name="$_myName"');
    await _ensurePermissions();
    if (!mounted) return;
    setState(() {
      _stage = _Stage.joining;
      _status = tr('pl_lookingForPhone');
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
        setState(() => _status = trv('pl_connectingTo', {'name': peer.name}));
      case PeerConnected(:final peer):
        _peerId = peer.id;
        setState(() {
          _stage = _Stage.connected;
          _status = '';
        });
        _sendHandshake();
        // Keep the link alive when the app is backgrounded (open Maps/Photos).
        if (!_isDesktop) BackgroundLink.start(peer.name);
      case PeerDisconnected():
        if (!_isDesktop) BackgroundLink.stop();
        setState(() {
          _stage = _Stage.role;
          _status = tr('pl_disconnected');
          _peerId = null;
        });
      case PeerData(:final bytes):
        _onData(bytes);
      case PeerError(:final message):
        setState(() => _status = message);
    }
  }

  /// Ask for the code shown on the host, then connect. Cancelling here connects
  /// to nothing — better than joining and being silently refused.
  Future<void> _connectTo(Peer p) async {
    final String? code = await askPairingCode(context, p.name, _c);
    if (code == null || !mounted) return;
    _pairCode = code;
    _applyPairCode();
    setState(() => _status = trv('pl_connectingTo', {'name': p.name}));
    _link.connect(_myName, p.id);
  }



  void _sendHandshake() {
    final String msg = jsonEncode({
      'hs': 1,
      'name': _myName,
      'lang': widget.myLang,
      'g': genderToString(_myGender),
      // Buddy-Pass: tell the other phone we can translate on its behalf. Only
      // true when WE actually have cloud entitlement — otherwise we'd promise
      // an upgrade and hand back our own offline quality.
      if (widget.prefs.cloudEntitled) PeerMt.shares: 1,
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
        _peerName = (m['name'] as String?) ?? tr('pl_partner');
        _peerLang = (m['lang'] as String?) ?? '';
        _peerGender = genderFromString((m['g'] as String?) ?? 'male');
        // Only worth using if WE can't already do it ourselves.
        _peerSharesCloud =
            m[PeerMt.shares] == 1 && !widget.prefs.cloudEntitled;
      });
      return;
    }
    // Buddy-Pass, answer side: our friend asked us to translate for them.
    if (m[PeerMt.request] == 1) {
      await _answerPeerTranslation(m);
      return;
    }
    if (_peerTranslator.handleMessage(m)) return;
    if (m['talk'] == 1) {
      // Partner is speaking — show the indicator; auto-clear if no heartbeat
      // arrives for a bit (they stopped).
      _partnerTalkClear?.cancel();
      if (mounted) setState(() => _partnerTalking = true);
      _partnerTalkClear = Timer(const Duration(milliseconds: 2500), () {
        if (mounted) setState(() => _partnerTalking = false);
      });
      return;
    }
    if (m['raw'] == 1) {
      // The sender had no translation engine (keyless desktop) — WE translate
      // their original into our language locally.
      final String original = (m['o'] as String?) ?? '';
      final String sl = (m['sl'] as String?) ?? _peerLang;
      final Gender g = genderFromString((m['g'] as String?) ?? 'male');
      if (original.isEmpty) return;
      _partnerTalkClear?.cancel();
      String t = '';
      try {
        await for (final MtEvent e
            in _rxTranslator.translate(original, sl, widget.myLang)) {
          if (e is MtFinal) t = e.text;
        }
      } catch (_) {}
      if (t.isEmpty) t = original; // last resort: show it untranslated
      if (languageFor(widget.myLang).mtCode == 'th') {
        // Their words in Thai must carry THEIR gender's particles.
        t = genderizeThai(t, g, isQuestion: original.trim().endsWith('?'));
      }
      if (!mounted) return;
      setState(() {
        _partnerTalking = false;
        _msgs.add(_Msg(false, original, t));
      });
      _autoScroll();
      _speakIncoming(t, g);
      return;
    }
    // A spoken message: 'o' = their language (original), 't' = my language.
    final String original = (m['o'] as String?) ?? '';
    final String translation = (m['t'] as String?) ?? '';
    final Gender g = genderFromString((m['g'] as String?) ?? 'male');
    if (translation.isEmpty) return;
    // Their sentence arrived → they're no longer "talking".
    _partnerTalkClear?.cancel();
    setState(() {
      _partnerTalking = false;
      _msgs.add(_Msg(false, original, translation));
    });
    _autoScroll();
    _speakIncoming(translation, g);
  }

  /// Speak an incoming translation out loud (my language, their gender's voice).
  /// In hands-free mode, MUTE the mic while it plays (stop the stream) so the
  /// phone can't hear its own speaker, then resume listening when done.
  Future<void> _speakIncoming(String translation, Gender g) async {
    if (_handsFree) {
      _playing = true;
      _hfInterim = '';
      _hfSpokenLen = 0;
      _hfSub?.cancel();
      _streamMic.stop();
      if (mounted) {
        setState(() {
          _listening = false;
          _partial = '';
        });
      }
      // Re-check earbuds each time so unplugging mid-call switches the output
      // back to the earpiece (not the loudspeaker).
      final bool earbuds = await _streamMic.hasBluetoothMic();
      await _cloudTts.setEarpiece(!earbuds);
    }
    void resume() {
      if (!_handsFree || _playing == false) {
        _playing = false;
        return;
      }
      _playing = false;
      _startHandsFree();
    }

    _synth.speak(translation, widget.myLang, voiceGender: genderToString(g)).listen(
      (SynthEvent e) {
        if (e is SynthCompleted) resume();
      },
      onError: (_) => resume(),
      onDone: resume,
    );
  }

  // ---- hands-free: continuous CLOUD streaming (the platform recognizer can't
  // do continuous — it times out in ~2s and Android throttles restarts). ----

  Future<void> _setHandsFree(bool on) async {
    if (on && widget.prefs.googleApiKey.isEmpty) {
      setState(() => _status = tr('pl_handsFreeNeedsKey'));
      return;
    }
    setState(() => _handsFree = on);
    if (on) {
      // Earbuds in → earbud mic + earbud output (talk with phone away).
      // No earbuds → built-in mic + EARPIECE (hold to ear, phone-call style).
      final bool earbuds = await _streamMic.hasBluetoothMic();
      await _cloudTts.setEarpiece(!earbuds);
      debugPrint('[paired] hands-free on (earbuds=$earbuds)');
      _talkWatchdog?.cancel();
      _asrSub?.cancel();
      _recognizer.cancel();
      _listening = false;
      if (_handsFree) _startHandsFree();
    } else {
      await _cloudTts.setEarpiece(false);
      _stopHandsFree();
    }
  }

  void _startHandsFree() {
    _hfInterim = '';
    _hfSpokenLen = 0;
    _hfTicker?.cancel();
    _hfTicker = Timer.periodic(const Duration(milliseconds: 400), (_) => _hfTick());
    debugPrint('[paired] hands-free: streaming (${widget.myLang})');
    _hfSub = _streamMic.start(widget.myLang).listen(
      (SttPhrase p) {
        if (_playing) return; // deaf while our speaker is talking
        if (p.isFinal) {
          // Google may merge several of your word-pauses into one ever-growing
          // utterance and only finalize much later. Send just the unsent tail.
          final bool lowConf = p.confidence > 0 && p.confidence < 0.6;
          if (lowConf) {
            debugPrint('[paired] hands-free DROP low-conf '
                '${p.confidence.toStringAsFixed(2)}');
          } else {
            _hfSend(p.text);
          }
          _hfInterim = '';
          _hfSpokenLen = 0;
          if (mounted) setState(() => _partial = '');
        } else {
          final String t = p.text;
          // Interim shrank → a new utterance began; reset our sent marker.
          if (t.length < _hfSpokenLen) _hfSpokenLen = 0;
          _hfInterim = t;
          _hfChangedAt = DateTime.now();
          if (t.trim().isNotEmpty) _heartbeatTalking();
          if (mounted) {
            setState(() {
              _listening = true;
              _partial = t;
            });
          }
        }
      },
      onError: (Object e) => debugPrint('[paired] hands-free stream error: $e'),
    );
    if (mounted) setState(() => _listening = true);
  }

  /// On a pause (interim stable ~1.2s), send the new tail — without clearing the
  /// interim, since Google keeps growing the same utterance across your pauses.
  void _hfTick() {
    if (!_handsFree || _playing) return;
    if (_hfInterim.length <= _hfSpokenLen) return; // nothing new settled
    if (DateTime.now().difference(_hfChangedAt).inMilliseconds >= 1200) {
      _hfSend(_hfInterim);
    }
  }

  /// Send only the part of [full] we haven't already sent (tracks _hfSpokenLen),
  /// so a growing/merged utterance never re-sends the whole thing (no repeats).
  void _hfSend(String full) {
    if (_hfSpokenLen > full.length) _hfSpokenLen = full.length;
    final String newPart = full.substring(_hfSpokenLen).trim();
    _hfSpokenLen = full.length;
    if (newPart.isEmpty) return;
    debugPrint('[paired] hands-free send: "$newPart"');
    unawaited(_translateAndSend(newPart));
  }

  void _stopHandsFree() {
    _hfTicker?.cancel();
    _hfSub?.cancel();
    _streamMic.stop();
    _hfInterim = '';
    if (mounted) {
      setState(() {
        _listening = false;
        _partial = '';
      });
    }
  }

  // ---- hold-to-talk (push-to-talk) ----
  // Record ONLY while the button is held; release ends the turn and sends. This
  // lets both people talk at once (each holds their own button, conversations can
  // overlap), and it avoids the silence-cutoff that was ending turns instantly —
  // especially on the Thai side, where the device recognizer can't run.

  bool get _cloudMic => widget.prefs.googleApiKey.isNotEmpty;

  void _startHold() {
    if (_listening || _peerLang.isEmpty) return;
    _asrSub?.cancel();
    _hfSub?.cancel();
    _lastPartial = '';
    _usingDeviceMic = false;
    setState(() {
      _listening = true;
      _partial = '';
    });
    if (_cloudMic) {
      // Cloud streaming mic: continuous, covers every language (incl. Thai), and
      // never auto-cuts on a pause — perfect for "record while held".
      bool gotAny = false;
      _hfSub = _streamMic.start(widget.myLang).listen(
        (SttPhrase p) {
          gotAny = true;
          _lastPartial = p.text;
          if (p.text.trim().isNotEmpty) _heartbeatTalking();
          if (mounted) setState(() => _partial = p.text);
        },
        onError: (Object e) {
          // The cloud STT can be unavailable (Speech-to-Text API not enabled on
          // the key, offline, quota). Rather than go silent, seamlessly fall
          // back to the on-device / Deepgram recognizer if the user is still
          // holding and nothing was captured yet.
          debugPrint('[paired] cloud mic failed, falling back to device: $e');
          if (!gotAny && _listening && !_usingDeviceMic) {
            unawaited(_streamMic.stop());
            _hfSub?.cancel();
            _hfSub = null;
            _startDeviceRecognizer();
          }
        },
      );
    } else {
      // No cloud key: the device recognizer straight away.
      _startDeviceRecognizer();
    }
    // Safety: a held button shouldn't record forever (stuck finger / glitch).
    _talkWatchdog?.cancel();
    _talkWatchdog = Timer(const Duration(seconds: 30), () {
      if (_listening) _endHold();
    });
  }

  /// Start the on-device (phone) / Deepgram-or-Whisper (desktop) recognizer for
  /// the current hold — used when there's no cloud key OR the cloud mic failed.
  void _startDeviceRecognizer() {
    _usingDeviceMic = true;
    _asrSub = _recognizer.start(widget.myLang).listen(
      (AsrEvent e) {
        switch (e) {
          case AsrPartial(:final text):
            _lastPartial = text;
            if (text.trim().isNotEmpty) _heartbeatTalking();
            if (mounted) setState(() => _partial = text);
          case AsrFinal(:final text):
            if (text.trim().isNotEmpty) {
              _lastPartial = text;
              // Non-streaming (Whisper on desktop): the transcript arrives AFTER
              // the user released, so send it here — _endHold already returned
              // without reading _lastPartial.
              if (_isDesktop && !_listening) {
                unawaited(_translateAndSend(text.trim()));
              }
            }
        }
      },
      onError: (_) {},
    );
  }

  /// Released the button: stop recording, then translate + send what was heard.
  Future<void> _endHold() async {
    if (!_listening) return; // guard against double-fire (watchdog + release)
    _talkWatchdog?.cancel();
    setState(() {
      _listening = false;
      _partial = '';
    });
    // Stop whichever recognizer this hold actually used (the cloud mic may have
    // failed over to the device one mid-hold — see _startDeviceRecognizer).
    if (!_usingDeviceMic) {
      await _hfSub?.cancel();
      _hfSub = null;
      await _streamMic.stop();
    } else if (_isDesktop) {
      // Whisper/Deepgram: transcribe the held clip; the AsrFinal handler sends
      // the result (it arrives async). Keep the subscription alive for it.
      _lastPartial = '';
      await _recognizer.finish();
      return;
    } else {
      await _asrSub?.cancel();
      _asrSub = null;
      await _recognizer.cancel();
    }
    final String text = _lastPartial.trim();
    _lastPartial = '';
    if (text.isNotEmpty) unawaited(_translateAndSend(text));
  }

  Future<void> _translateAndSend(String text) async {
    final String raw = text.trim();
    if (raw.isEmpty || _peerLang.isEmpty || _peerId == null) return;
    // Content filter (Settings toggle, ON by default): YOU see a slur you said
    // as "f***" (so you notice); your partner gets it REMOVED entirely. When the
    // censor is OFF, everything passes through verbatim.
    final bool censor = widget.prefs.censor.value;
    final String myDisplay =
        censor ? maskProfanityDisplay(raw, widget.myLang) : raw;
    final String forPeer = censor ? stripProfanity(raw, widget.myLang) : raw;
    if (forPeer.trim().isEmpty) {
      _addMsg(_Msg(true, myDisplay, ''));
      return; // said only a slur → send the partner nothing
    }
    String translation = '';
    // BUDDY-PASS: when our friend has a subscription and we don't, ask THEIR
    // phone first — same conversation, their cloud quality, their minutes.
    // Tried before our own engine, not after: our offline engine would happily
    // return a mediocre answer and we'd never ask, which is the whole point.
    if (_peerSharesCloud) {
      try {
        await for (final MtEvent e
            in _peerTranslator.translate(forPeer, widget.myLang, _peerLang)) {
          if (e is MtFinal) translation = e.text;
        }
      } catch (_) {/* peer refused, timed out or walked away — fall through */}
    }
    if (translation.isEmpty) {
      try {
        await for (final MtEvent e
            in _translator.translate(forPeer, widget.myLang, _peerLang)) {
          if (e is MtFinal) translation = e.text;
        }
      } catch (_) {}
    }
    // Target-side filter: a clean source can translate to a swear in the peer's
    // language — strip it so they're not offended (only when censoring).
    if (censor) translation = stripProfanity(translation, _peerLang);
    if (translation.isEmpty) {
      // No usable translation engine on THIS device (e.g. a keyless desktop:
      // no ML Kit on Windows, no cloud key yet) — send the original marked
      // 'raw' and let the RECEIVER translate it locally; phones always carry
      // engines. 'sl' = the language the text is in.
      _addMsg(_Msg(true, myDisplay, ''));
      _link.send(
          _peerId!,
          _bytes(jsonEncode({
            'o': forPeer,
            'raw': 1,
            'sl': widget.myLang,
            'g': genderToString(_myGender),
          })));
      return;
    }
    _addMsg(_Msg(true, myDisplay, translation));
    // Peer receives the STRIPPED original + clean translation.
    final String msg = jsonEncode({
      'o': forPeer,
      't': translation,
      'g': genderToString(_myGender),
    });
    _link.send(_peerId!, _bytes(msg));
    // Counter Mode: the computer may be the ONLY device (customer has no phone
    // / dead battery), so it must also SPEAK the outgoing translation aloud in
    // the peer's language for the person standing at the counter.
    if (_isDesktop) {
      unawaited(_synth
          .speak(translation, _peerLang, voiceGender: genderToString(_myGender))
          .drain<void>()
          .catchError((_) {}));
    }
  }

  /// Append a bubble and refresh — safe to call after an await.
  ///
  /// Translation and send are fire-and-forget (`unawaited`) and the LAN link
  /// deliberately outlives this screen, so a message can land after the user has
  /// backed out. `setState` then throws "called after dispose". The list itself
  /// is just a field, so mutate it either way and only rebuild if we're still
  /// mounted — the transcript stays correct if the screen is reopened.
  void _addMsg(_Msg m) {
    _msgs.add(m);
    // Cap the in-memory transcript so a long counter shift can't grow unbounded
    // (Interpreter uses the same 200). Saving happens from this list, so keep it
    // generous — this is a memory backstop, not a UX limit.
    if (_msgs.length > 200) _msgs.removeAt(0);
    if (!mounted) return;
    setState(() {});
    _autoScroll();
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

  /// Tell the peer "I'm talking" — throttled to a heartbeat (~1.5s) so it can
  /// show a "Partner is talking…" indicator while I form my sentence.
  void _heartbeatTalking() {
    final String? id = _peerId;
    if (id == null) return;
    final DateTime now = DateTime.now();
    if (now.difference(_lastTalkSent).inMilliseconds < 1500) return;
    _lastTalkSent = now;
    _link.send(id, _bytes(jsonEncode({'talk': 1})));
  }

  /// Confirm before leaving a live conversation, so an accidental Back press
  /// can't drop the connection. (To multitask, the user presses Home — the
  /// foreground service keeps the link alive in the background.)
  Future<void> _confirmLeave() async {
    final bool? leave = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: T.surface,
        title: Text(tr('pl_leaveTitle'),
            style: TextStyle(color: T.text, fontWeight: FontWeight.w800)),
        content: Text(
            tr('pl_leaveBody'),
            style: TextStyle(color: T.subtext, height: 1.4)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('pl_stay'),
                  style: TextStyle(color: T.fg(_c), fontWeight: FontWeight.w800))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('pl_disconnect'),
                  style: TextStyle(
                      color: T.recText, fontWeight: FontWeight.w800))),
        ],
      ),
    );
    if (leave == true && mounted) {
      Navigator.of(context).pop(); // dispose() stops the link + bg service
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool connected = _stage == _Stage.connected;
    return PopScope(
      canPop: !connected,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) _confirmLeave();
      },
      child: TakiFrame(
        color: _c,
        wide: true,
        title: tr(_isDesktop ? 'fn_linktophone' : 'fn_phonelink'),
        onBack: connected ? _confirmLeave : () => Navigator.of(context).pop(),
        trailing: _stage == _Stage.connected
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                      width: 9,
                      height: 9,
                      decoration: const BoxDecoration(
                          color: Color(0xFF16A34A), shape: BoxShape.circle)),
                  const SizedBox(width: 5),
                  Text(_peerName.isEmpty ? tr('pl_linked') : _peerName,
                      style: TextStyle(
                          color: T.on(_c),
                          fontSize: 13,
                          fontWeight: FontWeight.w700)),
                ],
              )
            : null,
        body: switch (_stage) {
          _Stage.role => _roleView(),
          _Stage.hosting => _waitingView(),
          _Stage.joining => _joiningView(),
          _Stage.connected => _conversationView(),
        },
      ),
    );
  }

  Widget _circleButton(IconData icon, String label, VoidCallback onTap) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Material(
          color: T.surface,
          shape: CircleBorder(side: BorderSide(color: _c, width: 1.5)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            customBorder: const CircleBorder(),
            child: SizedBox(
              width: 132,
              height: 132,
              child: Icon(icon, color: T.fg(_c), size: 52),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Text(label,
            style: TextStyle(
                fontFamily: 'Sora',
                color: T.text,
                fontSize: 18,
                fontWeight: FontWeight.w800)),
      ],
    );
  }

  Widget _roleView() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      child: Column(
        children: [
          Text(tr('pl_connectIntro'),
              textAlign: TextAlign.center,
              style: TextStyle(color: T.subtext, fontSize: 15)),
          const Spacer(),
          _circleButton(Icons.wifi_tethering_rounded, tr('pl_host'), _host),
          const Spacer(flex: 2),
          _circleButton(Icons.search_rounded, tr('pl_join'), _join),
          const Spacer(),
          Text(tr('pl_hostJoinHint'),
              textAlign: TextAlign.center,
              style: TextStyle(color: T.subtext, fontSize: 14)),
          if (_status.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(_status,
                textAlign: TextAlign.center,
                style: const TextStyle(color: T.recText, fontSize: 14)),
          ],
        ],
      ),
    );
  }

  Widget _waitingView() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (_pairCode.isNotEmpty) ...[
            Text(tr('pl_codeLabel'),
                style: TextStyle(
                    color: T.subtext,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2)),
            const SizedBox(height: 6),
            // Big, spaced digits: the customer reads these off the clerk's
            // screen, often at arm's length and at an angle.
            Text(
              _pairCode.split('').join(' '),
              style: TextStyle(
                  fontFamily: 'Sora',
                  fontSize: 46,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 4,
                  color: T.fg(_c)),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Text(tr('pl_codeHint'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: T.subtext, fontSize: 13, height: 1.35)),
            ),
            const SizedBox(height: 22),
          ],
          CircularProgressIndicator(color: _c),
          const SizedBox(height: 16),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Text(_status,
                textAlign: TextAlign.center,
                style: TextStyle(color: T.text)),
          ),
        ],
      ),
    );
  }

  Widget _joiningView() {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(children: [
            SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: _c)),
            const SizedBox(width: 12),
            Expanded(
                child: Text(_status, style: TextStyle(color: T.text))),
          ]),
          const SizedBox(height: 16),
          Expanded(
            child: _found.isEmpty
                ? Center(
                    child: Text(tr('pl_noPhonesFound'),
                        style: TextStyle(color: T.subtext)))
                : ListView(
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
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(T.rCard),
                                  border: Border.all(color: _c, width: 1.5),
                                ),
                                child: Row(children: [
                                  Icon(Icons.smartphone_rounded, color: T.fg(_c)),
                                  const SizedBox(width: 12),
                                  Expanded(
                                      child: Text(p.name,
                                          style: TextStyle(
                                              color: T.text,
                                              fontSize: 16,
                                              fontWeight: FontWeight.w700))),
                                  Icon(Icons.link_rounded, color: T.fg(_c)),
                                ]),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  /// Discrete output-volume boost dropdown (helps the hard-of-hearing, noisy
  /// places, or quiet Bluetooth routes). Software gain on the spoken translation.
  Widget _volumeMenu() {
    final List<({String label, double v})> levels = [
      (label: tr('pl_volNormal'), v: 1.0),
      (label: tr('pl_volLoud'), v: 1.5),
      (label: tr('pl_volLouder'), v: 2.0),
      (label: tr('pl_volMax'), v: 2.5),
    ];
    final double cur = widget.prefs.volumeBoost;
    bool isCur(double v) => (cur - v).abs() < 0.01;
    return PopupMenuButton<double>(
      tooltip: tr('pl_outputVolume'),
      color: T.surface,
      icon: Icon(cur > 1.0 ? Icons.volume_up_rounded : Icons.volume_down_rounded,
          color: T.fg(_c), size: 26),
      onSelected: (double v) async {
        await widget.prefs.setVolumeBoost(v);
        if (mounted) setState(() {});
      },
      itemBuilder: (_) => [
        for (final ({String label, double v}) l in levels)
          PopupMenuItem<double>(
            value: l.v,
            child: Row(
              children: [
                Icon(isCur(l.v) ? Icons.check_rounded : Icons.volume_up_rounded,
                    color: isCur(l.v) ? T.fg(_c) : T.subtext, size: 20),
                const SizedBox(width: 10),
                Text('${l.label}${l.v > 1.0 ? '  ${l.v}×' : ''}',
                    style: TextStyle(color: T.text, fontSize: 16)),
              ],
            ),
          ),
      ],
    );
  }

  /// "Talking with …" header — who is on the other end and what language they
  /// speak. A named person shows their name + gender; a guest (no name) shows
  /// the gender only. The language is shown in its own script first, with the
  /// English name smaller beside it when the two differ (e.g. ไทย · Thai).
  Widget _peerIdentityCard() {
    final String rawName = _peerName.trim();
    final bool hasName = rawName.isNotEmpty && rawName != tr('pl_partner');
    final bool female = _peerGender == Gender.female;
    final AppLanguage? lang =
        _peerLang.isNotEmpty ? languageFor(_peerLang) : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: _c.withValues(alpha: 0.15),
              shape: BoxShape.circle,
            ),
            alignment: Alignment.center,
            child: hasName
                ? Text(rawName.substring(0, 1).toUpperCase(),
                    style: TextStyle(
                        fontFamily: 'Sora',
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: T.fg(_c)))
                : Icon(female ? Icons.female_rounded : Icons.male_rounded,
                    color: T.fg(_c), size: 26),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(tr('pl_talkingWith').toUpperCase(),
                    style: TextStyle(
                        fontFamily: 'Manrope',
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.6,
                        color: T.subtext)),
                const SizedBox(height: 1),
                Row(
                  children: [
                    Flexible(
                      child: Text(hasName ? rawName : tr('pl_guest'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontFamily: 'Sora',
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: T.text)),
                    ),
                    const SizedBox(width: 6),
                    Icon(female ? Icons.female_rounded : Icons.male_rounded,
                        size: 16, color: T.subtext),
                  ],
                ),
                if (lang != null) _peerLangLine(lang),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The peer's language: native script prominent, English name smaller beside
  /// it when different (Thai/Arabic/etc.); just the one name when they match.
  Widget _peerLangLine(AppLanguage lang) {
    final bool showBoth = lang.nativeName.trim() != lang.name.trim();
    return Padding(
      padding: const EdgeInsets.only(top: 1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Flexible(
            child: Text(lang.nativeName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: T.fg(_c))),
          ),
          if (showBoth) ...[
            const SizedBox(width: 6),
            Text(lang.name,
                style: TextStyle(
                    fontFamily: 'Manrope',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: T.subtext)),
          ],
        ],
      ),
    );
  }

  Widget _conversationView() {
    return Column(
      children: [
        _peerIdentityCard(),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
          child: Container(
            decoration: BoxDecoration(
              color: T.surface,
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(color: _c, width: 1.5),
            ),
            padding: const EdgeInsets.fromLTRB(14, 4, 8, 4),
            child: Row(
              children: [
                Icon(Icons.headphones_rounded, color: T.fg(_c), size: 24),
                const SizedBox(width: 9),
                Text(tr('pl_handsFree'),
                    style: TextStyle(
                        color: T.text,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
                const Spacer(),
                _volumeMenu(),
                Switch(
                  value: _handsFree,
                  activeThumbColor: Colors.white,
                  activeTrackColor: _c,
                  onChanged: _peerLang.isEmpty ? null : _setHandsFree,
                ),
              ],
            ),
          ),
        ),
        // COMPLIANCE: mic live (hold-to-talk recording or hands-free listening).
        SizedBox(
          height: 32,
          child: Center(
            child: (_listening && !_playing)
                ? const RecordingPill()
                : _partnerTalking
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                              width: 13,
                              height: 13,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: _c)),
                          const SizedBox(width: 9),
                          Text(
                              trv('pl_isTalking', {
                                'name': _peerName.isEmpty
                                    ? tr('pl_partner')
                                    : _peerName
                              }),
                              style: TextStyle(
                                  color: T.subtext,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700)),
                        ],
                      )
                    : const SizedBox.shrink(),
          ),
        ),
        if (_msgs.isNotEmpty)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
              child: TextButton.icon(
                onPressed: _saveTranscript,
                icon: Icon(Icons.bookmark_add_outlined, color: T.fg(_c), size: 24),
                label: Text(tr('pl_saveTranscript'),
                    style: TextStyle(
                        color: T.fg(_c),
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
              ),
            ),
          ),
        Expanded(
          child: _msgs.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Text(
                        trv('pl_connectedHint', {
                          'lang': _peerLang.isEmpty
                              ? tr('pl_theirLanguage')
                              : languageLabel(_peerLang)
                        }),
                        textAlign: TextAlign.center,
                        style: TextStyle(color: T.subtext, fontSize: 15)),
                  ),
                )
              : ListView.builder(
                  controller: _scroll,
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
                  itemCount: _msgs.length,
                  itemBuilder: (_, i) {
                    final _Msg m = _msgs[i];
                    return _bubble(m);
                  },
                ),
        ),
        if (_partial.isNotEmpty)
          Padding(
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
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (_isDesktop) _typeRow(),
            _handsFree
              ? Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  decoration: BoxDecoration(
                    color: T.surface,
                    borderRadius: BorderRadius.circular(T.rTile),
                    border: Border.all(color: _c, width: 1.5),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                          _playing
                              ? Icons.volume_up_rounded
                              : _listening
                                  ? Icons.mic_rounded
                                  : Icons.hourglass_empty_rounded,
                          color: T.fg(_c),
                          size: 26),
                      const SizedBox(width: 10),
                      Text(
                          _playing
                              ? tr('pl_speaking')
                              : _listening
                                  ? tr('pl_listeningJustTalk')
                                  : tr('pl_ready'),
                          style: TextStyle(
                              color: T.text,
                              fontSize: 17,
                              fontWeight: FontWeight.w700)),
                    ],
                  ),
                )
              : Opacity(
                  opacity: _peerLang.isEmpty ? 0.5 : 1.0,
                  child: Listener(
                    onPointerDown: (_) => _startHold(),
                    onPointerUp: (_) => _endHold(),
                    onPointerCancel: (_) => _endHold(),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(vertical: 17),
                      decoration: BoxDecoration(
                        color: _listening ? _c : T.surface,
                        borderRadius: BorderRadius.circular(T.rTile),
                        border: Border.all(color: _c, width: 1.5),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(_listening ? Icons.mic_rounded : Icons.mic_none_rounded,
                              color: _listening ? Colors.white : T.fg(_c), size: 33),
                          const SizedBox(width: 10),
                          Text(
                              _listening
                                  ? tr('pl_recordingRelease')
                                  : tr('pl_holdToTalk'),
                              style: TextStyle(
                                  color: _listening ? Colors.white : T.text,
                                  fontSize: 19,
                                  fontWeight: FontWeight.w800)),
                        ],
                      ),
                    ),
                  ),
                ),
          ]),
        ),
      ],
    );
  }

  /// Desktop clerk's reply path: type + Enter (voice stays available too).
  Widget _typeRow() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: [
        Expanded(
          child: TextField(
            controller: _typeCtl,
            onSubmitted: (_) => _sendTyped(),
            textInputAction: TextInputAction.send,
            decoration: InputDecoration(
              hintText: tr('pl_typeToTalk'),
              isDense: true,
              filled: true,
              fillColor: T.surface,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(T.rTile),
                borderSide: BorderSide(color: _c, width: 1.5),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(T.rTile),
                borderSide: BorderSide(color: _c, width: 1.5),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          onPressed: _sendTyped,
          icon: Icon(Icons.send_rounded, color: T.fg(_c), size: 28),
        ),
      ]),
    );
  }

  void _sendTyped() {
    final String t = _typeCtl.text.trim();
    if (t.isEmpty) return;
    _typeCtl.clear();
    unawaited(_translateAndSend(t));
  }

  /// A chat bubble: mine = tinted cyan on the right, theirs = surface on the left.
  /// Tap a bubble to hear it again. The bubble text is ALREADY in the reader's
  /// language for incoming messages and in the PEER's language for your own, so
  /// the language and voice gender are chosen per side. Never interrupts a live
  /// hands-free turn (that owns the audio route).
  Future<void> _replayBubble(_Msg m) async {
    final String text = m.translation.trim();
    if (text.isEmpty || _playing) return;
    final String lang = m.mine ? _peerLang : widget.myLang;
    if (lang.isEmpty) return;
    // Whoever SPEAKS that language: my message is voiced as the peer hears it
    // (my gender), an incoming one keeps the sender's gender.
    final Gender g = m.mine ? _myGender : _peerGender;
    await _synth.stop();
    _synth
        .speak(text, lang, voiceGender: genderToString(g))
        .listen((_) {}, onError: (Object _) {});
  }

  Widget _bubble(_Msg m) {
    return Align(
      alignment: m.mine
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: GestureDetector(
        onTap: () => _replayBubble(m),
        child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(12),
        constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.80),
        decoration: BoxDecoration(
          color: m.mine ? _c.withValues(alpha: 0.12) : T.surface,
          borderRadius: BorderRadius.circular(T.rCard),
          border: Border.all(color: m.mine ? _c : T.border, width: 1.5),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(m.translation,
                style: TextStyle(
                    color: T.text, fontSize: 18, fontWeight: FontWeight.w700)),
            if (m.original.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(m.original,
                  style: TextStyle(color: T.subtext, fontSize: 14)),
            ],
          ],
        ),
      ),
      ),
    );
  }
}

extension _Let<T> on T? {
  void let(void Function(T) f) {
    final T? v = this;
    if (v != null) f(v);
  }
}
