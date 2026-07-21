// Integration proof for Desktop Phase 2a: the SAME OfflineTranslator the app
// composes with must, on desktop, produce real target-language text via the
// local MADLAD engine (desktop/mt_server must be running on :47820).
//
// This is the end-to-end link that GUI automation couldn't show (Flutter's
// Windows text field ignores synthetic input): app translator code → MADLAD.
//
// Skips cleanly if the engine isn't up, so CI without the engine stays green.
@TestOn('windows')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/pipeline/adapters/offline_translator.dart';
import 'package:translation_app/pipeline/pipeline_events.dart';

bool _hasThai(String s) => s.runes.any((int r) => r >= 0x0E00 && r <= 0x0E7F);

Future<String> _translate(
    OfflineTranslator t, String text, String from, String to) async {
  String out = '';
  await for (final MtEvent e in t.translate(text, from, to)) {
    if (e is MtFinal) out = e.text;
  }
  return out;
}

Future<bool> _engineUp() async {
  try {
    final HttpClient c = HttpClient();
    final HttpClientRequest r =
        await c.getUrl(Uri.parse('http://127.0.0.1:47820/health'));
    final HttpClientResponse resp = await r.close();
    c.close();
    return resp.statusCode == 200;
  } catch (_) {
    return false;
  }
}

void main() {
  test('desktop OfflineTranslator produces Thai via the local MADLAD engine',
      () async {
    if (!await _engineUp()) {
      markTestSkipped('MADLAD engine not running on :47820');
      return;
    }
    final OfflineTranslator t = OfflineTranslator();

    // The clerk types English; the customer is a Thai speaker.
    final String th = await _translate(
        t, 'Your total is two hundred baht.', 'en', 'th');
    // ignore: avoid_print
    print('EN->TH: $th');
    expect(_hasThai(th), isTrue,
        reason: 'expected Thai script, got: $th');

    // And the reverse (customer Thai → clerk English) is real English.
    final String en = await _translate(t, 'ขอบคุณมากครับ', 'th', 'en');
    // ignore: avoid_print
    print('TH->EN: $en');
    expect(en.toLowerCase(), contains('thank'),
        reason: 'expected an English thanks, got: $en');
  }, timeout: const Timeout(Duration(seconds: 60)));
}
