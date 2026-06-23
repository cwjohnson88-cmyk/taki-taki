/// ONLINE TTS adapter — STUB. No vendor wired yet.
///
/// Candidate vendors (take-turns spec §3, tier spec §2) — UNVALIDATED defaults:
///   - Cartesia Sonic
///   - ElevenLabs Flash
///
/// GUARDRAIL: no vendor SDK / voice id / model string outside this file. ASK
/// before selecting (CLAUDE.md). Voice-character preservation (cloning) is
/// biometric data → consent flow, deferred to v2; do NOT add it here.
library;

import '../pipeline_events.dart';
import '../synthesizer.dart';

class OnlineSynthesizer implements Synthesizer {
  @override
  Stream<SynthEvent> speak(String text, LangCode targetLang,
      {String? voiceGender, double rate = 1.0}) {
    // TODO(vendor): stream synthesis from the chosen TTS vendor, feed chunks to
    // an audio player as they arrive (do not buffer the whole utterance), and
    // emit SynthStarted on the first chunk / SynthCompleted at the end. TTFA.
    throw UnimplementedError('OnlineSynthesizer: vendor not selected yet.');
  }

  @override
  Future<void> stop() async {
    // TODO(vendor): cancel the in-flight synthesis stream.
    throw UnimplementedError('OnlineSynthesizer: vendor not selected yet.');
  }
}
