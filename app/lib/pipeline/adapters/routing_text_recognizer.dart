/// OCR router — picks the engine by the language's script: ML Kit for the
/// scripts it supports, Tesseract otherwise. Both sit behind the same interface,
/// so callers don't know or care which engine ran.
library;

import '../../languages.dart';
import '../image_text_recognizer.dart';

class RoutingTextRecognizer implements ImageTextRecognizer {
  RoutingTextRecognizer(this._mlkit, this._tesseract);

  final ImageTextRecognizer _mlkit;
  final ImageTextRecognizer _tesseract;

  @override
  Future<String> recognize(String imagePath, String languageCode) {
    final OcrScript script = languageFor(languageCode).ocrScript;
    final bool useMlKit = kMlKitScripts.contains(script);
    return (useMlKit ? _mlkit : _tesseract).recognize(imagePath, languageCode);
  }

  @override
  Future<void> close() async {
    await _mlkit.close();
    await _tesseract.close();
  }
}
