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

import 'dart:io' show Platform;

import '../app_prefs.dart';
import '../license/license_service.dart';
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
import '../pipeline/adapters/composite_peer_link.dart';
import '../pipeline/adapters/deepgram_streaming_recognizer.dart';
import '../pipeline/adapters/lan_peer_link.dart';
import '../pipeline/adapters/nearby_peer_link.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/adapters/platform_speech_recognizer.dart';
import '../pipeline/adapters/streaming_mic_recognizer.dart';
import '../pipeline/peer_link.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/speech_recognizer.dart';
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

/// A joined student, as the host tracks them. [name]/[lang] arrive in the
/// listener's `join` message; [handRaised] is toggled by the raise-hand feature.
class _Student {
  String name = 'Student';
  String lang = '';
  String gender = 'male'; // the student's own gender, from their join message
  bool handRaised = false;
}

/// A question a student asked, already translated into the teacher's language.
class _Question {
  _Question(this.studentName, this.text);
  final String studentName;
  final String text;
}

/// A text handout the teacher pushed to a student (translated into their
/// language on arrival).
class _Handout {
  _Handout(this.title, this.body);
  final String title;
  final String body;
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
  // Desktop (Classroom Broadcast Hub) hosts over the LAN and hears the room with
  // the premium Deepgram engine, CONTINUOUS (whole session), broadcasting each
  // sentence to every joined phone. Phones (teacher-with-a-phone) keep the Nearby
  // + Google-streaming path.
  static final bool _isDesktop =
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  late final StreamingMicRecognizer _mic =
      StreamingMicRecognizer(() => widget.prefs.googleApiKey);
  late final DeepgramStreamingRecognizer _dgMic = DeepgramStreamingRecognizer(
      () => widget.prefs.deepgramApiKey,
      continuous: true);
  StreamSubscription<SttPhrase>? _micSub;
  StreamSubscription<AsrEvent>? _dgSub;
  bool _speaking = false;
  final Map<String, _Student> _students = <String, _Student>{};
  // Host: questions asked by students (translated into the host's language).
  final List<_Question> _questions = <_Question>[];
  bool _questionsEnabled = true; // master switch: may students ask right now?
  bool _readAloudQuestions = false; // speak incoming questions vs silent
  // Host: students selected for a targeted handout ({} = send to everyone).
  final Set<String> _selected = <String>{};
  // Host teleprompter / notes.
  final TextEditingController _scriptCtl = TextEditingController();
  bool _showScript = false; // left panel shows the script instead of the dialogue
  bool _promptPlaying = false; // teleprompter auto-scroll running
  double _promptSpeed = 40; // px/sec
  final ScrollController _promptScroll = ScrollController();
  Timer? _promptTimer;
  // Listener: raise-hand attention flag + whether the teacher currently allows
  // questions at all (the host's master switch, pushed over the link).
  bool _handRaised = false;
  bool _questionsAllowed = true;
  /// The seminar has ended (host left) but the transcript is still on screen
  /// so it can be read and saved. Set instead of tearing the view down.
  bool _ended = false;
  late final TextEditingController _questionCtl = TextEditingController();
  // Hold-to-talk: speak the question in the student's language, on-device.
  final SpeechRecognizer _askMic = PlatformSpeechRecognizer();
  StreamSubscription<AsrEvent>? _askSub;
  bool _askRecording = false;
  // Listener: text handouts the teacher pushed (translated into my language).
  final List<_Handout> _handouts = <_Handout>[];

  // ---- listener ----
  final List<Peer> _found = [];
  String _hostName = '';
  String? _hostId; // the host peer, for sending hand-raise / questions back
  // The student's display name — sent to the host on join, shown in the teacher's
  // roster. Remembered across sessions in prefs.
  late final TextEditingController _nameCtl =
      TextEditingController(text: widget.prefs.studentName);
  // Slang comprehension + a Gemini LLM layer (like Listen): a speaker's slang
  // comes back as its meaning, not a literal reading. Gemini is 6s-capped and
  // falls back Google → offline so it can't stall the live captions.
  // Gender context for the NEXT _translator.translate() call — set right before
  // each call so gender-aware MT (Gemini) renders correct gendered forms:
  //  • a broadcast is translated ADDRESSED TO the listening student (their
  //    gender), spoken BY the teacher (host gender);
  //  • a student's question reaches the teacher spoken BY the student (their
  //    gender), addressed TO the teacher.
  Gender _mtSpeaker = Gender.male;
  Gender? _mtAddressee;
  late final Translator _translator = SlangGlossTranslator(HybridTranslator(
    GeminiTranslator(
      () => widget.prefs.geminiApiKey,
      () => _mtSpeaker,
      () => _mtAddressee,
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
    _dgSub?.cancel();
    _dgMic.cancel();
    _nameCtl.dispose();
    _questionCtl.dispose();
    _askSub?.cancel();
    _askMic.cancel();
    _scriptCtl.dispose();
    _promptTimer?.cancel();
    _promptScroll.dispose();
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
    if (code == null || code == _lang || !mounted) return;
    setState(() => _lang = code);
    // This bar IS the user's own language — so switching it also switches the
    // whole app UI to that language (instant, no restart), the same as the hub
    // / Settings language picker. Without this the labels stayed in the old
    // language after selecting a new one.
    await widget.prefs.setNativeLang(code);
  }

  void _autoScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  /// Local calendar day, `yyyy-mm-dd`. LOCAL on purpose: a host's "today" is
  /// the day where they are standing, not UTC — a 9pm seminar in Bangkok is
  /// already tomorrow in UTC and would reject a pass bought that morning.
  String _todayKey() {
    final DateTime n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2, '0')}'
        '-${n.day.toString().padLeft(2, '0')}';
  }

  // ---------------- HOST ----------------

  Future<void> _startHosting() async {
    // Desktop Classroom Hub uses Deepgram (licensed) + LAN; a phone teacher uses
    // Google streaming + Nearby.
    // Hosting is a DAY PASS, not part of the monthly subscription: it is hours
    // of continuous recognition serving a whole room, while listeners join and
    // translate locally for free. Desktop Pro is exempt — it is a
    // bring-your-own-key licence, so a school hosts on their own cloud account.
    final bool licensedDesktop =
        _isDesktop && LicenseService.instance.licensed.value;
    final String today = _todayKey();
    if (!widget.prefs.canHostSeminar(today,
        isDesktopLicensed: licensedDesktop)) {
      setState(() => _status = tr('sem_hostingNeedsPass'));
      return;
    }
    // A pass buys the RIGHT to host; the engine still needs a key to run.
    // Separate message, because "buy a pass" and "add a key" are different
    // problems and telling someone to pay when they have already paid is worse
    // than saying nothing.
    final bool engineReady = _isDesktop
        ? widget.prefs.deepgramApiKeyRaw.isNotEmpty
        : widget.prefs.googleApiKeyRaw.isNotEmpty;
    if (!engineReady) {
      setState(() => _status = tr('sem_hostingNeedsKey'));
      return;
    }
    if (!await _ensurePermissions()) {
      if (!mounted) return;
      setState(() => _status = tr('sem_permsHost'));
      return;
    }
    if (!mounted) return;
    _link = _isDesktop
        ? LanPeerLink.seminarHost()
        : NearbyPeerLink.seminarHost();
    // A classroom broadcast is as exposed as a counter: without a code, anyone
    // on the school wifi can join, read the whole talk, and inject questions
    // that get read aloud. Fresh code per session, shown in the header.
    _pairCode = LanPeerLink.newPairingCode();
    _applyPairCode();
    _linkSub = _link!.events.listen(_onHostEvent);
    await _link!.advertise('Seminar · $_shortName');
    if (!mounted) return;
    setState(() {
      _stage = _Stage.hosting;
      _status = '';
    });
  }

  void _onHostEvent(PeerEvent e) {
    switch (e) {
      case PeerConnected(:final peer):
        // A phone connected — hold a slot until its `join` (name) message lands,
        // and tell it whether questions are currently open.
        setState(() => _students[peer.id] ??= _Student());
        _broadcastControl(onlyTo: peer.id);
      case PeerDisconnected(:final id):
        setState(() {
          _students.remove(id);
          _selected.remove(id);
        });
      case PeerData(:final id, :final bytes):
        _onStudentMessage(id, bytes);
      case PeerError(:final message):
        setState(() => _status = message);
      case PeerFound() || PeerLost() || PeerConnecting():
        break;
    }
  }

  /// Host-side inbound from a student phone: a `join` (name + language) now; the
  /// raise-hand / question messages will land here too.
  void _onStudentMessage(String id, Uint8List bytes) {
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    if (msg.containsKey('join')) {
      final _Student s = _students[id] ??= _Student();
      setState(() {
        final String n = (msg['join'] ?? '').toString().trim();
        s.name = n.isEmpty ? 'Student' : n;
        s.lang = (msg['l'] ?? '').toString();
        s.gender = (msg['g'] ?? s.gender).toString();
      });
    }
    if (msg.containsKey('hand')) {
      final _Student? s = _students[id];
      if (s != null) setState(() => s.handRaised = msg['hand'] == true);
    }
    if (msg.containsKey('q')) {
      final String q = (msg['q'] ?? '').toString().trim();
      final String sl = (msg['sl'] ?? 'en').toString();
      final _Student? s = _students[id];
      if (s != null) {
        setState(() => s.handRaised = false); // hand answered
        if (msg.containsKey('g')) s.gender = (msg['g'] ?? s.gender).toString();
      }
      if (q.isNotEmpty) {
        _receiveQuestion(s?.name ?? 'Student', q, sl, s?.gender ?? 'male');
      }
    }
  }

  /// Translate a student's question into the teacher's language and show it.
  /// [studentGender] is the asking student's own gender, so the question reaches
  /// the teacher with the student's correct gendered forms and voice.
  Future<void> _receiveQuestion(
      String name, String q, String sl, String studentGender) async {
    String translated = q;
    if (languageFor(sl).mtCode != languageFor(_lang).mtCode) {
      // Speaker = the student (their gender); addressee = the teacher (me).
      _mtSpeaker = genderFromString(studentGender);
      _mtAddressee = genderFromString(widget.prefs.ownerGender);
      try {
        await for (final MtEvent e in _translator.translate(q, sl, _lang)) {
          if (e is MtFinal) translated = e.text;
        }
      } catch (_) {/* fall back to the raw question */}
    }
    if (!mounted) return;
    setState(() {
      _questions.insert(0, _Question(name, translated));
      // Bounded: a hostile or enthusiastic room could otherwise grow this
      // without limit for the whole session.
      if (_questions.length > 200) _questions.removeLast();
    });
    // Optionally read the question aloud to the teacher (else it's silent and
    // just queues on the list to address later).
    if (_readAloudQuestions) {
      try {
        // Speak only the question — the student's name is shown on-screen, not
        // read aloud — in the STUDENT's voice gender.
        unawaited(_synth
            .speak(translated, _lang, voiceGender: studentGender)
            .drain<void>());
      } catch (_) {}
    }
  }

  /// Listener: a text handout arrived — translate it into my language and add it
  /// to my handouts list.
  Future<void> _receiveHandout(String title, String body, String sl) async {
    String tTitle = title, tBody = body;
    if (languageFor(sl).mtCode != languageFor(_lang).mtCode) {
      // Handout comes FROM the teacher (host gender), addressed TO me (my gender).
      _mtSpeaker = genderFromString(_hostGender);
      _mtAddressee = genderFromString(widget.prefs.ownerGender);
      try {
        await for (final MtEvent e in _translator.translate(body, sl, _lang)) {
          if (e is MtFinal) tBody = e.text;
        }
        if (title.trim().isNotEmpty) {
          await for (final MtEvent e
              in _translator.translate(title, sl, _lang)) {
            if (e is MtFinal) tTitle = e.text;
          }
        }
      } catch (_) {/* keep the original text */}
    }
    if (!mounted) return;
    setState(() {
      _handouts.insert(0, _Handout(tTitle, tBody));
      if (_handouts.length > 50) _handouts.removeLast();
    });
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('sem_handoutReceived'))));
  }

  void _toggleSpeaking() {
    if (_speaking) {
      setState(() => _speaking = false);
      if (_isDesktop) {
        _dgSub?.cancel();
        _dgMic.finish();
      } else {
        _micSub?.cancel();
        _mic.stop();
      }
      setState(() => _partial = '');
      return;
    }
    setState(() => _speaking = true);
    if (_isDesktop) {
      // Continuous Deepgram: one open stream for the whole session; every
      // sentence lands as an AsrFinal and is broadcast as it arrives.
      _dgSub = _dgMic.start(_lang).listen(
        (AsrEvent e) {
          if (!_speaking) return;
          switch (e) {
            case AsrFinal(:final text):
              if (mounted) setState(() => _partial = '');
              final String t = text.trim();
              if (t.isNotEmpty) _broadcast(t);
            case AsrPartial(:final text):
              if (mounted) setState(() => _partial = text);
          }
        },
        onError: (Object e) => debugPrint('[seminar] dg mic $e'),
      );
    } else {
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
    // Capped: a class/lecture runs for an hour+, and an uncapped list grew for
    // the whole session (Interpreter already uses this same 200 ceiling).
    setState(() {
      _lines.add(_Line(text, '')); // host sees its own transcript
      if (_lines.length > 200) _lines.removeAt(0);
    });
    _autoScroll();
    // Include the host's gender so each listener speaks it in the right voice.
    final Uint8List bytes = Uint8List.fromList(utf8.encode(jsonEncode(
        <String, String>{'t': text, 's': _lang, 'g': widget.prefs.ownerGender})));
    for (final String id in _students.keys) {
      _link?.send(id, bytes);
    }
  }

  // ---------------- LISTENER ----------------

  Future<void> _startListening() async {
    if (!await _ensurePermissions()) {
      if (!mounted) return;
      setState(() => _status = tr('sem_permsJoin'));
      return;
    }
    if (!mounted) return;
    // Discover BOTH a nearby phone host (Nearby) AND a desktop Classroom Hub on
    // the Wi-Fi (LAN) in one list — same pattern as Counter Mode's composite.
    _link = _isDesktop
        ? LanPeerLink.seminarListener()
        : CompositePeerLink(<PeerLink>[
            NearbyPeerLink.seminarListener(),
            LanPeerLink.seminarListener(),
          ]);
    _linkSub = _link!.events.listen(_onListenerEvent);
    await _link!.discover('Listener · $_shortName');
    if (!mounted) return;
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
      case PeerConnected(:final peer):
        // Tell the host who we are (name + our language) for the teacher's roster.
        _hostId = peer.id;
        final String name = _nameCtl.text.trim();
        widget.prefs.setStudentName(name);
        final Uint8List join = Uint8List.fromList(utf8.encode(jsonEncode(
            <String, String>{
              'join': name,
              'l': _lang,
              'g': widget.prefs.ownerGender, // so the teacher genders my questions
            })));
        _link?.send(peer.id, join);
        setState(() {
          _stage = _Stage.listening;
          _status = '';
        });
      case PeerDisconnected():
        // Stay on the transcript. Dropping to _Stage.role tore down the view
        // that holds the lines AND the "Save notes" button, so a dropped
        // connection silently destroyed the whole seminar's notes. Mark it ended
        // instead and let the attendee read/save before leaving.
        setState(() {
          _ended = true;
          _status = tr('sem_seminarEnded');
          if (_lines.isEmpty) _stage = _Stage.role; // nothing to keep
        });
      case PeerData(:final bytes):
        _onText(bytes);
      case PeerError(:final message):
        setState(() => _status = message);
      case PeerConnecting():
        break;
    }
  }

  Future<void> _connectTo(Peer p) async {
    final String? code = await askPairingCode(context, p.name, _c);
    if (code == null || !mounted) return;
    _pairCode = code;
    _applyPairCode();
    _hostName = p.name;
    _link?.connect('Listener · $_shortName', p.id);
    setState(() => _status = tr('sem_connecting'));
  }

  /// Pairing code for this seminar (shown by the host, typed by attendees).
  String _pairCode = '';

  void _applyPairCode() {
    final PeerLink? l = _link;
    final String? pin = _pairCode.isEmpty ? null : _pairCode;
    if (l is LanPeerLink) {
      l.sessionPin = pin;
    } else if (l is CompositePeerLink) {
      l.sessionPin = pin;
    }
  }

  // -- Listener: raise hand / ask a question ------------------------------------

  void _toggleHand() {
    final String? id = _hostId;
    if (id == null) return;
    setState(() => _handRaised = !_handRaised);
    _link?.send(
        id,
        Uint8List.fromList(
            utf8.encode(jsonEncode(<String, bool>{'hand': _handRaised}))));
  }

  void _sendQuestion() {
    final String? id = _hostId;
    final String q = _questionCtl.text.trim();
    if (id == null || q.isEmpty) return;
    _link?.send(
        id,
        Uint8List.fromList(utf8.encode(jsonEncode(<String, String>{
          'q': q,
          'sl': _lang,
          'g': widget.prefs.ownerGender,
        }))));
    _questionCtl.clear();
    setState(() => _handRaised = false);
  }

  // Hold-to-talk: record the student's spoken question in their own language
  // and drop the transcript into the field to review + send.
  void _startAskMic() {
    if (_askRecording) return;
    setState(() => _askRecording = true);
    _askSub = _askMic.start(_lang).listen(
      (AsrEvent e) {
        switch (e) {
          case AsrPartial(:final text):
            if (mounted) setState(() => _questionCtl.text = text);
          case AsrFinal(:final text):
            if (mounted && text.trim().isNotEmpty) {
              setState(() => _questionCtl.text = text.trim());
            }
        }
      },
      onError: (_) {
        if (mounted) setState(() => _askRecording = false);
      },
    );
  }

  Future<void> _stopAskMic() async {
    if (!_askRecording) return;
    setState(() => _askRecording = false);
    try {
      await _askMic.finish();
    } catch (_) {}
    await _askSub?.cancel();
    _askSub = null;
  }

  /// Student: view the text handouts the teacher sent (in my language).
  void _showHandouts() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: T.surface,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        builder: (ctx, scroll) => ListView(
          controller: scroll,
          padding: const EdgeInsets.all(16),
          children: [
            for (final _Handout h in _handouts)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: T.bg,
                  borderRadius: BorderRadius.circular(T.rCard),
                  border: Border.all(color: T.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (h.title.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Text(h.title,
                            style: TextStyle(
                                color: T.text,
                                fontSize: 17,
                                fontWeight: FontWeight.w800)),
                      ),
                    SelectableText(h.body,
                        style: TextStyle(
                            color: T.text, fontSize: 15, height: 1.4)),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  // -- Host: student selection + the questions master switch --------------------

  /// Tap a student's box to select/deselect them for a targeted handout.
  void _toggleSelect(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  /// Open or close the floor for questions (broadcast to every student so their
  /// ask bar appears/disappears).
  void _setQuestionsEnabled(bool on) {
    setState(() => _questionsEnabled = on);
    _broadcastControl();
  }

  /// Push the current control state (questions open?) to a peer, or all peers.
  void _broadcastControl({String? onlyTo}) {
    final Uint8List bytes = Uint8List.fromList(utf8
        .encode(jsonEncode(<String, bool>{'qEnabled': _questionsEnabled})));
    if (onlyTo != null) {
      _link?.send(onlyTo, bytes);
    } else {
      for (final String id in _students.keys) {
        _link?.send(id, bytes);
      }
    }
  }

  // -- Host: text handouts to selected students ---------------------------------

  /// Send a text handout to the selected students (or everyone if none are
  /// selected). Each phone translates it into that student's own language.
  void _sendHandout(String title, String body) {
    if (body.trim().isEmpty) return;
    final List<String> targets = _selected.isEmpty
        ? _students.keys.toList()
        : _selected.where(_students.containsKey).toList();
    if (targets.isEmpty) return;
    final Uint8List bytes = Uint8List.fromList(utf8.encode(jsonEncode(
        <String, String>{'doc': body, 'title': title, 'sl': _lang})));
    for (final String id in targets) {
      _link?.send(id, bytes);
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(trv('sem_handoutSent', {'n': '${targets.length}'}))));
    }
  }

  /// Compose + send a handout. [prefill] seeds the body (e.g. a dropped file).
  Future<void> _composeHandout({String title = '', String prefill = ''}) async {
    final TextEditingController t = TextEditingController(text: title);
    final TextEditingController b = TextEditingController(text: prefill);
    final int n = _selected.isEmpty ? _students.length : _selected.length;
    final bool? send = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surface,
        title: Text(trv('sem_sendNotesTo', {'n': '$n'}),
            style: TextStyle(color: T.text)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: t,
              style: TextStyle(color: T.text),
              decoration: InputDecoration(
                  labelText: tr('sem_handoutTitle'),
                  labelStyle: TextStyle(color: T.subtext)),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: b,
              style: TextStyle(color: T.text),
              minLines: 4,
              maxLines: 10,
              decoration: InputDecoration(
                  labelText: tr('sem_handoutBody'),
                  labelStyle: TextStyle(color: T.subtext)),
            ),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('sem_send'))),
        ],
      ),
    );
    if (send == true) _sendHandout(t.text.trim(), b.text.trim());
  }

  // -- Host: teleprompter / notes -----------------------------------------------

  Future<void> _editScript() async {
    final TextEditingController ctl =
        TextEditingController(text: _scriptCtl.text);
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: T.surface,
        title: Text(tr('sem_script'), style: TextStyle(color: T.text)),
        content: TextField(
          controller: ctl,
          style: TextStyle(color: T.text),
          minLines: 6,
          maxLines: 16,
          autofocus: true,
          decoration: InputDecoration(
              hintText: tr('sem_scriptHint'),
              hintStyle: TextStyle(color: T.subtext)),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text(tr('cancel'))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(tr('save'))),
        ],
      ),
    );
    if (ok == true) setState(() => _scriptCtl.text = ctl.text);
  }

  void _togglePrompt() {
    _promptTimer?.cancel();
    setState(() => _promptPlaying = !_promptPlaying);
    if (!_promptPlaying) return;
    _promptTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      if (!_promptScroll.hasClients) return;
      final double max = _promptScroll.position.maxScrollExtent;
      final double next =
          (_promptScroll.offset + _promptSpeed * 0.05).clamp(0.0, max);
      _promptScroll.jumpTo(next);
      if (next >= max) {
        _promptTimer?.cancel();
        if (mounted) setState(() => _promptPlaying = false);
      }
    });
  }

  Widget _scriptView() {
    if (_scriptCtl.text.trim().isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: TakiButton(
            color: _c,
            filled: false,
            icon: Icons.edit_note_rounded,
            label: tr('sem_addScript'),
            onTap: _editScript,
          ),
        ),
      );
    }
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            controller: _promptScroll,
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 20),
            child: Text(_scriptCtl.text,
                style: TextStyle(
                    color: T.text,
                    fontSize: 30,
                    height: 1.55,
                    fontWeight: FontWeight.w600)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
          child: Row(
            children: [
              IconButton(
                  tooltip: tr('edit'),
                  icon: Icon(Icons.edit_rounded, color: T.fg(_c)),
                  onPressed: _editScript),
              IconButton(
                  icon: Icon(
                      _promptPlaying
                          ? Icons.pause_circle_rounded
                          : Icons.play_circle_rounded,
                      color: _c,
                      size: 36),
                  onPressed: _togglePrompt),
              Icon(Icons.speed_rounded, color: T.subtext, size: 18),
              Expanded(
                child: Slider(
                  value: _promptSpeed,
                  min: 10,
                  max: 160,
                  activeColor: _c,
                  onChanged: (v) => setState(() => _promptSpeed = v),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _panelToggle() {
    Widget seg(String label, bool active, VoidCallback onTap) => GestureDetector(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: active ? _c : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(label,
                style: TextStyle(
                    color: active ? Colors.white : T.subtext,
                    fontSize: 13,
                    fontWeight: FontWeight.w700)),
          ),
        );
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: T.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          seg(tr('sem_tabDialogue'), !_showScript,
              () => setState(() => _showScript = false)),
          seg(tr('sem_tabScript'), _showScript,
              () => setState(() => _showScript = true)),
        ],
      ),
    );
  }

  Future<void> _onText(Uint8List bytes) async {
    Map<String, dynamic> msg;
    try {
      msg = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    // Teacher toggled whether questions are open.
    if (msg.containsKey('qEnabled')) {
      setState(() => _questionsAllowed = msg['qEnabled'] == true);
      return;
    }
    // A text handout the teacher pushed — translate it into my language.
    if (msg.containsKey('doc')) {
      _receiveHandout((msg['title'] ?? '').toString(),
          (msg['doc'] ?? '').toString(), (msg['sl'] ?? 'en').toString());
      return;
    }
    final String text = (msg['t'] ?? '') as String;
    final String src = (msg['s'] ?? 'en') as String;
    _hostGender = (msg['g'] ?? _hostGender) as String; // host's voice
    if (text.trim().isEmpty) return;

    final _Line line = _Line(text, '…');
    setState(() {
      _lines.add(line);
      if (_lines.length > 200) _lines.removeAt(0);
    });
    _autoScroll();

    String translation;
    if (languageFor(src).mtCode == languageFor(_lang).mtCode) {
      translation = text; // host already speaks my language
      if (mounted) setState(() => line.translation = text);
    } else {
      translation = '';
      // Speaker = the teacher (host gender); addressee = me, the listening
      // student (my gender) — so the broadcast is gendered as spoken TO me.
      _mtSpeaker = genderFromString(_hostGender);
      _mtAddressee = genderFromString(widget.prefs.ownerGender);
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

  /// Confirm before ending a live seminar. A host who taps Back was ending the
  /// class for EVERY joined student instantly, with no warning and no way back
  /// (nothing reset _stage except a peer disconnect). Ported from Phone Link.
  Future<void> _confirmLeave() async {
    final bool hosting = _stage == _Stage.hosting;
    final bool? leave = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: T.surface,
        title: Text(tr('sem_leaveTitle'),
            style: TextStyle(color: T.text, fontWeight: FontWeight.w800)),
        content: Text(
            hosting ? tr('sem_leaveBody') : tr('sem_leaveBodyGuest'),
            style: TextStyle(color: T.subtext, height: 1.4)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(tr('sem_stay'),
                style: TextStyle(color: T.fg(_c), fontWeight: FontWeight.w800)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(tr('sem_leave'),
                style: TextStyle(
                    color: T.recText, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    if (leave == true && mounted) {
      Navigator.of(context).pop(); // dispose() stops the link
    }
  }

  /// Tap an attendee transcript line to hear it again in their own language.
  /// You can't ask a lecturer to repeat, so this is the only replay available.
  Future<void> _replayLine(_Line l) async {
    final String text = l.translation.trim();
    if (text.isEmpty) return;
    await _synth.stop();
    _synth
        .speak(text, _lang, voiceGender: _hostGender)
        .listen((_) {}, onError: (Object _) {});
  }

  // ---------------- UI ----------------

  @override
  Widget build(BuildContext context) {
    final Color on = T.on(_c);
    // A live session (hosting or listening) must confirm before it's torn down.
    final bool live =
        !_ended && (_stage == _Stage.hosting || _stage == _Stage.listening);
    return PopScope(
      canPop: !live,
      onPopInvokedWithResult: (bool didPop, Object? result) {
        if (!didPop) _confirmLeave();
      },
      child: TakiFrame(
      color: _c,
      wide: true,
      title: tr('fn_seminar'),
      onBack: live ? _confirmLeave : () => Navigator.of(context).pop(),
      // Covers BOTH mics on this screen: the host broadcasting (_speaking) and
      // a student holding to ask a question (_askRecording). The two inline
      // pills below are gated on _speaking only, so a student's mic was live
      // with no indicator anywhere (compliance).
      recording: _speaking || _askRecording,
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
      ),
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

  /// Live roster on the teacher's screen: who's connected (by the name they
  /// typed), or a "waiting for students" prompt when empty. The raised-hand
  /// indicator is wired for the next feature.
  Widget _rosterPanel() {
    if (_students.isEmpty) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _c.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(color: _c.withValues(alpha: 0.5)),
          ),
          child: Row(
            children: [
              const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.5)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  tr('sem_waitStudents'),
                  style: TextStyle(color: T.text, fontSize: 13.5, height: 1.35),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final bool anyHand = _students.values.any((s) => s.handRaised);
    return Container(
      constraints: const BoxConstraints(maxHeight: 132),
      margin: const EdgeInsets.fromLTRB(16, 6, 16, 2),
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (anyHand)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(tr('sem_tapHand'),
                    style: TextStyle(
                        color: Colors.amber.shade800,
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700)),
              ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final MapEntry<String, _Student> e in _students.entries)
                  _rosterChip(e.key, e.value),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _rosterChip(String id, _Student s) {
    final Widget chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: s.handRaised ? Colors.amber.withValues(alpha: 0.20) : T.surface,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
            color: s.handRaised ? Colors.amber.shade600 : T.border,
            width: s.handRaised ? 2 : 1.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.person_rounded, size: 16, color: T.fg(_c)),
          const SizedBox(width: 6),
          Text(s.name,
              style: TextStyle(
                  color: T.text, fontSize: 14, fontWeight: FontWeight.w600)),
          if (s.handRaised) ...[
            const SizedBox(width: 6),
            Icon(Icons.back_hand_rounded, size: 15, color: Colors.amber.shade700),
          ],
        ],
      ),
    );
    return InkWell(
      borderRadius: BorderRadius.circular(999),
      onTap: () => _toggleSelect(id),
      child: chip,
    );
  }

  /// Questions from students, translated into the teacher's language. The
  /// teacher reads them to the class and dismisses each when addressed.
  Widget _questionsPanel() {
    if (_questions.isEmpty) return const SizedBox.shrink();
    return Container(
      constraints: const BoxConstraints(maxHeight: 150),
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 2),
      child: SingleChildScrollView(
        child: Column(
          children: [
            for (int i = 0; i < _questions.length; i++)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                decoration: BoxDecoration(
                  color: _c.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(T.rCard),
                  border: Border.all(color: _c, width: 1.5),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.help_outline_rounded, color: T.fg(_c), size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(trv('sem_studentAsks', {'name': _questions[i].studentName}),
                              style: TextStyle(
                                  color: T.subtext,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700)),
                          const SizedBox(height: 2),
                          Text(_questions[i].text,
                              style: TextStyle(
                                  color: T.text,
                                  fontSize: 15.5,
                                  fontWeight: FontWeight.w600,
                                  height: 1.3)),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.check_circle_outline_rounded,
                          color: T.fg(_c)),
                      tooltip: tr('sem_qDone'),
                      onPressed: () => setState(() => _questions.removeAt(i)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// The pairing code strip shown while hosting, so attendees can read it off
  /// the teacher's screen (or a projector) and type it once to join.
  Widget _pairCodeStrip() {
    if (_pairCode.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
        decoration: BoxDecoration(
          color: T.band(_c),
          borderRadius: BorderRadius.circular(T.rCard),
        ),
        child: Row(
          children: [
            Text(tr('pl_codeLabel'),
                style: TextStyle(
                    color: T.on(_c),
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.1)),
            const Spacer(),
            Text(_pairCode.split('').join(' '),
                style: TextStyle(
                    fontFamily: 'Sora',
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 3,
                    color: T.on(_c))),
          ],
        ),
      ),
    );
  }

  Widget _hostView() {
    // Desktop teacher: flowing dialogue on the left, students + questions down
    // the right. Phones keep the stacked layout (narrow screen).
    if (_isDesktop) return _hostViewDesktop();
    return Column(
      children: [
        _pairCodeStrip(),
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
                Text('${_students.length}',
                    style: TextStyle(
                        color: T.text,
                        fontSize: 16,
                        fontWeight: FontWeight.w800)),
              ],
            ),
          ),
        ),
        _rosterPanel(),
        _questionsPanel(),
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

  // ---- Desktop teacher layout: dialogue | sidebar --------------------------

  Widget _hostViewDesktop() {
    return Column(
      children: [
        _pairCodeStrip(),
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // LEFT — the teacher's flowing dialogue.
              Expanded(
                flex: 3,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
                      child: Row(
                        children: [
                          Icon(Icons.campaign_rounded, color: T.fg(_c), size: 22),
                          const SizedBox(width: 8),
                          Text(trv('sem_speaking', {'lang': languageLabel(_lang)}),
                              style: TextStyle(
                                  color: T.text,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800)),
                          const SizedBox(width: 10),
                          if (_speaking) const RecordingPill(),
                          const Spacer(),
                          // Toggle the left panel between the live dialogue and
                          // the teacher's teleprompter script.
                          _panelToggle(),
                        ],
                      ),
                    ),
                    Expanded(
                        child: _showScript ? _scriptView() : _dialogueFlow()),
                  ],
                ),
              ),
              Container(width: 1.5, color: T.border),
              // RIGHT — students + their questions.
              SizedBox(width: 340, child: _sidebar()),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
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

  /// One continuous, upward-scrolling stream of what the teacher has said. Each
  /// pause makes a new sentence (a gap between them); the latest sits at the
  /// bottom, brightest and largest, older lines fade up above it. The live
  /// in-progress words show under it as you speak.
  Widget _dialogueFlow() {
    final bool empty = _lines.isEmpty && _partial.isEmpty;
    if (empty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(tr('sem_hostEmpty'),
              textAlign: TextAlign.center,
              style: TextStyle(color: T.subtext, fontSize: 16)),
        ),
      );
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
      itemCount: _lines.length + (_partial.isEmpty ? 0 : 1),
      itemBuilder: (_, i) {
        final bool isPartial = i >= _lines.length;
        final String text = isPartial ? _partial : _lines[i].original;
        final bool isLatest = !isPartial && i == _lines.length - 1;
        return Padding(
          padding: const EdgeInsets.only(bottom: 18), // gap between sentences
          child: Text(
            text,
            style: TextStyle(
              color: isPartial
                  ? T.subtext
                  : (isLatest ? T.text : T.subtext),
              fontSize: isLatest && !isPartial ? 27 : 21,
              fontWeight:
                  isLatest && !isPartial ? FontWeight.w700 : FontWeight.w500,
              fontStyle: isPartial ? FontStyle.italic : FontStyle.normal,
              height: 1.35,
            ),
          ),
        );
      },
    );
  }

  /// Right-hand sidebar: who's connected, controls, and their questions.
  Widget _sidebar() {
    final int selN = _selected.isEmpty ? _students.length : _selected.length;
    return Container(
      color: T.surface.withValues(alpha: 0.4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
            child: Row(
              children: [
                Icon(Icons.people_rounded, color: T.fg(_c), size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Students (${_students.length})',
                      style: TextStyle(
                          color: T.text,
                          fontSize: 15,
                          fontWeight: FontWeight.w800)),
                ),
                // Read questions aloud vs silent.
                IconButton(
                  tooltip: tr('sem_readAloud'),
                  visualDensity: VisualDensity.compact,
                  icon: Icon(
                      _readAloudQuestions
                          ? Icons.volume_up_rounded
                          : Icons.volume_off_rounded,
                      color: _readAloudQuestions ? _c : T.subtext),
                  onPressed: () => setState(
                      () => _readAloudQuestions = !_readAloudQuestions),
                ),
              ],
            ),
          ),
          // Master switch: open / close the floor for questions.
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 6, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                      _questionsEnabled
                          ? tr('sem_questionsOpen')
                          : tr('sem_questionsOff'),
                      style: TextStyle(color: T.subtext, fontSize: 12.5)),
                ),
                Switch(
                  value: _questionsEnabled,
                  activeThumbColor: _c,
                  onChanged: _setQuestionsEnabled,
                ),
              ],
            ),
          ),
          if (_students.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 6),
              child: TakiButton(
                color: _c,
                filled: false,
                height: 40,
                icon: Icons.note_add_rounded,
                label: trv('sem_sendNotesTo', {'n': '$selN'}),
                onTap: () => _composeHandout(),
              ),
            ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_students.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(tr('sem_waitStudents'),
                          style: TextStyle(
                              color: T.subtext, fontSize: 13, height: 1.35)),
                    )
                  else
                    for (final MapEntry<String, _Student> e
                        in _students.entries)
                      _sidebarStudentRow(e.key, e.value),
                  if (_questions.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Icon(Icons.help_outline_rounded,
                            color: T.fg(_c), size: 18),
                        const SizedBox(width: 6),
                        Text('Questions',
                            style: TextStyle(
                                color: T.text,
                                fontSize: 14,
                                fontWeight: FontWeight.w800)),
                      ],
                    ),
                    const SizedBox(height: 8),
                    for (int i = 0; i < _questions.length; i++)
                      _sidebarQuestion(i),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sidebarStudentRow(String id, _Student s) {
    final bool sel = _selected.contains(id);
    return InkWell(
      borderRadius: BorderRadius.circular(T.rCard),
      onTap: () => _toggleSelect(id), // select for a targeted handout
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: s.handRaised
              ? Colors.amber.withValues(alpha: 0.18)
              : sel
                  ? _c.withValues(alpha: 0.15)
                  : T.surface,
          borderRadius: BorderRadius.circular(T.rCard),
          border: Border.all(
              color: s.handRaised
                  ? Colors.amber.shade600
                  : sel
                      ? _c
                      : T.border,
              width: (s.handRaised || sel) ? 2 : 1),
        ),
        child: Row(
          children: [
            Icon(sel ? Icons.check_circle_rounded : Icons.person_rounded,
                size: 18, color: sel ? _c : T.fg(_c)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(s.name,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: T.text,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600)),
            ),
            if (s.handRaised)
              Icon(Icons.back_hand_rounded,
                  size: 17, color: Colors.amber.shade700),
          ],
        ),
      ),
    );
  }

  Widget _sidebarQuestion(int i) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: BoxDecoration(
        color: _c.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: _c, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                    trv('sem_studentAsks', {'name': _questions[i].studentName}),
                    style: TextStyle(
                        color: T.subtext,
                        fontSize: 12,
                        fontWeight: FontWeight.w700)),
              ),
              InkWell(
                onTap: () => setState(() => _questions.removeAt(i)),
                child: Icon(Icons.check_circle_outline_rounded,
                    color: T.fg(_c), size: 20),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Text(_questions[i].text,
              style: TextStyle(
                  color: T.text,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  height: 1.3)),
        ],
      ),
    );
  }

  Widget _joiningView() {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
          child: TextField(
            controller: _nameCtl,
            textCapitalization: TextCapitalization.words,
            hintLocales: [localeFor(_lang)],
            style: TextStyle(color: T.text),
            decoration: InputDecoration(
              labelText: tr('sem_yourName'),
              labelStyle: TextStyle(color: T.subtext),
              prefixIcon: Icon(Icons.person_rounded, color: T.fg(_c)),
              filled: true,
              fillColor: T.surface,
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: T.border, width: 1.5),
                borderRadius: BorderRadius.circular(T.rCard),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(color: _c, width: 2),
                borderRadius: BorderRadius.circular(T.rCard),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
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

  /// Student's ask bar: raise a hand for attention, and type OR hold-to-talk to
  /// ask a question any time (unless the teacher has closed questions).
  Widget _askBar() {
    if (!_questionsAllowed) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
        child: Text(tr('sem_questionsClosed'),
            textAlign: TextAlign.center,
            style: TextStyle(color: T.subtext, fontSize: 13)),
      );
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      decoration: BoxDecoration(
        color: T.surface,
        border: Border(top: BorderSide(color: T.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_askRecording)
            Padding(
              padding: const EdgeInsets.only(left: 4, bottom: 6),
              child: Text(tr('sem_holdSpeak'),
                  style: TextStyle(color: T.recDot, fontSize: 12.5)),
            ),
          Row(
            children: [
              // Raise hand (attention flag — optional, doesn't gate asking).
              GestureDetector(
                onTap: _toggleHand,
                child: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: _handRaised
                        ? Colors.amber.withValues(alpha: 0.2)
                        : T.surface,
                    shape: BoxShape.circle,
                    border: Border.all(
                        color:
                            _handRaised ? Colors.amber.shade600 : T.border,
                        width: 1.5),
                  ),
                  child: Icon(Icons.back_hand_rounded,
                      color:
                          _handRaised ? Colors.amber.shade700 : T.subtext),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _questionCtl,
                  style: TextStyle(color: T.text),
                  minLines: 1,
                  maxLines: 3,
                  hintLocales: [localeFor(_lang)],
                  onSubmitted: (_) => _sendQuestion(),
                  decoration: InputDecoration(
                    hintText: tr('sem_yourQuestion'),
                    hintStyle: TextStyle(color: T.subtext),
                    filled: true,
                    fillColor: T.bg,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(T.rCard),
                      borderSide: BorderSide(color: T.border),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Hold-to-talk: speak the question in your own language.
              Listener(
                onPointerDown: (_) => _startAskMic(),
                onPointerUp: (_) => _stopAskMic(),
                onPointerCancel: (_) => _stopAskMic(),
                child: Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(
                    color: _askRecording ? T.recDot : T.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: _c, width: 1.5),
                  ),
                  child: Icon(Icons.mic_rounded,
                      color: _askRecording ? Colors.white : T.fg(_c)),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filled(
                style: IconButton.styleFrom(backgroundColor: _c),
                icon: const Icon(Icons.send_rounded, color: Colors.white),
                onPressed: _sendQuestion,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _listeningView() {
    return Column(
      children: [
        // The host left, but the notes are still here — say so plainly rather
        // than dumping the attendee back to the role picker (which used to
        // destroy the transcript and its Save button with it).
        if (_ended)
          Container(
            width: double.infinity,
            color: T.band(_c),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Text(tr('sem_endedKeepNotes'),
                style: TextStyle(
                    color: T.on(_c), fontSize: 13, fontWeight: FontWeight.w700)),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                      color: _ended
                          ? T.subtext
                          : const Color(0xFF16A34A),
                      shape: BoxShape.circle)),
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
              if (_handouts.isNotEmpty)
                TextButton.icon(
                  onPressed: _showHandouts,
                  icon: Icon(Icons.description_rounded,
                      color: T.fg(_c), size: 22),
                  label: Text('${_handouts.length}',
                      style: TextStyle(
                          color: T.fg(_c), fontWeight: FontWeight.w800)),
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
        _askBar(),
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
        return GestureDetector(
          // Tap a line to hear it again — you can't ask a lecturer to repeat.
          onTap: () => _replayLine(l),
          child: Container(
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
