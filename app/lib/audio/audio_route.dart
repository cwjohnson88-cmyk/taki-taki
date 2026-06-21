/// AudioRoute — owns mic + speaker acquisition and ENFORCES the half-duplex
/// invariant: exactly one audio route (lane) is live at a time.
///
/// Take-turns spec §4: "Implement a single AudioRoute controller that owns
/// mic/speaker acquisition and guarantees only one direction is live." There is
/// deliberately no path that opens mic + output simultaneously — that is later
/// LE-Audio work, not the take-turns core.
///
/// This is a skeleton: the lane-arbitration logic is real (it is the invariant we
/// are protecting), but the actual platform mic/speaker acquisition is a TODO.
library;

import 'package:flutter/foundation.dart';

/// Which single audio lane is currently live. Never two at once.
enum AudioLane { none, capture, playback }

/// Thrown when something tries to violate the half-duplex invariant.
class HalfDuplexViolation implements Exception {
  HalfDuplexViolation(this.attempted, this.active);
  final AudioLane attempted;
  final AudioLane active;
  @override
  String toString() =>
      'HalfDuplexViolation: tried to open $attempted while $active is live.';
}

class AudioRoute {
  AudioLane _lane = AudioLane.none;
  AudioLane get activeLane => _lane;

  /// Acquire the mic for capture. Throws if any lane is already live.
  Future<void> acquireCapture() async {
    _assertFree(AudioLane.capture);
    _lane = AudioLane.capture;
    // TODO(platform): enter communication-audio mode, route to earbud mic if the
    // active output device is Bluetooth earbuds (HFP); open the mic stream.
  }

  /// Acquire the output route for playback. Throws if any lane is already live.
  Future<void> acquirePlayback() async {
    _assertFree(AudioLane.playback);
    _lane = AudioLane.playback;
    // TODO(platform): route TTS audio to the active output device (phone speaker
    // or paired earbuds) and prepare playback.
  }

  /// Release whatever lane is live and return to [AudioLane.none]. Idempotent.
  Future<void> release() async {
    if (_lane == AudioLane.none) return;
    // TODO(platform): tear down the mic/playback resource for the current lane.
    _lane = AudioLane.none;
  }

  void _assertFree(AudioLane attempted) {
    if (_lane != AudioLane.none) {
      throw HalfDuplexViolation(attempted, _lane);
    }
  }

  @visibleForTesting
  AudioLane debugLane() => _lane;
}
