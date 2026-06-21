import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/audio/audio_route.dart';

void main() {
  group('AudioRoute half-duplex invariant', () {
    test('starts with no lane live', () {
      expect(AudioRoute().activeLane, AudioLane.none);
    });

    test('capture cannot open while playback is live', () async {
      final route = AudioRoute();
      await route.acquirePlayback();
      expect(() => route.acquireCapture(), throwsA(isA<HalfDuplexViolation>()));
    });

    test('playback cannot open while capture is live', () async {
      final route = AudioRoute();
      await route.acquireCapture();
      expect(() => route.acquirePlayback(), throwsA(isA<HalfDuplexViolation>()));
    });

    test('release returns to none and allows the other lane', () async {
      final route = AudioRoute();
      await route.acquireCapture();
      await route.release();
      expect(route.activeLane, AudioLane.none);
      await route.acquirePlayback();
      expect(route.activeLane, AudioLane.playback);
    });
  });
}
