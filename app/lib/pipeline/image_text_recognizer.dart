/// OCR stage: image → text (tier spec §2, "TextRecognizer").
///
/// Vendor-neutral: takes an image file path + the language the text is written
/// in, returns recognized text. Concrete engines (ML Kit for Latin/CJK, Tesseract
/// for Thai/etc.) sit behind this; a router picks per language by script.
library;

abstract interface class ImageTextRecognizer {
  /// Recognize text in the image at [imagePath], written in [languageCode].
  Future<String> recognize(String imagePath, String languageCode);

  /// Release any native resources. Idempotent.
  Future<void> close();
}
