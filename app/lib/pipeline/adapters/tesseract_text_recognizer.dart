/// OCR adapter — Tesseract on-device, for scripts ML Kit can't read (Thai today;
/// Cyrillic/Arabic possible once their traineddata is bundled).
///
/// Free, offline. Reads `<lang>.traineddata` from assets/tessdata (see
/// assets/tessdata_config.json + pubspec assets). Backed by a VENDORED, patched
/// copy of flutter_tesseract_ocr (third_party/) because the pub release's Android
/// build is incompatible with current Flutter/AGP. All Tesseract specifics stay
/// in this file.
///
/// To cut gibberish, we read HOCR (which carries per-word confidence) and keep
/// only words at/above [minConfidence] — low-confidence noise (icons, blur,
/// transliteration lines) gets dropped.
library;

import 'package:flutter_tesseract_ocr/flutter_tesseract_ocr.dart';

import '../../languages.dart';
import '../image_text_recognizer.dart';

class TesseractTextRecognizer implements ImageTextRecognizer {
  TesseractTextRecognizer({this.minConfidence = 55});

  /// Drop recognized words scoring below this (0–100).
  final int minConfidence;

  @override
  Future<String> recognize(String imagePath, String languageCode) async {
    final String? lang = _tessLang(languageFor(languageCode).ocrScript);
    if (lang == null) {
      throw UnsupportedError('No bundled Tesseract data for "$languageCode".');
    }
    final String hocr = await FlutterTesseractOcr.extractHocr(
      imagePath,
      language: lang,
      args: {
        'preserve_interword_spaces': '1',
      },
    );
    return cleanHocr(hocr, minConfidence: minConfidence);
  }

  /// Tesseract language codes for the non-ML-Kit scripts. Only return a code we
  /// actually bundle (see kBundledTesseractScripts).
  String? _tessLang(OcrScript s) => switch (s) {
        OcrScript.thai => 'tha',
        OcrScript.cyrillic => 'rus',
        OcrScript.arabic => 'ara',
        _ => null,
      };

  @override
  Future<void> close() async {}
}

/// Parse Tesseract HOCR, keeping only words scoring at/above [minConfidence],
/// regrouped into lines. Low-confidence noise (icons, blur, stray marks) drops
/// out. Top-level for testability.
String cleanHocr(String hocr, {int minConfidence = 55}) {
  final RegExp lineSplit = RegExp("class=['\"]ocr_line['\"]");
  final RegExp wordRe = RegExp(
    "class=['\"]ocrx_word['\"]([^>]*)>(.*?)</span>",
    dotAll: true,
  );
  final RegExp confRe = RegExp(r'x_wconf\s+(\d+)');
  final RegExp tagRe = RegExp('<[^>]*>');

  final List<String> lines = [];
  for (final String chunk in hocr.split(lineSplit)) {
    final List<String> words = [];
    for (final Match m in wordRe.allMatches(chunk)) {
      final String attrs = m.group(1) ?? '';
      final int conf =
          int.tryParse(confRe.firstMatch(attrs)?.group(1) ?? '') ?? 0;
      if (conf < minConfidence) continue;
      final String word =
          _unescape((m.group(2) ?? '').replaceAll(tagRe, '')).trim();
      if (word.isNotEmpty) words.add(word);
    }
    if (words.isNotEmpty) lines.add(words.join(' '));
  }
  return lines.join('\n');
}

String _unescape(String s) => s
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&nbsp;', ' ');
