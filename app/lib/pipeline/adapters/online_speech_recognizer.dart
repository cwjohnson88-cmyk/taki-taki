/// ONLINE ASR adapter — STUB. No vendor wired yet.
///
/// Candidate vendors (take-turns spec §3, tier spec §2) — all UNVALIDATED defaults,
/// to be chosen on multilingual WER for our target pairs, NOT English WER:
///   - ElevenLabs Scribe v2 Realtime
///   - AssemblyAI Universal-3
///   - Deepgram Nova-3
///
/// When wired, this adapter captures audio internally (e.g. via the `record`
/// package / AudioCaptureSource) and streams it to the chosen vendor, mapping
/// vendor partial/final messages to AsrPartial/AsrFinal. GUARDRAIL: do not add
/// the vendor SDK or any model string / endpoint until the vendor is chosen
/// (ASK FIRST — CLAUDE.md). Every vendor-specific type stays in THIS file.
library;

import '../pipeline_events.dart';
import '../speech_recognizer.dart';

class OnlineSpeechRecognizer implements SpeechRecognizer {
  @override
  Stream<AsrEvent> start(LangCode sourceLang) {
    // TODO(vendor): open mic capture + a streaming session to the chosen vendor;
    // emit AsrPartial within ~300ms, then AsrFinal.
    throw UnimplementedError('OnlineSpeechRecognizer: vendor not selected yet.');
  }

  @override
  Future<void> finish() async {
    // TODO(vendor): stop capture, flush, await final.
    throw UnimplementedError('OnlineSpeechRecognizer: vendor not selected yet.');
  }

  @override
  Future<void> cancel() async {
    // TODO(vendor): close the streaming session / abort the request.
    throw UnimplementedError('OnlineSpeechRecognizer: vendor not selected yet.');
  }
}
