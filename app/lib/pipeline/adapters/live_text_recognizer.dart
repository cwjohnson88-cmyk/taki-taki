/// Live (camera-frame) OCR adapter — Google ML Kit on-device text recognition,
/// run on raw camera frames instead of a saved file. Free, on-device, real-time.
/// Supports Latin / Chinese / Japanese / Korean / Devanagari (NOT Thai/Cyrillic —
/// those are too slow on-device and use the photo flow / cloud). All ML Kit types
/// stay in this file; callers pass plain bytes + metadata.
library;

import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart'
    as mlkit;

import '../../languages.dart';

class LiveTextRecognizer {
  final Map<mlkit.TextRecognitionScript, mlkit.TextRecognizer> _byScript = {};

  /// Recognize text in one camera frame ([bytes] = NV21 on Android). [rotationDeg]
  /// is the camera sensor orientation (0/90/180/270). [langCode] selects the
  /// script. Returns the recognized text (may be empty).
  Future<String> recognize({
    required Uint8List bytes,
    required int width,
    required int height,
    required int rotationDeg,
    required int bytesPerRow,
    required String langCode,
  }) async {
    final mlkit.TextRecognitionScript script =
        _script(languageFor(langCode).ocrScript);
    final mlkit.TextRecognizer rec = _byScript.putIfAbsent(
        script, () => mlkit.TextRecognizer(script: script));
    final mlkit.InputImageRotation rotation =
        mlkit.InputImageRotationValue.fromRawValue(rotationDeg) ??
            mlkit.InputImageRotation.rotation0deg;
    final mlkit.InputImage input = mlkit.InputImage.fromBytes(
      bytes: bytes,
      metadata: mlkit.InputImageMetadata(
        size: Size(width.toDouble(), height.toDouble()),
        rotation: rotation,
        format: mlkit.InputImageFormat.nv21,
        bytesPerRow: bytesPerRow,
      ),
    );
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

  Future<void> close() async {
    for (final mlkit.TextRecognizer r in _byScript.values) {
      await r.close();
    }
    _byScript.clear();
  }
}
