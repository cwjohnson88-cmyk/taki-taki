/// Split Talk — ONE phone, two people, SPLIT audio. The owner wears earbuds
/// (earbud mic in, private earbud playback) and the guest uses the phone directly
/// (phone mic in, loudspeaker out). Take-turns / half-duplex: HOLD your button to
/// talk; on release it translates and plays to the OTHER person's device.
///
/// Per turn the audio is routed to the right place:
///   - Owner talks  → earbud mic  → translate → LOUDSPEAKER (guest hears)
///   - Guest talks  → phone mic    → translate → EARBUDS     (owner hears, private)
///
/// Android allows only one active mic + one primary output at a time, so this is
/// half-duplex by necessity (you can't have both mics live / split output at once).
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../brand.dart';
import '../languages.dart';
import '../phrasebook/thai_gender.dart';
import '../pipeline/adapters/gemini_translator.dart';
import '../pipeline/adapters/genderizing_translator.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
import '../pipeline/adapters/google_cloud_tts.dart';
import '../pipeline/adapters/hybrid_synthesizer.dart';
import '../pipeline/adapters/hybrid_translator.dart';
import '../pipeline/adapters/offline_synthesizer.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/adapters/platform_speech_recognizer.dart';
import '../pipeline/adapters/streaming_mic_recognizer.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/speech_recognizer.dart';
import '../pipeline/synthesizer.dart';
import '../pipeline/translator.dart';
import '../safety/profanity.dart';

class _Msg {
  _Msg(this.owner, this.original, this.translation);
  final bool owner; // true = owner (earbuds), false = guest (phone)
  final String original;
  final String translation;
}

class SplitTalkScreen extends StatefulWidget {
  const SplitTalkScreen({
    super.key,
    required this.prefs,
    required this.myLang,
    required this.theirLang,
  });
  final AppPrefs prefs;
  final String myLang;
  final String theirLang;

  @override
  State<SplitTalkScreen> createState() => _SplitTalkScreenState();
}

class _SplitTalkScreenState extends State<SplitTalkScreen> {
  late final StreamingMicRecognizer _streamMic = StreamingMicRecognizer(
      () => widget.prefs.googleApiKey,
      allowBluetoothMic: true);
  final SpeechRecognizer _recognizer =
      PlatformSpeechRecognizer(pauseFor: const Duration(milliseconds: 1500));
  late final GoogleCloudTts _cloudTts = GoogleCloudTts(
      () => widget.prefs.googleApiKey,
      gain: () => widget.prefs.volumeBoost);
  late final Synthesizer _synth = HybridSynthesizer(
    _cloudTts,
    OfflineSynthesizer(),
    () => widget.prefs.googleApiKey.isNotEmpty,
  );

  // Gender of whoever is speaking / listening this turn — drives gendered Thai etc.
  Gender _speakerGender = Gender.male;
  Gender _listenerGender = Gender.male;
  late final Translator _translator = HybridTranslator(
    GeminiTranslator(
      () => widget.prefs.geminiApiKey,
      () => _speakerGender,
      () => _listenerGender,
    ),
    GenderizingTranslator(
      HybridTranslator(
        GoogleCloudTranslator(() => widget.prefs.googleApiKey),
        OfflineTranslator(),
        (_) => widget.prefs.googleApiKey.isNotEmpty,
      ),
      () => _speakerGender,
    ),
    (tgt) => widget.prefs.geminiApiKey.isNotEmpty && needsLlmForGender(tgt),
  );

  bool get _cloud => widget.prefs.googleApiKey.isNotEmpty;
  Gender get _ownerGender => genderFromString(widget.prefs.ownerGender);
  Gender _guestGender = Gender.male;

  late String _myLang = widget.myLang;
  late String _theirLang = widget.theirLang;

  bool _listening = false;
  bool _activeOwner = true;
  String _partial = '';
  String _lastPartial = '';
  final List<_Msg> _msgs = [];
  final ScrollController _scroll = ScrollController();
  StreamSubscription<SttPhrase>? _micSub;
  StreamSubscription<AsrEvent>? _asrSub;
  Timer? _watchdog;

  @override
  void dispose() {
    _watchdog?.cancel();
    _micSub?.cancel();
    _asrSub?.cancel();
    _streamMic.dispose();
    _recognizer.cancel();
    _synth.stop();
    _scroll.dispose();
    super.dispose();
  }

  // ---- hold-to-talk (per person) ----

  void _startHold(bool owner) {
    if (_listening) return;
    _activeOwner = owner;
    _lastPartial = '';
    final String src = owner ? _myLang : _theirLang;
    setState(() {
      _listening = true;
      _partial = '';
    });
    if (_cloud) {
      // Earbud mic for the owner; phone built-in mic for the guest.
      _streamMic.allowBluetoothMic = owner;
      _micSub = _streamMic.start(src).listen(
        (SttPhrase p) {
          _lastPartial = p.text;
          if (mounted) setState(() => _partial = p.text);
        },
        onError: (Object e) => debugPrint('[split] mic error: $e'),
      );
    } else {
      _asrSub = _recognizer.start(src).listen(
        (AsrEvent e) {
          switch (e) {
            case AsrPartial(:final text):
              _lastPartial = text;
              if (mounted) setState(() => _partial = text);
            case AsrFinal(:final text):
              if (text.trim().isNotEmpty) _lastPartial = text;
          }
        },
        onError: (_) {},
      );
    }
    _watchdog?.cancel();
    _watchdog = Timer(const Duration(seconds: 30), () {
      if (_listening) _endHold();
    });
  }

  Future<void> _endHold() async {
    if (!_listening) return;
    _watchdog?.cancel();
    setState(() {
      _listening = false;
      _partial = '';
    });
    if (_cloud) {
      await _micSub?.cancel();
      _micSub = null;
      await _streamMic.stop();
    } else {
      await _asrSub?.cancel();
      _asrSub = null;
      await _recognizer.cancel();
    }
    final String text = _lastPartial.trim();
    _lastPartial = '';
    if (text.isNotEmpty) unawaited(_translateAndPlay(text, _activeOwner));
  }

  Future<void> _translateAndPlay(String text, bool owner) async {
    final String src = owner ? _myLang : _theirLang;
    final String tgt = owner ? _theirLang : _myLang;
    // Content filter — never transmit explicit words (you can study them in Learn).
    final String t = maskProfanity(text, src);
    if (t.isEmpty) return;
    _speakerGender = owner ? _ownerGender : _guestGender;
    _listenerGender = owner ? _guestGender : _ownerGender;
    String translation = '';
    try {
      await for (final MtEvent e in _translator.translate(t, src, tgt)) {
        if (e is MtFinal) translation = e.text;
      }
    } catch (_) {}
    if (translation.isEmpty) return;
    setState(() => _msgs.add(_Msg(owner, t, translation)));
    _autoScroll();
    // Route to the LISTENER's device: owner's turn → guest hears → loudspeaker;
    // guest's turn → owner hears → earbuds (system route).
    if (_cloud) {
      try {
        await _cloudTts.setLoudspeaker(owner);
      } catch (_) {}
    }
    _synth
        .speak(translation, tgt, voiceGender: genderToString(_speakerGender))
        .listen((_) {}, onError: (_) {});
  }

  void _autoScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(_scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
      }
    });
  }

  Future<void> _pickLang({required bool owner}) async {
    final String? code = await kLanguageSheet(context,
        current: owner ? _myLang : _theirLang,
        title: owner ? 'You (earbuds) speak' : 'Guest (phone) speaks');
    if (code == null) return;
    setState(() {
      if (owner) {
        _myLang = code;
        if (_theirLang == code) _theirLang = widget.theirLang;
      } else {
        _theirLang = code;
        if (_myLang == code) _myLang = widget.myLang;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return KFrame(
      title: 'Split Talk',
      onBack: () => Navigator.of(context).pop(),
      trailing: _guestGenderToggle(),
      body: Column(
        children: [
          // Owner ⇄ guest language bar.
          KLangBar(
            left: '🎧 ${languageName(_myLang)}',
            right: '📱 ${languageName(_theirLang)}',
            onTapLeft: _listening ? null : () => _pickLang(owner: true),
            onTapRight: _listening ? null : () => _pickLang(owner: false),
            onSwap: _listening
                ? null
                : () => setState(() {
                      final String tmp = _myLang;
                      _myLang = _theirLang;
                      _theirLang = tmp;
                    }),
          ),
          Expanded(
            child: _msgs.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                          'You wear the earbuds; your guest uses the phone.\n\n'
                          'Hold YOUR button to talk — when you let go it plays to '
                          'the other person.',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: K.navyMuted, fontSize: 16, height: 1.5)),
                    ),
                  )
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    itemCount: _msgs.length,
                    itemBuilder: (_, i) {
                      final _Msg m = _msgs[i];
                      return KBubble(
                          mine: m.owner,
                          primary: m.translation,
                          secondary: m.original);
                    },
                  ),
          ),
          if (_partial.isNotEmpty)
            Padding(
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
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
            child: Row(
              children: [
                Expanded(
                    child: _holdButton(
                        owner: true,
                        icon: Icons.headset_mic,
                        label: languageNativeName(_myLang))),
                const SizedBox(width: 12),
                Expanded(
                    child: _holdButton(
                        owner: false,
                        icon: Icons.smartphone,
                        label: languageNativeName(_theirLang))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _holdButton(
      {required bool owner, required IconData icon, required String label}) {
    final bool active = _listening && _activeOwner == owner;
    // While the other person is mid-turn, dim this button.
    final bool disabled = _listening && _activeOwner != owner;
    return Opacity(
      opacity: disabled ? 0.4 : 1.0,
      child: Listener(
        onPointerDown: (_) {
          if (!disabled) _startHold(owner);
        },
        onPointerUp: (_) {
          if (active) _endHold();
        },
        onPointerCancel: (_) {
          if (active) _endHold();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            color: active ? K.blue : K.cream,
            borderRadius: BorderRadius.circular(K.rTile),
            border: Border.all(color: K.gold, width: K.tileBorder),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: active ? K.cream : K.blue, size: 30),
              const SizedBox(height: 6),
              Text(active ? 'Recording…' : label,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: active ? K.cream : K.navy,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
              Text(owner ? 'You · earbuds' : 'Guest · phone',
                  style: TextStyle(
                      color: active ? const Color(0xFFE3D4A6) : K.creamMuted,
                      fontSize: 12)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _guestGenderToggle() {
    final bool female = _guestGender == Gender.female;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('GUEST',
            style: TextStyle(color: K.gold, fontSize: 9, letterSpacing: 0.5)),
        const SizedBox(height: 2),
        InkWell(
          onTap: () => setState(
              () => _guestGender = female ? Gender.male : Gender.female),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: K.gold,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(female ? Icons.female : Icons.male,
                size: 30, color: K.blue),
          ),
        ),
      ],
    );
  }
}
