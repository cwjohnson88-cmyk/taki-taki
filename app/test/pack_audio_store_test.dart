/// Guards on the on-demand audio pack store.
///
/// These are cheap invariants that protect against an expensive mistake: shipping a
/// build whose audio was stripped from the bundle but whose download host is
/// wrong, which would leave EVERY language silent with no obvious cause.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/pipeline/adapters/pack_audio_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('download host is either an unset placeholder or a real https URL', () {
    const String url = PackAudioStore.baseUrl;
    if (PackAudioStore.enabled) {
      // Configured: it must actually be fetchable. A typo'd scheme here ships
      // an app that can never load a single clip.
      expect(url, startsWith('https://'),
          reason: 'pack host must be https — plain http is blocked by the '
              'default network security config on Android 9+');
      expect(Uri.tryParse(url)?.host, isNotEmpty);
      expect(url, isNot(contains(' ')));
    } else {
      // Not configured yet: nothing may try to download.
      expect(url, contains('<account>'));
    }
  });

  test('bundled manifest, if present, is well formed', () async {
    String raw;
    try {
      raw = await rootBundle.loadString('assets/lang_packs/audio_manifest.json');
    } on FlutterError {
      return; // Not generated yet — build_audio_packs.py writes it.
    }
    final Map<String, dynamic> j = jsonDecode(raw) as Map<String, dynamic>;
    expect(j, isNotEmpty);
    for (final MapEntry<String, dynamic> e in j.entries) {
      final Map<String, dynamic> v = e.value as Map<String, dynamic>;
      // A zero-byte or missing size would render as "0.0 MB" in the download
      // prompt, which reads as "this is free" right before a 4 MB transfer.
      expect(v['bytes'], isA<int>(), reason: '${e.key} has no byte count');
      expect(v['bytes'] as int, greaterThan(0), reason: '${e.key} is empty');
      expect(v['clips'] as int, greaterThan(0), reason: '${e.key} has no clips');
    }
  });
}
