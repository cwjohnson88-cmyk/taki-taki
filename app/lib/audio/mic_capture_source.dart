/// AudioCaptureSource — produces the mic PCM stream that feeds ASR.
///
/// Kept behind an interface so the recorder is swappable and the TurnMachine /
/// AudioRoute stay hardware-agnostic (and unit-testable with a fake). The default
/// impl uses the `record` package, configured for 16 kHz mono PCM16 — exactly
/// what on-device Whisper expects, so no resampling is needed downstream.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:record/record.dart';

import '../pipeline/pipeline_events.dart';

/// Thrown when the OS denied (or hasn't granted) microphone access.
class MicPermissionDenied implements Exception {
  @override
  String toString() => 'MicPermissionDenied: microphone access not granted.';
}

abstract interface class AudioCaptureSource {
  /// Whether mic permission is currently granted (may prompt on first call).
  Future<bool> hasPermission();

  /// Begin capturing. Emits [AudioChunk]s of 16 kHz mono PCM16 until [stop].
  /// Throws [MicPermissionDenied] if access is not granted.
  Future<Stream<AudioChunk>> start();

  /// Stop capturing and close the stream. Idempotent.
  Future<void> stop();

  /// Release the recorder. Idempotent.
  Future<void> dispose();
}

/// Default capture source backed by the `record` package.
///
/// IMPORTANT: `record`'s startStream returns a *broadcast* stream and only emits
/// while it has a listener, and its internal close is tied to a `stop()` that we
/// must not gate on `isRecording()` (MIUI flips that flag on its own). So we own
/// a single-subscription controller, forward bytes into it the moment capture
/// starts (no dropped prefix), and ALWAYS close it on stop() — guaranteeing the
/// recognizer's `await for` terminates so transcription can run.
class RecordMicCapture implements AudioCaptureSource {
  final AudioRecorder _recorder = AudioRecorder();

  StreamController<AudioChunk>? _out;
  StreamSubscription<Uint8List>? _forward;

  /// The PCM format the take-turns core captures in. Single source of truth so
  /// the WAV writer in the Whisper adapter stays in sync (see offline ASR).
  static const int sampleRate = 16000;
  static const int numChannels = 1;

  @override
  Future<bool> hasPermission() => _recorder.hasPermission();

  @override
  Future<Stream<AudioChunk>> start() async {
    if (!await _recorder.hasPermission()) {
      throw MicPermissionDenied();
    }
    // Clean up any prior session defensively.
    await _closeSession();

    final Stream<Uint8List> pcm = await _recorder.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: sampleRate,
        numChannels: numChannels,
      ),
    );

    final StreamController<AudioChunk> out = StreamController<AudioChunk>();
    _out = out;
    int bytes = 0;
    _forward = pcm.listen(
      (data) {
        bytes += data.length;
        if (!out.isClosed) out.add(AudioChunk(data));
      },
      onError: (Object e, StackTrace s) {
        if (!out.isClosed) out.addError(e, s);
      },
      cancelOnError: false,
    );
    out.onCancel = () => debugPrint('[mic] consumer cancelled after $bytes bytes');
    return out.stream;
  }

  @override
  Future<void> stop() async {
    // Unconditionally stop the recorder — do NOT gate on isRecording().
    try {
      await _recorder.stop();
    } catch (e) {
      debugPrint('[mic] recorder.stop() threw (ignored): $e');
    }
    await _closeSession();
  }

  @override
  Future<void> dispose() async {
    await _closeSession();
    await _recorder.dispose();
  }

  /// Cancel the forward subscription and close our controller so any active
  /// `await for` over the mic stream completes.
  Future<void> _closeSession() async {
    await _forward?.cancel();
    _forward = null;
    final StreamController<AudioChunk>? out = _out;
    _out = null;
    if (out != null && !out.isClosed) {
      await out.close();
    }
  }
}
