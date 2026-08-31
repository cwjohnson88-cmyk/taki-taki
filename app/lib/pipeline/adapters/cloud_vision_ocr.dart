/// Cloud OCR adapter — Google Cloud Vision TEXT_DETECTION (REST, API-key auth).
/// Reads scripts the on-device engine can't do real-time (Thai/Cyrillic/Arabic).
/// Paid-tier (a cloud cost); used by Live Camera translate for those languages.
/// Returns the same OcrBlock/OcrFrame shape as the on-device recognizer.
library;

import 'dart:convert';
import 'dart:ui' show Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'http_shared.dart';

import '../../languages.dart';
import 'live_text_recognizer.dart' show OcrBlock, OcrFrame;

class CloudVisionOcr {
  CloudVisionOcr(this._apiKey);
  final String Function() _apiKey;

  /// OCR a JPEG and return its text blocks + positions (in the JPEG's pixels).
  Future<OcrFrame> recognize(Uint8List jpeg, String langCode) async {
    final String key = _apiKey();
    if (key.isEmpty) return const OcrFrame(<OcrBlock>[], Size.zero);
    final bool auto = langCode == 'auto';
    final String body = jsonEncode(<String, dynamic>{
      'requests': <dynamic>[
        <String, dynamic>{
          'image': <String, String>{'content': base64Encode(jpeg)},
          'features': <dynamic>[
            <String, String>{'type': 'TEXT_DETECTION'}
          ],
          // No hint in auto-detect mode — let Vision identify the language.
          if (!auto)
            'imageContext': <String, dynamic>{
              'languageHints': <String>[languageFor(langCode).mtCode],
            },
        }
      ],
    });
    final http.Response resp = await sharedHttp
        .post(
          Uri.parse('https://vision.googleapis.com/v1/images:annotate?key=$key'),
          headers: const <String, String>{'Content-Type': 'application/json'},
          body: body,
        )
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) {
      // Truncated: a Google error body echoes the REQUEST, i.e. the image/text
      // we just sent. Enough to diagnose, not enough to leak content.
      debugPrint('[vision] ${resp.statusCode}: '
          '${resp.body.substring(0, resp.body.length.clamp(0, 200))}');
      return const OcrFrame(<OcrBlock>[], Size.zero);
    }
    final Map<String, dynamic> json =
        jsonDecode(resp.body) as Map<String, dynamic>;
    final List<dynamic>? responses = json['responses'] as List<dynamic>?;
    if (responses == null || responses.isEmpty) {
      return const OcrFrame(<OcrBlock>[], Size.zero);
    }
    final Map<String, dynamic>? fta =
        (responses.first as Map<String, dynamic>)['fullTextAnnotation']
            as Map<String, dynamic>?;
    if (fta == null) return const OcrFrame(<OcrBlock>[], Size.zero);
    final List<dynamic>? pages = fta['pages'] as List<dynamic>?;
    if (pages == null || pages.isEmpty) {
      return const OcrFrame(<OcrBlock>[], Size.zero);
    }
    final Map<String, dynamic> page = pages.first as Map<String, dynamic>;
    final double w = ((page['width'] ?? 0) as num).toDouble();
    final double h = ((page['height'] ?? 0) as num).toDouble();
    final String? detected = _topDetectedLanguage(page);
    // Emit one OcrBlock per LINE (tight box), so a translation can sit right on
    // top of the line it's translating.
    final List<OcrBlock> lines = <OcrBlock>[];
    for (final dynamic b in (page['blocks'] as List<dynamic>?) ?? const <dynamic>[]) {
      for (final dynamic p in ((b as Map<String, dynamic>)['paragraphs']
              as List<dynamic>?) ??
          const <dynamic>[]) {
        _emitLines(p as Map<String, dynamic>, lines);
      }
    }
    return OcrFrame(lines, Size(w, h), detectedLang: detected);
  }

  /// Walk a paragraph's words/symbols, splitting into lines at line breaks; each
  /// line becomes an OcrBlock with the union box of its words.
  void _emitLines(Map<String, dynamic> para, List<OcrBlock> out) {
    final StringBuffer sb = StringBuffer();
    double minX = 1e9, minY = 1e9, maxX = -1e9, maxY = -1e9;
    bool has = false;
    void flush() {
      final String t = sb.toString().trim();
      if (t.isNotEmpty && has) {
        out.add(OcrBlock(t, Rect.fromLTRB(minX, minY, maxX, maxY)));
      }
      sb.clear();
      minX = 1e9;
      minY = 1e9;
      maxX = -1e9;
      maxY = -1e9;
      has = false;
    }

    for (final dynamic wd
        in (para['words'] as List<dynamic>?) ?? const <dynamic>[]) {
      final Map<String, dynamic> word = wd as Map<String, dynamic>;
      final Rect? wb = _box(word['boundingBox'] as Map<String, dynamic>?);
      String brk = '';
      for (final dynamic s
          in (word['symbols'] as List<dynamic>?) ?? const <dynamic>[]) {
        final Map<String, dynamic> sym = s as Map<String, dynamic>;
        sb.write(sym['text'] ?? '');
        brk = (((sym['property'] as Map<String, dynamic>?)?['detectedBreak']
                as Map<String, dynamic>?)?['type'] ??
            '') as String;
      }
      if (wb != null) {
        has = true;
        if (wb.left < minX) minX = wb.left;
        if (wb.top < minY) minY = wb.top;
        if (wb.right > maxX) maxX = wb.right;
        if (wb.bottom > maxY) maxY = wb.bottom;
      }
      if (brk == 'LINE_BREAK' || brk == 'EOL_SURE_SPACE') {
        flush();
      } else {
        sb.write(' ');
      }
    }
    flush();
  }

  /// The most-confident language Vision detected for the page (auto-detect).
  String? _topDetectedLanguage(Map<String, dynamic> page) {
    final List<dynamic>? langs = (page['property']
        as Map<String, dynamic>?)?['detectedLanguages'] as List<dynamic>?;
    if (langs == null || langs.isEmpty) return null;
    String? best;
    double bestConf = -1;
    for (final dynamic l in langs) {
      final Map<String, dynamic> m = l as Map<String, dynamic>;
      final double c = ((m['confidence'] ?? 0) as num).toDouble();
      final String? code = m['languageCode'] as String?;
      if (code != null && code != 'und' && c > bestConf) {
        bestConf = c;
        best = code;
      }
    }
    return best;
  }

  Rect? _box(Map<String, dynamic>? bb) {
    final List<dynamic>? verts = bb?['vertices'] as List<dynamic>?;
    if (verts == null || verts.isEmpty) return null;
    double minX = 1e9, minY = 1e9, maxX = -1e9, maxY = -1e9;
    for (final dynamic v in verts) {
      final double x = ((v as Map<String, dynamic>)['x'] ?? 0).toDouble();
      final double y = (v['y'] ?? 0).toDouble();
      if (x < minX) minX = x;
      if (y < minY) minY = y;
      if (x > maxX) maxX = x;
      if (y > maxY) maxY = y;
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }
}
