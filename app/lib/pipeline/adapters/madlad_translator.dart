/// DESKTOP offline MT adapter — MADLAD-400 via the local Taki MT engine.
///
/// ML Kit doesn't exist on Windows/Linux/macOS; instead the desktop runs a
/// small local engine process (desktop/mt_server/server.py: CTranslate2 +
/// MADLAD-400-3B int8, Apache-2.0) and this adapter talks to it on
/// localhost — nothing ever leaves the machine. Engine absent → translate
/// throws and callers fall back (HybridTranslator → the 'raw' peer protocol),
/// so the app degrades gracefully instead of breaking.
library;

import 'dart:async';
import 'dart:convert';

import '../../languages.dart';
import '../pipeline_events.dart';
import '../translator.dart';
import 'http_shared.dart';

class MadladTranslator implements Translator {
  MadladTranslator({this.port = 47820});

  final int port;

  /// Health result is cached briefly so every turn doesn't re-probe a dead
  /// engine (but a started-later engine is picked up within seconds).
  bool? _healthy;
  DateTime _checkedAt = DateTime.fromMillisecondsSinceEpoch(0);

  Future<bool> get available async {
    final DateTime now = DateTime.now();
    if (_healthy != null && now.difference(_checkedAt).inSeconds < 10) {
      return _healthy!;
    }
    _checkedAt = now;
    try {
      final resp = await sharedHttp
          .get(Uri.parse('http://127.0.0.1:$port/health'))
          .timeout(const Duration(milliseconds: 800));
      _healthy = resp.statusCode == 200;
    } catch (_) {
      _healthy = false;
    }
    return _healthy!;
  }

  @override
  Stream<MtEvent> translate(
      String text, LangCode sourceLang, LangCode targetLang) async* {
    if (!await available) {
      throw StateError('Taki MT engine not running on :$port');
    }
    // MADLAD auto-detects the source; only the target tag is needed.
    final String target = languageFor(targetLang).mtCode;
    final resp = await sharedHttp
        .post(Uri.parse('http://127.0.0.1:$port/translate'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({'q': text, 'target': target}))
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode != 200) {
      throw StateError('MT engine ${resp.statusCode}: ${resp.body}');
    }
    final String out =
        (jsonDecode(utf8.decode(resp.bodyBytes)) as Map)['text'] as String;
    yield MtFinal(out);
  }
}
