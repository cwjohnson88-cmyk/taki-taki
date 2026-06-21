/// Entry point — wires the take-turns core with the ON-DEVICE (free) pipeline.
///
/// Composition root: the ONLY place concrete adapters are chosen. The online
/// (cloud) adapters drop in here behind the same interfaces with no downstream
/// changes; the connectivity auto-switch later selects per turn (tier spec §2).
library;

import 'package:flutter/material.dart';

import 'audio/audio_route.dart';
import 'pipeline/adapters/offline_synthesizer.dart';
import 'pipeline/adapters/offline_translator.dart';
import 'pipeline/adapters/platform_speech_recognizer.dart';
import 'turn/turn_machine.dart';
import 'ui/take_turns_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  final TurnMachine machine = TurnMachine(
    PlatformSpeechRecognizer(), // device speech recognizer (free, real-time)
    OfflineTranslator(), // on-device ML Kit
    OfflineSynthesizer(), // platform TTS
    AudioRoute(),
    // Session default pair — placeholder; the real default comes from the target
    // market / Free included pair (tier spec §8 open knob).
    myLang: 'en',
    theirLang: 'es',
  );

  runApp(TranslationApp(machine: machine));
}

class TranslationApp extends StatelessWidget {
  const TranslationApp({super.key, required this.machine});
  final TurnMachine machine;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Translation App',
      theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.indigo),
      home: TakeTurnsScreen(machine: machine),
    );
  }
}
