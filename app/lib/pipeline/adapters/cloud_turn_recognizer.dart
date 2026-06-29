/// Adapts the cloud streaming recognizer (Google Cloud STT — the same engine
/// Listen/Interpreter/Phone Link use) to the take-turns [SpeechRecognizer]
/// interface, so Quick Chat recognizes EVERY language server-side instead of
/// relying on whatever the phone has installed.
///
/// Turn-ending: Google's endpoint (the first `isFinal`) ends the turn — the same
/// feel as the device recognizer's silence auto-end. A manual stop ([finish])
/// flushes the latest partial as the final.
library;

import 'dart:async';

import '../pipeline_events.dart';
import '../speech_recognizer.dart';
import 'streaming_mic_recognizer.dart';

class CloudTurnRecognizer implements SpeechRecognizer {
  CloudTurnRecognizer(this._apiKey, {this.profanityFilter = true});

  final String Function() _apiKey;
  final bool profanityFilter;

  StreamingMicRecognizer? _mic;
  StreamController<AsrEvent>? _out;
  StreamSubscription<SttPhrase>? _sub;
  String _last = '';

  @override
  Stream<AsrEvent> start(LangCode sourceLang) {
    final StreamController<AsrEvent> out = StreamController<AsrEvent>();
    _out = out;
    _last = '';
    final StreamingMicRecognizer mic =
        StreamingMicRecognizer(_apiKey, profanityFilter: profanityFilter);
    _mic = mic;
    _sub = mic.start(sourceLang).listen(
      (SttPhrase p) {
        if (out.isClosed) return;
        // Ignore a premature EMPTY endpoint (silence before you start talking) —
        // keep listening so you have time to think before speaking.
        if (p.isFinal && p.text.trim().isEmpty) return;
        _last = p.text;
        if (p.isFinal) {
          out.add(AsrFinal(p.text));
          out.close();
          unawaited(_teardown());
        } else {
          out.add(AsrPartial(p.text));
        }
      },
      onError: (Object e) {
        if (!out.isClosed) out.addError(e); // hybrid wrapper may fall back
      },
    );
    return out.stream;
  }

  @override
  Future<void> finish() async {
    final StreamController<AsrEvent>? out = _out;
    if (out != null && !out.isClosed) {
      out.add(AsrFinal(_last));
      await out.close();
    }
    await _teardown();
  }

  @override
  Future<void> cancel() async {
    final StreamController<AsrEvent>? out = _out;
    if (out != null && !out.isClosed) await out.close();
    await _teardown();
  }

  Future<void> _teardown() async {
    await _sub?.cancel();
    _sub = null;
    await _mic?.stop();
    _mic = null;
    _out = null;
  }
}
