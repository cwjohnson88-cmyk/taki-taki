/// Stage 3 of the live pipeline: target text → speech.
///
/// Contract from take-turns spec §3. Stream audio chunks; begin playback on the
/// first chunk — time-to-first-audio (TTFA) is the perceived-latency lever.
///
/// v1 accepts a finished [text]. A `Stream<String>` overload (speak as MT
/// streams in) can be added later without breaking callers.
///
/// Returns a lifecycle stream, NOT raw audio: [SynthStarted] when audio begins
/// playing (TTFA), then [SynthCompleted]. On-device engines play the audio
/// themselves; a cloud adapter plays the chunks it receives — both emit the same
/// lifecycle. See pipeline_events.dart for the rationale.
library;

import 'pipeline_events.dart';

abstract interface class Synthesizer {
  /// Synthesize and play [text] in [targetLang] on the active output route.
  /// [voiceGender] ('male'/'female') requests a matching voice — the original
  /// speaker's gender, so the listener hears a man's or woman's voice as
  /// appropriate. Best-effort (depends on installed voices).
  /// [rate] scales speaking speed (1.0 = normal, <1.0 = slower) — used by
  /// Practice/Learn to play a phrase slowly for mimicking. Best-effort per engine.
  Stream<SynthEvent> speak(String text, LangCode targetLang,
      {String? voiceGender, double rate = 1.0});

  /// Stop playback immediately (barge-in / cancel). Idempotent.
  Future<void> stop();
}
