/// Convert an NV21 camera frame to an UPRIGHT JPEG, for sending to a cloud OCR.
/// Pure/top-level so it can run in a compute() isolate (keeps the live preview
/// smooth while a frame is encoded). All `image` package use stays here.
library;

import 'dart:typed_data';

import 'package:image/image.dart' as img;

class FrameArgs {
  const FrameArgs(this.nv21, this.width, this.height, this.rotationDeg);
  final Uint8List nv21;
  final int width;
  final int height;
  final int rotationDeg;
}

class FrameJpeg {
  const FrameJpeg(this.bytes, this.width, this.height);
  final Uint8List bytes; // JPEG, oriented upright
  final int width; // upright width
  final int height; // upright height
}

/// NV21 → upright JPEG. Run via `compute(nv21ToUprightJpeg, args)`.
FrameJpeg nv21ToUprightJpeg(FrameArgs a) {
  final img.Image rgb = _nv21ToImage(a.nv21, a.width, a.height);
  final img.Image up = a.rotationDeg == 0
      ? rgb
      : img.copyRotate(rgb, angle: a.rotationDeg);
  final Uint8List jpeg = img.encodeJpg(up, quality: 70);
  return FrameJpeg(jpeg, up.width, up.height);
}

img.Image _nv21ToImage(Uint8List nv21, int width, int height) {
  final img.Image out = img.Image(width: width, height: height);
  final int frameSize = width * height;
  int yp = 0;
  for (int j = 0; j < height; j++) {
    int uvp = frameSize + (j >> 1) * width;
    int u = 0, v = 0;
    for (int i = 0; i < width; i++, yp++) {
      int y = (0xff & nv21[yp]) - 16;
      if (y < 0) y = 0;
      if ((i & 1) == 0 && uvp + 1 < nv21.length) {
        v = (0xff & nv21[uvp++]) - 128;
        u = (0xff & nv21[uvp++]) - 128;
      }
      final int y1192 = 1192 * y;
      int r = y1192 + 1634 * v;
      int g = y1192 - 833 * v - 400 * u;
      int b = y1192 + 2066 * u;
      r = r < 0 ? 0 : (r > 262143 ? 262143 : r);
      g = g < 0 ? 0 : (g > 262143 ? 262143 : g);
      b = b < 0 ? 0 : (b > 262143 ? 262143 : b);
      out.setPixelRgb(i, j, r >> 10, g >> 10, b >> 10);
    }
  }
  return out;
}
