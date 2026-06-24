/// Shared value types that flow across the pipeline stages.
///
/// These are intentionally vendor-neutral. No vendor SDK type may appear here or
/// anywhere outside an adapter (see CLAUDE.md guardrails, tier spec §1 principle 2).
library;

import 'dart:typed_data';

/// BCP-47-ish language code (e.g. "en", "es-MX"). Kept as a typedef for now;
/// promote to a value type later if validation is needed.
typedef LangCode = String;

// ---------------------------------------------------------------------------
// ASR (SpeechRecognizer) events — partial hypotheses, then a final.
// ---------------------------------------------------------------------------

/// One recognition event emitted by a [SpeechRecognizer] stream.
sealed class AsrEvent {
  const AsrEvent();
}

/// Live partial hypothesis — updates rapidly as audio arrives. Target: first
/// partial within ~300ms (take-turns spec §3).
final class AsrPartial extends AsrEvent {
  const AsrPartial(this.text);
  final String text;
}

/// Stable final transcript for the turn. v1 MT runs on this.
final class AsrFinal extends AsrEvent {
  const AsrFinal(this.text);
  final String text;
}

// ---------------------------------------------------------------------------
// MT (Translator) events — streaming-ready even though v1 translates on Final.
// ---------------------------------------------------------------------------

/// One translation event emitted by a [Translator] stream.
sealed class MtEvent {
  const MtEvent();
}

/// Partial translation (used once prefix-translation lands in v1.1).
final class MtPartial extends MtEvent {
  const MtPartial(this.text);
  final String text;
}

/// Final translated text for the turn.
final class MtFinal extends MtEvent {
  const MtFinal(this.text);
  final String text;
}

// ---------------------------------------------------------------------------
// Mic audio (SpeechRecognizer input).
// ---------------------------------------------------------------------------

/// A chunk of raw captured microphone audio (PCM) flowing into ASR.
/// The take-turns core captures 16 kHz mono PCM16 (what on-device Whisper wants).
final class AudioChunk {
  const AudioChunk(this.bytes, {this.isLast = false});
  final Uint8List bytes;
  final bool isLast;
}

// ---------------------------------------------------------------------------
// TTS (Synthesizer) lifecycle events.
//
// Why lifecycle events, not raw audio chunks: on-device engines (flutter_tts)
// PLAY the audio themselves and never expose PCM, while cloud TTS hands back
// chunks we play ourselves. Both share the same lifecycle — first-audio, then
// done — so the interface models that. SynthStarted is the TTFA signal the live
// loop cares about (take-turns spec §3); whoever produces the audio plays it.
// ---------------------------------------------------------------------------

/// One synthesis/playback lifecycle event emitted by a [Synthesizer] stream.
sealed class SynthEvent {
  const SynthEvent();
}

/// Audio has begun playing on the output route (the TTFA moment).
final class SynthStarted extends SynthEvent {
  const SynthStarted();
}

/// Playback position update (for karaoke-style syllable highlighting). Only the
/// cloud TTS — which plays the audio itself — emits these; on-device engines
/// don't, so consumers must tolerate their absence (estimate instead).
final class SynthProgress extends SynthEvent {
  const SynthProgress(this.position, this.duration);
  final Duration position;
  final Duration duration;
}

/// Playback finished normally.
final class SynthCompleted extends SynthEvent {
  const SynthCompleted();
}
