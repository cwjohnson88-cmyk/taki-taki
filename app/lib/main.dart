/// Entry point — loads persisted language prefs, routes to first-run language
/// selection or the take-turns screen, and wires the ON-DEVICE (free) pipeline.
///
/// Composition root: the ONLY place concrete adapters are chosen. The online
/// (cloud) adapters drop in here behind the same interfaces with no downstream
/// changes; the connectivity auto-switch later selects per turn (tier spec §2).
library;

import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';

import 'app_prefs.dart';
import 'audio/audio_route.dart';
import 'i18n/i18n.dart';
import 'languages.dart';
import 'net/net_status.dart';
import 'phrasebook/phrasebook.dart';
import 'phrasebook/thai_gender.dart';
import 'pipeline/adapters/cloud_turn_recognizer.dart';
import 'pipeline/adapters/gemini_translator.dart';
import 'pipeline/adapters/slang_gloss_translator.dart';
import 'pipeline/adapters/genderizing_translator.dart';
import 'pipeline/adapters/google_cloud_translator.dart';
import 'pipeline/adapters/google_cloud_tts.dart';
import 'pipeline/adapters/hybrid_speech_recognizer.dart';
import 'pipeline/adapters/hybrid_synthesizer.dart';
import 'pipeline/adapters/hybrid_translator.dart';
import 'pipeline/adapters/offline_model_store.dart';
import 'pipeline/adapters/offline_synthesizer.dart';
import 'pipeline/adapters/offline_translator.dart';
import 'pipeline/adapters/sherpa_recognizer.dart';
import 'pipeline/adapters/phrasebook_translator.dart';
import 'pipeline/adapters/platform_speech_recognizer.dart';
import 'pipeline/adapters/whisper_mic_recognizer.dart';
import 'taki.dart';
import 'turn/turn_machine.dart';
import 'ui/first_run_screen.dart';
import 'ui/home_hub_screen.dart';
import 'ui/message_screen.dart';
import 'ui/splash_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Draw the FIRST frame immediately — a flat splash-dark screen — and do the
  // async boot (prefs, i18n bundle, phrasebook asset) behind it. Awaiting those
  // before runApp left the native launch window sitting blank the whole time.
  runApp(const _Boot());
}

/// Instant dark first frame while prefs/i18n/phrasebook load (~hundreds of ms),
/// then the real app (whose brand splash plays as usual). Its background matches
/// the native launch window AND the splash's own dark, so the handoff is
/// invisible — tap the icon, see the splash.
class _Boot extends StatefulWidget {
  const _Boot();

  @override
  State<_Boot> createState() => _BootState();
}

class _BootState extends State<_Boot> {
  AppPrefs? _prefs;
  Phrasebook? _book;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final AppPrefs prefs = await AppPrefs.load();
    // Render the whole UI in the owner's native language (falls back to English).
    await I18n.load(prefs.nativeLang ?? prefs.myLang);
    Phrasebook book;
    try {
      book = await Phrasebook.load();
    } catch (_) {
      book = Phrasebook.empty(); // degrade to MT-only if the asset is missing
    }
    if (!mounted) return;
    setState(() {
      _prefs = prefs;
      _book = book;
    });
  }

  @override
  Widget build(BuildContext context) {
    final AppPrefs? prefs = _prefs;
    if (prefs == null) {
      return const MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
            backgroundColor: Color(0xFF0F1226), body: SizedBox.expand()),
      );
    }
    return TranslationApp(prefs: prefs, phrasebook: _book!);
  }
}

class TranslationApp extends StatefulWidget {
  const TranslationApp({super.key, required this.prefs, required this.phrasebook});
  final AppPrefs prefs;
  final Phrasebook phrasebook;

  @override
  State<TranslationApp> createState() => _TranslationAppState();
}

class _TranslationAppState extends State<TranslationApp>
    with WidgetsBindingObserver {
  TurnMachine? _machine;
  bool _showSplash = true; // brand splash on cold launch (3s / tap to skip)
  // Follow the OS light/dark setting; rebuild when it changes.
  Brightness _brightness =
      WidgetsBinding.instance.platformDispatcher.platformBrightness;
  // Bundled offline recognizer (sherpa-onnx) — created once, reused across rebuilds.
  late final SherpaRecognizer _sherpa = SherpaRecognizer(offlineModelStore);
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  StreamSubscription<List<SharedMediaFile>>? _shareSub;

  @override
  void didChangePlatformBrightness() {
    final Brightness b =
        WidgetsBinding.instance.platformDispatcher.platformBrightness;
    if (b != _brightness) setState(() => _brightness = b);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.prefs.hasOwnerLang) {
      // ALWAYS reopen in the chosen native language (in-session swaps don't stick).
      final String my = widget.prefs.nativeLang ?? widget.prefs.myLang!;
      _machine = _buildMachine(my, widget.prefs.theirLang);
    }
    _initShareHandling();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _shareSub?.cancel();
    super.dispose();
  }

  /// Receive a voice note or text shared into the app from WhatsApp/Messenger/etc.
  /// and open the Message screen to translate it (cold launch + while running).
  void _initShareHandling() {
    ReceiveSharingIntent.instance.getInitialMedia().then(
      (List<SharedMediaFile> media) {
        _handleShared(media);
        ReceiveSharingIntent.instance.reset();
      },
    );
    _shareSub = ReceiveSharingIntent.instance
        .getMediaStream()
        .listen(_handleShared, onError: (_) {});
  }

  void _handleShared(List<SharedMediaFile> media) {
    if (media.isEmpty || _machine == null) return;
    final SharedMediaFile f = media.first;
    final String my = widget.prefs.nativeLang ?? widget.prefs.myLang!;
    final bool isText =
        f.type == SharedMediaType.text || f.type == SharedMediaType.url;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _navKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => MessageScreen(
            prefs: widget.prefs,
            myLang: my,
            theirLang: _machine!.theirLang,
            initialText: isText ? f.path : null,
            initialAudioPath: isText ? null : f.path,
          ),
        ),
      );
    });
  }

  TurnMachine _buildMachine(String my, String their) {
    return TurnMachine(
      // Cloud speech (all 15 languages, server-side) when the cloud is unlocked
      // (key set) AND online; else the on-device recognizer — so Quick Chat stays
      // usable offline / on the free tier. Mirrors the translation/TTS hybrids.
      HybridSpeechRecognizer(
        CloudTurnRecognizer(() => widget.prefs.googleApiKey),
        // Desktop has no usable dictation → local Whisper (Quick Chat is the
        // single-device counter mode when the customer has no phone).
        (Platform.isWindows || Platform.isLinux || Platform.isMacOS)
            ? WhisperMicRecognizer()
            : PlatformSpeechRecognizer(),
        () => widget.prefs.googleApiKey.isNotEmpty,
        offline: _sherpa, // bundled offline engine, preferred when its pack is installed
        offlineReady: () => _sherpa.isAvailable,
      ),
      // Slang comprehension wraps the whole stack: when you read the other
      // person, their street slang comes back as what it MEANS; the myLang guard
      // leaves your OUTBOUND messages untouched (never glossed at the peer).
      SlangGlossTranslator(
      // Verified phrasebook first (gender-rendered); else hybrid: cloud when a
      // key is set + reachable, ML Kit offline fallback.
      PhrasebookTranslator(
        widget.phrasebook,
        // Accuracy first (user's call): for agreement-gender languages (Spanish
        // etc.) use the gender-aware Gemini translation — now fast because its
        // "thinking" phase is disabled in GeminiTranslator. Thai/others take the
        // fast Google + gender-swap path.
        HybridTranslator(
          GeminiTranslator(
            () => widget.prefs.geminiApiKey,
            () => genderFromString(widget.prefs.ownerGender),
            () => _machine?.partnerGender,
          ),
          GenderizingTranslator(
            HybridTranslator(
              GoogleCloudTranslator(() => widget.prefs.googleApiKey),
              OfflineTranslator(),
              // Cloud only when online — offline goes straight to ML Kit (no
              // multi-second cloud timeout before falling back).
              (_) => widget.prefs.googleApiKey.isNotEmpty &&
                  NetStatus.instance.isOnline,
            ),
            () => genderFromString(widget.prefs.ownerGender),
          ),
          (tgt) =>
              widget.prefs.geminiApiKey.isNotEmpty &&
              NetStatus.instance.isOnline &&
              needsLlmForGender(tgt),
        ),
        () => genderFromString(widget.prefs.ownerGender),
      ),
      myLang: () =>
          widget.prefs.nativeLang ?? widget.prefs.myLang ?? 'en',
      ),
      // Real cloud voices (natural male/female per language) when a Google key is
      // set; device TTS otherwise / offline.
      HybridSynthesizer(
        GoogleCloudTts(() => widget.prefs.googleApiKey,
            gain: () => widget.prefs.volumeBoost),
        OfflineSynthesizer(),
        // Cloud voices only when online — offline uses the device voice instantly
        // instead of waiting out a cloud-TTS timeout.
        () => widget.prefs.googleApiKey.isNotEmpty && NetStatus.instance.isOnline,
      ),
      AudioRoute(),
      myLang: my,
      theirLang: their,
      onLanguagesChanged: (m, t) => widget.prefs.setLanguages(m, t),
      ownerGender: () => genderFromString(widget.prefs.ownerGender),
      censorOutgoing: () => widget.prefs.censor.value,
    );
  }

  Future<void> _onFirstRunPicked(String code, String gender) async {
    // Owner picks their language + gender; the other side defaults to Thai.
    await widget.prefs.setLanguages(code, AppPrefs.defaultTheirLang);
    await widget.prefs.setNativeLang(code); // the stable home language
    await widget.prefs.setOwnerGender(gender);
    setState(() {
      _machine = _buildMachine(code, AppPrefs.defaultTheirLang);
    });
  }

  @override
  Widget build(BuildContext context) {
    final TurnMachine? machine = _machine;
    // Re-render the whole app when the home language changes in Settings — so
    // the UI language (and text direction) switches live, without a restart.
    return ValueListenableBuilder<String>(
      valueListenable: widget.prefs.uiLang,
      builder: (BuildContext context, String uiLangCode, ____) {
        assert(uiLangCode.isNotEmpty); // listened-to value drives the rebuild
        // The whole UI mirrors when the owner's language is right-to-left (Arabic…).
        final bool rtl =
            isRtlLang(widget.prefs.nativeLang ?? widget.prefs.myLang);
        // Appearance follows the Settings choice (System / Light / Dark); the Thai
        // letter style (looped/modern) also rebuilds the theme so it applies live.
        return ValueListenableBuilder<String>(
          valueListenable: widget.prefs.themeMode,
          builder: (BuildContext context, String mode, _) {
        return ValueListenableBuilder<String>(
          valueListenable: widget.prefs.thaiScript,
          builder: (BuildContext context, String script, __) {
        final String thaiFont = widget.prefs.thaiFontFamily;
        assert(script.isNotEmpty); // listened-to value drives the rebuild
        final bool sysDark = _brightness == Brightness.dark;
        final bool isDark =
            mode == 'dark' ? true : (mode == 'light' ? false : sysDark);
        final ThemeMode tm = mode == 'dark'
            ? ThemeMode.dark
            : (mode == 'light' ? ThemeMode.light : ThemeMode.system);
        // Flip the whole palette before the tree builds.
        T.dark = isDark;
        return MaterialApp(
          title: 'Taki·Taki',
          debugShowCheckedModeBanner: false,
          navigatorKey: _navKey,
          theme: takiTheme(thaiFont: thaiFont),
          darkTheme: takiTheme(dark: true, thaiFont: thaiFont),
          themeMode: tm,
          builder: (BuildContext context, Widget? child) => Directionality(
            textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
            child: child!,
          ),
          home: _showSplash
              ? SplashScreen(
                  onDone: () {
                    if (mounted) setState(() => _showSplash = false);
                  })
              : (machine == null
                  ? FirstRunScreen(onPicked: _onFirstRunPicked)
                  : HomeHubScreen(
                      machine: machine,
                      prefs: widget.prefs,
                      phrasebook: widget.phrasebook,
                    )),
        );
          },
        );
      },
    );
      },
    );
  }
}
