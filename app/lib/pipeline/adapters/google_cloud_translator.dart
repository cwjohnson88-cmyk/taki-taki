/// ONLINE MT adapter — Google Cloud Translation (v2 REST, API-key auth).
///
/// High-quality translation (notably much better Thai than on-device ML Kit),
/// used when online + a key is configured. The API key is supplied by [_apiKey]
/// (stored on-device in prefs, never committed). All Google specifics stay in
/// this file. Throws on missing key / network / API error so the hybrid wrapper
/// can fall back to offline ML Kit.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'http_shared.dart';

import '../../languages.dart';
import '../pipeline_events.dart';
import '../translator.dart';

class GoogleCloudTranslator implements Translator {
  GoogleCloudTranslator(this._apiKey);

  /// Returns the current Google API key ('' if not set).
  final String Function() _apiKey;

  static const String _endpoint =
      'https://translation.googleapis.com/language/translate/v2';

  @override
  Stream<MtEvent> translate(
      String text, LangCode sourceLang, LangCode targetLang) async* {
    final String key = _apiKey();
    if (key.isEmpty) {
      throw StateError('Google API key not set');
    }
    final http.Response resp = await sharedHttp
        .post(Uri.parse('$_endpoint?key=$key'), body: {
          'q': text,
          'source': _googleCode(sourceLang),
          'target': _googleCode(targetLang),
          'format': 'text',
        })
        .timeout(const Duration(seconds: 8));

    if (resp.statusCode != 200) {
      throw http.ClientException(
          'Google Translate ${resp.statusCode}: ${resp.body}');
    }
    final Map<String, dynamic> body =
        jsonDecode(resp.body) as Map<String, dynamic>;
    final List<dynamic> translations =
        (body['data'] as Map<String, dynamic>)['translations'] as List<dynamic>;
    final String out =
        (translations.first as Map<String, dynamic>)['translatedText'] as String;
    yield MtFinal(_unescape(out));
  }

  /// Translate with Google AUTO-DETECTING the source language (for pasted/shared
  /// messages whose language you don't know). Returns the translation plus the
  /// detected source as a Google code (e.g. 'es', 'ru', 'zh-CN').
  Future<({String text, String detectedSource})> translateAuto(
      String text, LangCode targetLang) async {
    final String key = _apiKey();
    if (key.isEmpty) throw StateError('Google API key not set');
    final http.Response resp = await sharedHttp
        .post(Uri.parse('$_endpoint?key=$key'), body: {
          'q': text,
          'target': _googleCode(targetLang),
          'format': 'text',
        })
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) {
      throw http.ClientException(
          'Google Translate ${resp.statusCode}: ${resp.body}');
    }
    final Map<String, dynamic> body =
        jsonDecode(resp.body) as Map<String, dynamic>;
    final Map<String, dynamic> first =
        ((body['data'] as Map<String, dynamic>)['translations']
            as List<dynamic>)
            .first as Map<String, dynamic>;
    return (
      text: _unescape(first['translatedText'] as String),
      detectedSource: (first['detectedSourceLanguage'] as String?) ?? '',
    );
  }

  /// Map our LangCode to a Google language code (Google wants zh-CN for Chinese;
  /// regional Spanish maps to the base 'es').
  String _googleCode(LangCode code) {
    final String mt = languageFor(code).mtCode;
    return mt == 'zh' ? 'zh-CN' : mt;
  }

  String _unescape(String s) => s
      .replaceAll('&#39;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');
}
