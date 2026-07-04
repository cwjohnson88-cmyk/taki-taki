/// OCR adapter — Tesseract on-device, for scripts ML Kit can't read (Thai today;
/// Cyrillic/Arabic possible once their traineddata is bundled).
///
/// Free, offline. Reads `<lang>.traineddata` from assets/tessdata (see
/// assets/tessdata_config.json + pubspec assets). Backed by a VENDORED, patched
/// copy of flutter_tesseract_ocr (third_party/) because the pub release's Android
/// build is incompatible with current Flutter/AGP. All Tesseract specifics stay
/// in this file.
///
/// Returns Tesseract's plain text with a CONSERVATIVE cleanup: drop blank lines
/// and pure-symbol/number lines (no letters in any script). We intentionally do
/// NOT do aggressive confidence/HOCR filtering here — an earlier HOCR attempt
/// produced garbage. A proper confidence pass needs the real HOCR format
/// captured from the device first (see tidyOcrText / TODO).
library;

import 'package:flutter_tesseract_ocr/flutter_tesseract_ocr.dart';

import '../../languages.dart';
import '../image_text_recognizer.dart';

class TesseractTextRecognizer implements ImageTextRecognizer {
  @override
  Future<String> recognize(String imagePath, String languageCode) async {
    final String? lang = _tessLang(languageFor(languageCode).ocrScript);
    if (lang == null) {
      throw UnsupportedError('No bundled Tesseract data for "$languageCode".');
    }
    final String text = await FlutterTesseractOcr.extractText(
      imagePath,
      language: lang,
      args: {
        'preserve_interword_spaces': '1',
      },
    );
    return tidyOcrText(text);
  }

  /// Tesseract language codes for the non-ML-Kit scripts. Only return a code we
  /// actually bundle (see kBundledTesseractScripts).
  String? _tessLang(OcrScript s) => switch (s) {
        OcrScript.thai => 'tha',
        OcrScript.cyrillic => 'rus',
        OcrScript.arabic => 'ara',
        OcrScript.khmer => 'khm',
        OcrScript.hebrew => 'heb',
        OcrScript.greek => 'ell',
        OcrScript.bengali => 'ben',
        _ => null,
      };

  @override
  Future<void> close() async {}
}

/// Conservative OCR cleanup: trim, drop blank lines and lines with no letters
/// (pure punctuation/symbols/numbers). Engine-agnostic; top-level for testing.
String tidyOcrText(String raw) {
  final RegExp hasLetter = RegExp(r'\p{L}', unicode: true);
  final List<String> kept = [];
  for (final String line in raw.split('\n')) {
    final String t = line.trim();
    if (t.isEmpty) continue;
    if (!hasLetter.hasMatch(t)) continue; // pure symbols/numbers
    kept.add(t);
  }
  return kept.join('\n');
}
