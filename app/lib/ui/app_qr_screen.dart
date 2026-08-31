/// App-install QR — links to the Play Store listing so a friend can scan it
/// straight off your phone and download Taki·Taki for themselves. Distinct
/// from the Buddy-Pass gift QR (that grants a temporary pass; this just
/// points at the store). Painted with our own multicolor renderer (qr_flutter
/// only supports one flat module color) so it reads as a Taki·Taki artifact
/// rather than a generic black-and-white code: data modules are a stable,
/// randomized mix of the hub's function colors; the three finder "eyes" stay
/// one solid color for scan reliability; the two-bubble logo sits in the
/// center (high error-correction tolerates the coverage).
library;

import 'dart:math';

import 'package:flutter/material.dart';
import 'package:qr/qr.dart';

import '../i18n/i18n.dart';
import '../taki.dart';
import 'taki_ui.dart';

/// The app's real Play Store listing — derived from the actual applicationId
/// (android/app/build.gradle), not a placeholder. Resolves once published.
const String kPlayStoreUrl =
    'https://play.google.com/store/apps/details?id=co.translationapp.translation_app';

/// Where the install QR actually points.
///
/// It must NOT be a store link directly: the person scanning could be on either
/// platform, and an iPhone that lands on Google Play sees a page it cannot
/// install from — which defeats the entire point of a QR nobody has to type or
/// search. This URL serves `web/get/index.html`, which sends each phone to its
/// own store and shows both buttons to anything it can't identify.
///
/// TODO(owner): host `web/get/` and put its address here (Cloudflare Pages
/// already serves the Anchor Point site, so a `/get` path there is free).
/// Until then this stays a placeholder and the QR falls back to Play only —
/// correct for the Android-only closed test, wrong the day iOS ships.
const String kInstallRedirectUrl = 'https://<host>/get';

/// The QR payload: the cross-platform redirect once configured, else Play.
String get kInstallQrUrl =>
    kInstallRedirectUrl.contains('<host>') ? kPlayStoreUrl : kInstallRedirectUrl;

class AppQrScreen extends StatelessWidget {
  const AppQrScreen({super.key});

  static const Color _c = T.indigo;

  @override
  Widget build(BuildContext context) {
    return TakiFrame(
      color: _c,
      title: tr('getapp_title'),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text(tr('getapp_intro'),
              style: TextStyle(color: T.text, fontSize: 16, height: 1.5)),
          const SizedBox(height: 22),
          Center(
            child: Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: T.surface,
                borderRadius: BorderRadius.circular(T.rTile),
                border: Border.all(color: _c, width: 1.5),
              ),
              child: const _MulticolorAppQr(size: 280),
            ),
          ),
          const SizedBox(height: 18),
          Text(tr('getapp_scanHint'),
              textAlign: TextAlign.center,
              style: TextStyle(color: T.text, fontSize: 15, height: 1.5)),
        ],
      ),
    );
  }
}

/// The multicolor QR + centered logo badge, sized to [size].
class _MulticolorAppQr extends StatelessWidget {
  const _MulticolorAppQr({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        alignment: Alignment.center,
        children: [
          CustomPaint(
            size: Size(size, size),
            painter: _MulticolorQrPainter(
              data: kInstallQrUrl,
              palette: kFunctions.map((f) => f.base).toList(),
            ),
          ),
          Container(
            padding: const EdgeInsets.all(6),
            decoration: const BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
            ),
            child: TakiLogo(size: size * 0.2),
          ),
        ],
      ),
    );
  }
}

/// Paints a QR matrix with each data module colored from [palette] — a fixed
/// (not per-frame) pseudo-random mix so the mosaic is stable across rebuilds
/// — while the three finder-pattern "eyes" stay one solid palette color for
/// reliable scanning.
class _MulticolorQrPainter extends CustomPainter {
  _MulticolorQrPainter({required this.data, required this.palette})
      : _qr = QrImage(
            QrCode.fromData(data: data, errorCorrectLevel: QrErrorCorrectLevel.H)),
        _eyeColor = palette[0] {
    final int n = _qr.moduleCount;
    final Random rnd = Random(7); // fixed seed: stable mosaic, not per-frame
    _cellColor = List.generate(
        n, (_) => List.generate(n, (_) => palette[rnd.nextInt(palette.length)]));
  }

  final String data;
  final List<Color> palette;
  final QrImage _qr;
  final Color _eyeColor;
  late final List<List<Color>> _cellColor;

  bool _inEye(int r, int c, int n) {
    bool box(int r0, int c0) => r >= r0 && r < r0 + 7 && c >= c0 && c < c0 + 7;
    return box(0, 0) || box(0, n - 7) || box(n - 7, 0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final int n = _qr.moduleCount;
    // Build the mandatory ≥4-module quiet zone into the canvas itself (not
    // left to whatever padding happens to wrap this widget) — the QR spec
    // requires it and scanners rely on it to lock onto the finder patterns.
    final double cell = size.width / (n + 8);
    final double margin = cell * 4;
    final Paint bg = Paint()..color = Colors.white;
    canvas.drawRect(Offset.zero & size, bg);
    // isAntiAlias:false keeps module edges hard — anti-aliasing softens the
    // boundary between two differently-colored neighboring cells, and at
    // ~5dp per module that blur was enough to break decoding (verified: a
    // hard-edged render of this exact scheme decodes fine; the default
    // antialiased Flutter render of the same data did not).
    final Paint p = Paint()..isAntiAlias = false;
    for (int r = 0; r < n; r++) {
      for (int c = 0; c < n; c++) {
        if (!_qr.isDark(r, c)) continue;
        p.color = _inEye(r, c, n) ? _eyeColor : _cellColor[r][c];
        canvas.drawRect(
            Rect.fromLTWH(margin + c * cell, margin + r * cell, cell + 0.5,
                cell + 0.5),
            p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _MulticolorQrPainter oldDelegate) =>
      oldDelegate.data != data;
}
