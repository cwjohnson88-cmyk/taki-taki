/// Regression tests for the offline-MT gap that crashed the app.
///
/// Three shipped languages (Khmer, Punjabi, Cantonese) have no ML Kit on-device
/// model. Typing into Quick Chat while offline used to throw an ArgumentError
/// out of a fire-and-forget debounce callback — an UNHANDLED async error on
/// every keystroke, with nothing shown to the user.
///
/// These lock in the two halves of the fix: the capability check that lets the
/// UI know up front, and previewTranslate degrading instead of throwing.
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/audio/audio_route.dart';
import 'package:translation_app/pipeline/adapters/offline_translator.dart';
import 'package:translation_app/pipeline/pipeline_events.dart';
import 'package:translation_app/pipeline/speech_recognizer.dart';
import 'package:translation_app/pipeline/synthesizer.dart';
import 'package:translation_app/pipeline/translator.dart';
import 'package:translation_app/turn/turn_machine.dart';

/// Stands in for the offline translator on a language ML Kit can't serve.
class ThrowingTranslator implements Translator {
  @override
  Stream<MtEvent> translate(String text, LangCode from, LangCode to) async* {
    throw const OfflineMtUnsupported('pa');
  }
}

class SilentRecognizer implements SpeechRecognizer {
  @override
  Stream<AsrEvent> start(LangCode sourceLang) => const Stream<AsrEvent>.empty();
  @override
  Future<void> finish() async {}
  @override
  Future<void> cancel() async {}
}

class SilentSynth implements Synthesizer {
  @override
  Stream<SynthEvent> speak(String text, LangCode targetLang,
      {String? voiceGender, double rate = 1.0}) async* {
    yield const SynthStarted();
    yield const SynthCompleted();
  }

  @override
  Future<void> stop() async {}
}

void main() {
  group('OfflineTranslator.hasOnDeviceModel', () {
    // Asserted against the raw ML Kit mapping, NOT supportsOffline: the test
    // host is a desktop, where supportsOffline is unconditionally true (MADLAD).
    test('is false for the languages ML Kit has no model for', () {
      // If ML Kit ever ships these, flip them — but the app must not assume it.
      expect(OfflineTranslator.hasOnDeviceModel('km'), isFalse,
          reason: 'Khmer has no ML Kit model');
      expect(OfflineTranslator.hasOnDeviceModel('pa'), isFalse,
          reason: 'Punjabi has no ML Kit model');
      expect(OfflineTranslator.hasOnDeviceModel('yue'), isFalse,
          reason: 'Cantonese has no ML Kit model');
    });

    test('is true for languages that do have a model', () {
      // Includes the other two languages added in the 2026-07 expansion, and a
      // regional variant that must resolve through its shared mtCode.
      for (final String code in <String>['en', 'th', 'ro', 'ta', 'es-MX']) {
        expect(OfflineTranslator.hasOnDeviceModel(code), isTrue,
            reason: '$code should translate offline');
      }
    });
  });

  test('previewTranslate degrades to empty instead of throwing', () async {
    final TurnMachine m = TurnMachine(
      SilentRecognizer(),
      ThrowingTranslator(),
      SilentSynth(),
      AudioRoute(),
      myLang: 'en',
      theirLang: 'pa',
    );

    // The real caller is a keystroke debounce with no error handling, so a throw
    // here escapes into the zone. It must resolve, not reject.
    await expectLater(m.previewTranslate('hello', 'en', 'pa'), completion(''));
  });
}
