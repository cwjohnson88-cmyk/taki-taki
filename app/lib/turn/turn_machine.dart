/// TurnMachine — the take-turns state machine (take-turns spec §2).
///
/// IDLE → CAPTURING → TRANSLATING → SPEAKING → IDLE
///
/// Orchestrates the three engines (ASR, MT, TTS) + the AudioRoute lane arbiter,
/// all behind interfaces, and exposes state to the UI via [ChangeNotifier].
///
/// The recognizer owns its own audio source, so the machine never threads audio
/// itself — it starts a turn, shows partials live, and on end-of-turn finalizes.
/// End-of-turn can come from the user (endTurn) OR from the recognizer detecting
/// end-of-speech on its own; both are handled.
///
/// Invariants (spec §2):
///   - exactly one audio route is live at a time — the capture lane is released
///     BEFORE the playback lane is acquired (AudioRoute throws on violation)
///   - a new turn while SPEAKING cancels playback (barge-in), never overlaps
///   - any state can fall back to IDLE on error/cancel — never hang
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../audio/audio_route.dart';
import '../i18n/i18n.dart';
import '../languages.dart';
import '../pipeline/adapters/offline_translator.dart' show OfflineMtUnsupported;
import '../phrasebook/thai_gender.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/preparable.dart';
import '../pipeline/speech_recognizer.dart';
import '../pipeline/synthesizer.dart';
import '../pipeline/translator.dart';
import '../safety/profanity.dart';
import 'turn_state.dart';

class TurnMachine extends ChangeNotifier {
  TurnMachine(
    this._recognizer,
    this._translator,
    this._synthesizer,
    this._audio, {
    required this.myLang,
    required this.theirLang,
    this.onLanguagesChanged,
    this.ownerGender,
    this.censorOutgoing,
  });

  final SpeechRecognizer _recognizer;
  final Translator _translator;
  final Synthesizer _synthesizer;
  final AudioRoute _audio;

  // Session language pair. Switching is one-tap (spec §4, §6).
  LangCode myLang;
  LangCode theirLang;

  /// Called whenever the language pair changes, so it can be persisted.
  final void Function(LangCode myLang, LangCode theirLang)? onLanguagesChanged;

  /// The owner's gender — used to pick a matching TTS voice when the owner is
  /// the one speaking (so the listener hears a male/female voice as set).
  final Gender Function()? ownerGender;

  /// Whether to censor strong language in YOUR outgoing turns (Settings toggle).
  /// Defaults to ON when not supplied. When false, nothing is masked/stripped.
  final bool Function()? censorOutgoing;

  /// The other person's gender — auto-detected from how they speak (their own
  /// Thai gender markers), or set manually. null = unknown. Used where the
  /// listener's gender actually changes the translation (compliments, Spanish
  /// adjective agreement). The owner's own gender is separate and always applies.
  Gender? partnerGender;
  bool _partnerGenderManual = false;
  bool get partnerGenderAuto => !_partnerGenderManual;

  /// Set the partner's gender explicitly (manual override) — for a two-option
  /// guest toggle. Tapping the active one again clears back to auto-detect.
  void setPartnerGender(Gender g) {
    if (partnerGender == g && _partnerGenderManual) {
      partnerGender = null;
      _partnerGenderManual = false;
    } else {
      partnerGender = g;
      _partnerGenderManual = true;
    }
    notifyListeners();
  }

  /// Tap-cycle: unknown(auto) → male → female → unknown(auto).
  void cyclePartnerGender() {
    if (partnerGender == null) {
      partnerGender = Gender.male;
      _partnerGenderManual = true;
    } else if (partnerGender == Gender.male) {
      partnerGender = Gender.female;
      _partnerGenderManual = true;
    } else {
      partnerGender = null;
      _partnerGenderManual = false; // resume auto-detection
    }
    notifyListeners();
  }

  // ---- Observable state (UI binds to these) ------------------------------

  TurnState _state = TurnState.idle;
  TurnState get state => _state;

  /// Bumped on each prepareSession; lets a newer language switch supersede an
  /// in-flight prepare so a slow/offline engine can't strand us in `preparing`.
  int _prepGen = 0;

  /// True only while a turn is actively running — the one time language changes
  /// must wait. (`preparing` is NOT busy: you can re-pick a language mid-prepare.)
  bool get _inActiveTurn =>
      _state == TurnState.capturing ||
      _state == TurnState.translating ||
      _state == TurnState.speaking;

  Turn? _turn;
  // Gender of whoever spoke the most recent turn — so replaying its bubbles uses
  // the SAME voice as the live read (not the default first voice).
  Gender? _lastSpeaker;
  Turn? get currentTurn => _turn;

  /// Live recognized (source) text for the current turn.
  String sourceText = '';

  /// Live translated (target) text for the current turn.
  String targetText = '';

  /// In-memory transcript of completed turns this session (for "Save transcript").
  /// Each entry: {mine, primary (translation heard), secondary (what was said)}.
  final List<Map<String, dynamic>> history = <Map<String, dynamic>>[];

  /// Forget the running transcript (e.g. after saving / starting fresh).
  void clearHistory() {
    history.clear();
    notifyListeners();
  }

  String? errorMessage;

  /// True iff the mic is actively capturing — drives the compliance recording
  /// indicator (spec §5/§7).
  bool get isRecording => _state == TurnState.capturing;

  StreamSubscription<AsrEvent>? _asrSub;
  StreamSubscription<MtEvent>? _mtSub;
  StreamSubscription<SynthEvent>? _ttsSub;

  /// Measures perceived latency from recognized-text → translation → first audio.
  final Stopwatch _stageClock = Stopwatch();

  // ---- Public control surface (called by the UI) -------------------------

  /// Warm up engines for the session languages before the first turn, surfacing
  /// [TurnState.preparing] so the UI can show progress. Safe to call once.
  Future<void> prepareSession() async {
    // Only block while a turn is actually running; re-preparing over a stale
    // prepare is fine (and necessary so language switches aren't stuck).
    if (_state == TurnState.capturing ||
        _state == TurnState.translating ||
        _state == TurnState.speaking) {
      return;
    }
    final int gen = ++_prepGen;
    final Set<LangCode> langs = {myLang, theirLang};
    _enter(TurnState.preparing);
    debugPrint('[TurnMachine] preparing engines for $langs …');
    // Prepare each engine best-effort: a slow/offline engine is time-bounded and
    // a failure is skipped (we can still run; live turns fall back per-engine).
    for (final Object engine in [_recognizer, _translator, _synthesizer]) {
      if (gen != _prepGen) return; // superseded by a newer language switch
      if (engine is Preparable) {
        try {
          await engine.prepare(langs).timeout(const Duration(seconds: 8));
        } catch (e) {
          debugPrint('[TurnMachine] ${engine.runtimeType} prepare skipped: $e');
        }
      }
    }
    if (gen == _prepGen) {
      debugPrint('[TurnMachine] prepare complete — ready.');
      _enter(TurnState.idle);
    }
  }

  /// Begin a turn in [direction]. Mid-SPEAKING this is a barge-in (spec §2, §6).
  Future<void> startTurn(TurnDirection direction) async {
    if (_state == TurnState.speaking) {
      await _bargeIn();
    }
    if (_state != TurnState.idle) return;

    final Turn turn = _resolveTurn(direction);
    _turn = turn;
    sourceText = '';
    targetText = '';
    errorMessage = null;

    try {
      await _audio.acquireCapture();
    } catch (e) {
      _fail('Audio capture unavailable: $e');
      return;
    }

    _enter(TurnState.capturing);
    _asrSub = _recognizer.start(turn.sourceLang).listen(
      _onAsrEvent,
      onError: (Object e) => _fail('Speech recognition failed: $e'),
    );
  }

  /// End the capture phase (user tapped stop). Finalizes recognition; the
  /// [AsrFinal] drives the rest of the pipeline.
  Future<void> endTurn() async {
    if (_state != TurnState.capturing) return;
    _enter(TurnState.translating);
    await _audio.release(); // free the capture lane before playback can start
    await _recognizer.finish();
  }

  /// Inject a TYPED message as if it were recognized — the offline / no-mic
  /// fallback so two people can still communicate with no signal (or no on-device
  /// voice model). Runs the same translate → speak pipeline and produces a bubble.
  Future<void> submitTyped(TurnDirection direction, String text) async {
    if (_state != TurnState.idle || text.trim().isEmpty) return;
    _turn = _resolveTurn(direction);
    sourceText = '';
    targetText = '';
    errorMessage = null;
    _enter(TurnState.translating); // no capture phase — we already have the text
    await _onRecognized(text.trim());
  }

  /// Lightweight, side-effect-free translate for a LIVE preview while the
  /// user is still typing (Quick Chat auto-translate). Unlike [submitTyped]
  /// this never touches turn state, history, or auto-speak — each call is
  /// independent, so the caller can just fire one per debounced keystroke and
  /// ignore stale results (guard with a request-id/generation counter).
  Future<String> previewTranslate(
      String text, LangCode from, LangCode to) async {
    if (text.trim().isEmpty) return '';
    String out = '';
    // Live-preview is fire-and-forget from a keystroke debounce, so ANY throw
    // here lands in the void as an unhandled async error (it did: offline +
    // a language with no on-device model crashed the zone on every keypress).
    // A preview that can't be produced is not an error worth surfacing — the
    // real turn reports properly via _fail — so degrade to empty.
    try {
      await for (final MtEvent e
          in _translator.translate(text.trim(), from, to)) {
        if (e is MtPartial) out = e.text;
        if (e is MtFinal) out = e.text;
      }
    } catch (e) {
      debugPrint('[MT] preview unavailable: $e');
      return '';
    }
    return out;
  }

  /// Replay arbitrary [text] in [lang] — tap a transcript bubble to hear it
  /// again. Only when idle, so it can't collide with a live turn.
  Future<void> replay(String text, LangCode lang) async {
    if (_state != TurnState.idle || text.trim().isEmpty) return;
    try {
      await _audio.acquirePlayback();
    } catch (_) {
      return;
    }
    _enter(TurnState.speaking);
    // Voice gender = the gender of whoever SPEAKS this language, taken from the
    // CURRENT selection — the owner for the owner's language, the guest
    // (partnerGender) for theirs. Deriving it from the replayed language (not
    // the last live turn's speaker) is what makes a replay respect a gender the
    // user just changed: flipping the guest back to male must drop the female
    // voice. NEVER null — the TTS engine would then pick whatever voice sorts
    // first (often female), the "female slipped in" bug.
    Gender? speaker;
    if (lang == myLang) {
      speaker = ownerGender?.call();
    } else if (lang == theirLang) {
      speaker = partnerGender;
    }
    final String voiceGender = genderToString(
        speaker ?? _lastSpeaker ?? ownerGender?.call() ?? Gender.male);
    _ttsSub = _synthesizer.speak(text, lang, voiceGender: voiceGender).listen(
      (SynthEvent e) {
        if (e is SynthCompleted) _finish();
      },
      onError: (Object e) => _finish(),
      onDone: () {
        if (_state == TurnState.speaking) _finish();
      },
    );
  }

  /// Cancel everything and return to IDLE (spec §6).
  Future<void> cancel() async {
    await _teardown();
    _turn = null;
    _enter(TurnState.idle);
  }

  /// Swap source/target languages for the session — one tap (spec §4, §6).
  void swapLanguages() {
    if (_inActiveTurn) return;
    final LangCode tmp = myLang;
    myLang = theirLang;
    theirLang = tmp;
    onLanguagesChanged?.call(myLang, theirLang);
    notifyListeners();
  }

  /// Change the user's language (the pair is kept distinct: picking the other
  /// side's language swaps them). Re-prepares engines for the new language.
  Future<void> setMyLang(LangCode code) async {
    if (_inActiveTurn || code == myLang) return;
    if (code == theirLang) theirLang = myLang;
    myLang = code;
    onLanguagesChanged?.call(myLang, theirLang);
    notifyListeners();
    await prepareSession();
  }

  /// Change the other party's language (kept distinct; re-prepares engines).
  Future<void> setTheirLang(LangCode code) async {
    if (_inActiveTurn || code == theirLang) return;
    if (code == myLang) myLang = theirLang;
    theirLang = code;
    onLanguagesChanged?.call(myLang, theirLang);
    notifyListeners();
    await prepareSession();
  }

  @override
  void dispose() {
    _teardown();
    super.dispose();
  }

  // ---- Pipeline event handlers -------------------------------------------

  void _onAsrEvent(AsrEvent event) {
    switch (event) {
      case AsrPartial(:final text):
        sourceText = text;
        notifyListeners();
      case AsrFinal(:final text):
        _onRecognized(text);
    }
  }

  Future<void> _onRecognized(String text) async {
    // The final can arrive after endTurn (TRANSLATING) or from the recognizer
    // auto-detecting end-of-speech while still CAPTURING.
    if (_state == TurnState.capturing) {
      _enter(TurnState.translating);
      await _audio.release();
    } else if (_state != TurnState.translating) {
      return;
    }

    final Turn turn = _turn!;

    // Outgoing content filter (Quick Chat). YOU see a slur you said as "f***" so
    // you notice; the other person gets it REMOVED entirely (no hint). Incoming
    // speech (theirs→mine) is left intact so you understand it; Learn isn't filtered.
    final bool censor = censorOutgoing?.call() ?? true;
    String translateText = text;
    if (censor && turn.direction == TurnDirection.mineToTheirs) {
      sourceText = maskProfanityDisplay(text, turn.sourceLang); // my side
      translateText = stripProfanity(text, turn.sourceLang); // their side
    } else {
      sourceText = text;
    }

    // If the OTHER person just spoke Thai, detect their gender from their own
    // markers (ค่ะ/ฉัน → female, ครับ/ผม → male). Manual override wins.
    if (turn.direction == TurnDirection.theirsToMine &&
        languageFor(turn.sourceLang).mtCode == 'th' &&
        !_partnerGenderManual) {
      final Gender? detected = detectThaiGender(text);
      if (detected != null) partnerGender = detected;
    }

    notifyListeners();
    if (text.trim().isEmpty) {
      // Empty result often means no on-device voice model for this language when
      // offline — point the user at the typed fallback so it's never a dead end.
      _fail('Didn\'t catch that — try again, or tap the box above to type.');
      return;
    }
    // You said only an explicit word: show it masked on your side, but send the
    // other person nothing at all.
    if (translateText.trim().isEmpty) {
      targetText = '';
      notifyListeners();
      await _finish();
      return;
    }

    _stageClock
      ..reset()
      ..start();
    _mtSub = _translator
        .translate(translateText, turn.sourceLang, turn.targetLang)
        .listen(
      (MtEvent e) {
        // Target-side filter: a benign source can translate to a swear in the
        // other language (e.g. an insult that only exists there). Strip it from
        // what THEY hear — only on your-side turns; their speech to you is intact.
        String filter(String t) =>
            censor && turn.direction == TurnDirection.mineToTheirs
                ? stripProfanity(t, turn.targetLang)
                : t;
        switch (e) {
          case MtPartial(:final text):
            targetText = filter(text);
            notifyListeners();
          case MtFinal(:final text):
            debugPrint('[latency] MT done at ${_stageClock.elapsedMilliseconds}ms');
            final String out = filter(text);
            targetText = out;
            notifyListeners();
            _speak(out);
        }
      },
      onError: (Object e) => _fail(_mtErrorMessage(e, turn.targetLang)),
    );
  }

  Future<void> _speak(String text) async {
    if (_state != TurnState.translating) return;
    final Turn turn = _turn!;
    try {
      await _audio.acquirePlayback();
    } catch (e) {
      _fail('Audio output unavailable: $e');
      return;
    }
    _enter(TurnState.speaking);
    // Voice gender = the gender of whoever SPOKE this turn: the owner when it's
    // mine→theirs, the detected partner when it's theirs→mine.
    final Gender? speaker = turn.direction == TurnDirection.mineToTheirs
        ? ownerGender?.call()
        : partnerGender;
    _lastSpeaker = speaker; // remembered for replay
    // Never leave it unset — an unknown partner gender would fall through to the
    // synth's default (female). Default to male, matching the GUEST toggle (which
    // shows male until changed); the toggle / Thai auto-detect override it.
    final String voiceGender = genderToString(speaker ?? Gender.male);
    _ttsSub =
        _synthesizer.speak(text, turn.targetLang, voiceGender: voiceGender).listen(
      (SynthEvent e) {
        if (e is SynthStarted) {
          debugPrint(
              '[latency] first audio at ${_stageClock.elapsedMilliseconds}ms (recognized→spoken)');
        } else if (e is SynthCompleted) {
          _finish();
        }
      },
      onError: (Object e) => _fail('Speech playback failed: $e'),
      onDone: () {
        if (_state == TurnState.speaking) _finish();
      },
    );
  }

  // ---- Internals ---------------------------------------------------------

  Turn _resolveTurn(TurnDirection direction) {
    return switch (direction) {
      TurnDirection.mineToTheirs =>
        Turn(direction: direction, sourceLang: myLang, targetLang: theirLang),
      TurnDirection.theirsToMine =>
        Turn(direction: direction, sourceLang: theirLang, targetLang: myLang),
    };
  }

  Future<void> _bargeIn() async {
    await _synthesizer.stop();
    await _teardown();
    _turn = null;
    _enter(TurnState.idle);
  }

  /// Guards [_finish] against running twice for one turn. `SynthCompleted` and
  /// the stream's `onDone` BOTH call it, and `_finish` only flips the state to
  /// idle *after* `await _teardown()` — so the `_state == speaking` check in
  /// onDone still passed while the first call was suspended, appending the same
  /// exchange to the transcript twice (duplicate bubbles, duplicated saves).
  bool _finishing = false;

  Future<void> _finish() async {
    if (_finishing) return;
    _finishing = true;
    try {
      await _finishOnce();
    } finally {
      _finishing = false;
    }
  }

  Future<void> _finishOnce() async {
    final Turn? t = _turn;
    if (t != null &&
        sourceText.trim().isNotEmpty &&
        targetText.trim().isNotEmpty) {
      history.add(<String, dynamic>{
        'mine': t.direction == TurnDirection.mineToTheirs,
        'primary': targetText,
        'secondary': sourceText,
      });
    }
    await _teardown();
    _turn = null;
    _enter(TurnState.idle);
  }

  /// Turn an MT failure into something a traveler can act on. A language with no
  /// on-device model (Khmer/Punjabi/Cantonese) is not broken — it just needs a
  /// connection — so say that by name instead of leaking the exception text.
  String _mtErrorMessage(Object e, LangCode target) {
    if (e is OfflineMtUnsupported) {
      return trv('mt_needsInternetForLang',
          <String, String>{'lang': languageLabel(target)});
    }
    return 'Translation failed: $e';
  }

  void _fail(String message) {
    errorMessage = message;
    _teardown();
    _turn = null;
    _enter(TurnState.idle);
  }

  /// Best-effort release of every resource regardless of current state.
  Future<void> _teardown() async {
    await _asrSub?.cancel();
    _asrSub = null;
    await _mtSub?.cancel();
    _mtSub = null;
    await _ttsSub?.cancel();
    _ttsSub = null;
    try {
      await _recognizer.cancel();
    } catch (_) {}
    try {
      await _synthesizer.stop();
    } catch (_) {}
    try {
      await _audio.release();
    } catch (_) {}
  }

  void _enter(TurnState s) {
    _state = s;
    notifyListeners();
  }
}
