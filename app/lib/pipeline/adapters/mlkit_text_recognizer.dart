/// OCR adapter — Google ML Kit on-device text recognition.
///
/// Free, on-device. Supports Latin / Chinese / Japanese / Korean / Devanagari
/// scripts (NOT Thai/Cyrillic/Arabic — those route to Tesseract). All ML Kit
/// types stay in this file.
library;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart'
    as mlkit;

import '../../languages.dart';
import '../image_text_recognizer.dart';

class MlKitTextRecognizer implements ImageTextRecognizer {
  final Map<mlkit.TextRecognitionScript, mlkit.TextRecognizer> _byScript = {};

  @override
  Future<String> recognize(String imagePath, String languageCode) async {
    final mlkit.TextRecognitionScript script =
        _script(languageFor(languageCode).ocrScript);
    final mlkit.TextRecognizer rec = _byScript.putIfAbsent(
        script, () => mlkit.TextRecognizer(script: script));
    final mlkit.InputImage input = mlkit.InputImage.fromFilePath(imagePath);
    final mlkit.RecognizedText result = await rec.processImage(input);
    return result.text;
  }

  mlkit.TextRecognitionScript _script(OcrScript s) => switch (s) {
        OcrScript.chinese => mlkit.TextRecognitionScript.chinese,
        OcrScript.japanese => mlkit.TextRecognitionScript.japanese,
        OcrScript.korean => mlkit.TextRecognitionScript.korean,
        OcrScript.devanagari => mlkit.TextRecognitionScript.devanagiri,
        _ => mlkit.TextRecognitionScript.latin,
      };

  @override
  Future<void> close() async {
    for (final mlkit.TextRecognizer r in _byScript.values) {
      await r.close();
    }
    _byScript.clear();
  }
}
