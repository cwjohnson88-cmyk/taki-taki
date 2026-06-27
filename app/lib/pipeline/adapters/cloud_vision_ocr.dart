/// Cloud OCR adapter — Google Cloud Vision TEXT_DETECTION (REST, API-key auth).
/// Reads scripts the on-device engine can't do real-time (Thai/Cyrillic/Arabic).
/// Paid-tier (a cloud cost); used by Live Camera translate for those languages.
/// Returns the same OcrBlock/OcrFrame shape as the on-device recognizer.
library;

import 'dart:convert';
import 'dart:ui' show Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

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
    final http.Response resp = await http
        .post(
          Uri.parse('https://vision.googleapis.com/v1/images:annotate?key=$key'),
          headers: const <String, String>{'Content-Type': 'application/json'},
          body: body,
        )
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) {
      debugPrint('[vision] ${resp.statusCode}: ${resp.body}');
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
    final List<OcrBlock> blocks = <OcrBlock>[];
    for (final dynamic b in (page['blocks'] as List<dynamic>?) ?? const <dynamic>[]) {
      final Map<String, dynamic> blk = b as Map<String, dynamic>;
      final String text = _blockText(blk).trim();
      final Rect? box = _box(blk['boundingBox'] as Map<String, dynamic>?);
      final double conf = ((blk['confidence'] ?? 1.0) as num).toDouble();
      if (text.isNotEmpty && box != null) {
        blocks.add(OcrBlock(text, box, confidence: conf));
      }
    }
    return OcrFrame(blocks, Size(w, h), detectedLang: detected);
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

  String _blockText(Map<String, dynamic> blk) {
    final StringBuffer sb = StringBuffer();
    for (final dynamic p
        in (blk['paragraphs'] as List<dynamic>?) ?? const <dynamic>[]) {
      for (final dynamic wd
          in ((p as Map<String, dynamic>)['words'] as List<dynamic>?) ??
              const <dynamic>[]) {
        for (final dynamic s
            in ((wd as Map<String, dynamic>)['symbols'] as List<dynamic>?) ??
                const <dynamic>[]) {
          sb.write((s as Map<String, dynamic>)['text'] ?? '');
          final dynamic br =
              ((s['property'] as Map<String, dynamic>?)?['detectedBreak']
                  as Map<String, dynamic>?)?['type'];
          if (br == 'SPACE' || br == 'EOL_SURE_SPACE' || br == 'LINE_BREAK') {
            sb.write(' ');
          }
        }
      }
    }
    return sb.toString();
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
