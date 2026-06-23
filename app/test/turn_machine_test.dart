import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/audio/audio_route.dart';
import 'package:translation_app/pipeline/pipeline_events.dart';
import 'package:translation_app/pipeline/speech_recognizer.dart';
import 'package:translation_app/pipeline/synthesizer.dart';
import 'package:translation_app/pipeline/translator.dart';
import 'package:translation_app/turn/turn_machine.dart';
import 'package:translation_app/turn/turn_state.dart';

/// Recognizer stub: owns its (fake) capture and emits the final when finish()
/// is called — mirroring the platform recognizer being told the turn ended.
class FakeRecognizer implements SpeechRecognizer {
  FakeRecognizer(this.result);
  final String result;
  StreamController<AsrEvent>? _out;

  @override
  Stream<AsrEvent> start(LangCode sourceLang) {
    final out = StreamController<AsrEvent>();
    _out = out;
    return out.stream;
  }

  @override
  Future<void> finish() async {
    final out = _out;
    if (out != null && !out.isClosed) {
      out.add(AsrFinal(result));
      await out.close();
    }
  }

  @override
  Future<void> cancel() async {
    final out = _out;
    _out = null;
    if (out != null && !out.isClosed) await out.close();
  }
}

class FakeTranslator implements Translator {
  @override
  Stream<MtEvent> translate(String text, LangCode s, LangCode t) async* {
    yield MtFinal('[$t]$text');
  }
}

class FakeSynth implements Synthesizer {
  bool stopped = false;
  @override
  Stream<SynthEvent> speak(String text, LangCode t,
      {String? voiceGender, double rate = 1.0}) async* {
    yield const SynthStarted();
    yield const SynthCompleted();
  }
  @override
  Future<void> stop() async => stopped = true;
}

Future<void> _pumpUntil(bool Function() cond) async {
  final sw = Stopwatch()..start();
  while (!cond()) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    if (sw.elapsed > const Duration(seconds: 5)) {
      throw StateError('condition not met within timeout');
    }
  }
}

void main() {
  TurnMachine build({String heard = 'hello'}) => TurnMachine(
        FakeRecognizer(heard),
        FakeTranslator(),
        FakeSynth(),
        AudioRoute(),
        myLang: 'en',
        theirLang: 'es',
      );

  test('full turn: idle -> capturing -> translating -> speaking -> idle', () async {
    final m = build();
    expect(m.state, TurnState.idle);

    await m.startTurn(TurnDirection.mineToTheirs);
    expect(m.state, TurnState.capturing);
    expect(m.isRecording, isTrue);

    await m.endTurn();
    expect(m.isRecording, isFalse); // indicator clears immediately

    await _pumpUntil(() => m.state == TurnState.idle && m.targetText.isNotEmpty);
    expect(m.sourceText, 'hello');
    expect(m.targetText, '[es]hello');
  });

  test('empty recognition fails gracefully back to idle', () async {
    final m = build(heard: '   ');
    await m.startTurn(TurnDirection.mineToTheirs);
    await m.endTurn();
    await _pumpUntil(() => m.errorMessage != null);
    expect(m.state, TurnState.idle);
    expect(m.targetText, isEmpty);
  });

  test('language swap only allowed at idle', () async {
    final m = build();
    m.swapLanguages();
    expect(m.myLang, 'es');
    expect(m.theirLang, 'en');

    await m.startTurn(TurnDirection.mineToTheirs);
    m.swapLanguages(); // ignored mid-turn
    expect(m.myLang, 'es');
  });

  test('setMyLang to the other side swaps to keep the pair distinct', () async {
    final m = build(); // en / es
    await m.setMyLang('es');
    expect(m.myLang, 'es');
    expect(m.theirLang, 'en');
  });

  test('setTheirLang to a new language updates and stays distinct', () async {
    final m = build(); // en / es
    await m.setTheirLang('fr');
    expect(m.theirLang, 'fr');
    expect(m.myLang, 'en');
  });
}
