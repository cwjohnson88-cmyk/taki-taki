/// Stage 1 of the live pipeline: speech → text.
///
/// Contract: the recognizer OWNS its audio source (the platform recognizer drives
/// the OS mic; a cloud adapter would capture internally and stream to its API; a
/// Whisper adapter buffers mic PCM then transcribes). Callers don't thread audio
/// through — they just start/finish a turn and consume the text stream.
///
/// Streaming is mandatory for the live path: emit partial hypotheses as speech
/// arrives, then a final. (Engines without partials, e.g. Whisper, emit only the
/// final.) The stream closes after the final.
///
/// This interface is vendor-neutral; swapping an engine touches only its adapter.
library;

import 'pipeline_events.dart';

abstract interface class SpeechRecognizer {
  /// Begin listening for [sourceLang]. Emits [AsrPartial]s (if supported), then
  /// one [AsrFinal]; the stream closes after the final.
  Stream<AsrEvent> start(LangCode sourceLang);

  /// The user signalled end-of-turn (tap "stop"). Finalize the in-flight
  /// recognition — the [AsrFinal] follows on the stream. Idempotent.
  Future<void> finish();

  /// Abort the in-flight recognition (barge-in / cancel / error). Idempotent.
  Future<void> cancel();
}
