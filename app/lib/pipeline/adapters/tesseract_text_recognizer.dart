/// OCR adapter — Tesseract on-device, for scripts ML Kit can't read (Thai;
/// later Cyrillic/Arabic). PLACEHOLDER: not wired yet.
///
/// The `flutter_tesseract_ocr` 0.4.31 package's Android build is incompatible
/// with current Flutter/AGP (old `buildscript` + `jcenter`, NPE at evaluation).
/// Wiring Thai OCR needs vendoring/patching that package or switching to a
/// maintained Tesseract package — a focused follow-up. The interface + routing
/// are ready; drop the real engine in here. Thai data is already bundled at
/// assets/tessdata/tha.traineddata.
///
/// Until then `kBundledTesseractScripts` is empty so the UI never routes here.
library;

import '../image_text_recognizer.dart';

class TesseractTextRecognizer implements ImageTextRecognizer {
  @override
  Future<String> recognize(String imagePath, String languageCode) async {
    throw UnsupportedError(
        'On-device OCR for "$languageCode" is not available yet.');
  }

  @override
  Future<void> close() async {}
}
