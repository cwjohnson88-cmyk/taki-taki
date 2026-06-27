/// Live (camera-frame) OCR adapter — Google ML Kit on-device text recognition,
/// run on raw camera frames instead of a saved file. Free, on-device, real-time.
/// Supports Latin / Chinese / Japanese / Korean / Devanagari (NOT Thai/Cyrillic —
/// those are too slow on-device and use the photo flow / cloud). All ML Kit types
/// stay in this file; callers pass plain bytes + metadata and get back plain
/// text/boxes.
library;

import 'dart:ui' show Rect, Size;

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart'
    as mlkit;

import '../../languages.dart';

/// One recognized block of text with its position in the frame (for overlaying
/// the translation right on top of the words).
class OcrBlock {
  const OcrBlock(this.text, this.box, {this.confidence = 1.0});
  final String text;
  final Rect box; // in the frame's (rotation-corrected) coordinate space
  final double confidence; // 0..1 (1.0 when the engine doesn't report one)
}

/// All blocks in a frame + the frame's raw (sensor-orientation) size, so the UI
/// can map boxes onto the on-screen preview.
class OcrFrame {
  const OcrFrame(this.blocks, this.imageSize, {this.detectedLang});
  final List<OcrBlock> blocks;
  final Size imageSize;
  final String? detectedLang; // Vision's detected language code (auto-detect)
}

class LiveTextRecognizer {
  final Map<mlkit.TextRecognitionScript, mlkit.TextRecognizer> _byScript = {};

  /// Recognize text in one camera frame ([bytes] = NV21 on Android). Returns just
  /// the full text (no positions).
  Future<String> recognize({
    required Uint8List bytes,
    required int width,
    required int height,
    required int rotationDeg,
    required int bytesPerRow,
    required String langCode,
  }) async {
    final mlkit.RecognizedText r = await _process(
        bytes, width, height, rotationDeg, bytesPerRow, langCode);
    return r.text;
  }

  /// Recognize text + per-block positions, for overlaying translations.
  Future<OcrFrame> recognizeBlocks({
    required Uint8List bytes,
    required int width,
    required int height,
    required int rotationDeg,
    required int bytesPerRow,
    required String langCode,
  }) async {
    final mlkit.RecognizedText r = await _process(
        bytes, width, height, rotationDeg, bytesPerRow, langCode);
    // One OcrBlock per LINE (tight box) so the translation sits on its own line.
    final List<OcrBlock> lines = <OcrBlock>[];
    for (final mlkit.TextBlock b in r.blocks) {
      for (final mlkit.TextLine l in b.lines) {
        final String t = l.text.trim();
        if (t.isNotEmpty) lines.add(OcrBlock(t, l.boundingBox));
      }
    }
    return OcrFrame(lines, Size(width.toDouble(), height.toDouble()));
  }

  Future<mlkit.RecognizedText> _process(Uint8List bytes, int width, int height,
      int rotationDeg, int bytesPerRow, String langCode) {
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
    return rec.processImage(input);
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
