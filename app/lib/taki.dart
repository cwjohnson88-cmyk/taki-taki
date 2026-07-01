/// Taki·Taki design system — the new visual identity (light-first, color-coded
/// "rainbow" functions, two smiley speech bubbles). Source of truth:
/// design_handoff_taki_taki/README.md. Fonts: Sora (display/wordmark) + Manrope
/// (UI) + Noto Sans Thai. Honors the seven principles: big, high-contrast,
/// color-coded, pictographic, instant, calm/professional, sure.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Theme + brand tokens. Light is primary; dark values provided for the dark pass.
abstract final class T {
  // Light theme
  static const Color bg = Color(0xFFEEF0F4); // screen background
  static const Color surface = Color(0xFFFFFFFF); // cards, sheets, switcher
  static const Color surface2 = Color(0xFFF4F5F2); // subtle chips
  static const Color border = Color(0xFFE1E3E8); // hairlines, card borders
  static const Color text = Color(0xFF15171C); // primary text
  static const Color subtext = Color(0xFF6B7076); // secondary text

  // Dark theme (for the dark pass)
  static const Color bgD = Color(0xFF0B0D12);
  static const Color surfaceD = Color(0xFF161922);
  static const Color surface2D = Color(0xFF10131B);
  static const Color borderD = Color(0xFF272C39);
  static const Color textD = Color(0xFFFFFFFF);
  static const Color subtextD = Color(0xFF9AA0B5);

  // Brand
  static const Color indigo = Color(0xFF6366F1); // logo left bubble / accents
  static const Color cyan = Color(0xFF22D3EE); // logo right bubble / interpunct
  static const Color faceDark = Color(0xFF06283A); // dark smiley face

  // Recording indicator (constant in both themes)
  static const Color recBg = Color(0xFFFEE2E2);
  static const Color recBorder = Color(0xFFFCA5A5);
  static const Color recText = Color(0xFFB91C1C);
  static const Color recDot = Color(0xFFDC2626);

  // Shape
  static const double rTile = 18;
  static const double rCard = 16;
  static const double rPill = 16;
  static const double rSheet = 26;
  static const double gutter = 16;
}

/// A function's identity: label, icon, gradient top, and the base color that
/// "carries into" its screen (header band, primary buttons, accents).
class TakiFn {
  const TakiFn(this.key, this.label, this.icon, this.top, this.base,
      {Color? header})
      : header = header ?? base;
  final String key;
  final String label;
  final IconData icon;
  final Color top; // gradient top (lighter)
  final Color base; // gradient bottom + screen color
  final Color header; // header band color (Seminar uses a darker amber)
}

/// The ten functions, in the deliberate rainbow order (no two neighbors share a
/// hue family). Order matches the Home Hub grid.
const List<TakiFn> kFunctions = [
  TakiFn('quickchat', 'Quick Chat', Icons.forum_rounded, Color(0xFF7C78F2),
      Color(0xFF4F46E5)),
  TakiFn('phonelink', 'Phone Link', Icons.devices_rounded, Color(0xFF3CCBE6),
      Color(0xFF0891B2)),
  TakiFn('seminar', 'Seminar', Icons.campaign_rounded, Color(0xFFFFD23B),
      Color(0xFFE0890B), header: Color(0xFFC77A06)),
  TakiFn('interpreter', 'Interpreter', Icons.record_voice_over_rounded,
      Color(0xFFB97DF5), Color(0xFF8B2FD6)),
  TakiFn('camera', 'Camera', Icons.photo_camera_rounded, Color(0xFFF472B6),
      Color(0xFFDB2777)),
  TakiFn('listen', 'Listen', Icons.hearing_rounded, Color(0xFF5C97F7),
      Color(0xFF1D4ED8)),
  // Message (orange) and Learn (green) sit across from each other — deliberately
  // Message on the left, Learn on the right, to break up the color runs.
  TakiFn('message', 'Message', Icons.translate_rounded, Color(0xFFFB9A3C),
      Color(0xFFEA580C)),
  TakiFn('learn', 'Learn', Icons.school_rounded, Color(0xFF3FD27E),
      Color(0xFF15A34A)),
  TakiFn('saved', 'Saved', Icons.bookmark_rounded, Color(0xFF2AD4C0),
      Color(0xFF0D9488)),
  TakiFn('flashcards', 'Flashcards', Icons.style_rounded, Color(0xFFF5605A),
      Color(0xFFC20D0D)),
];

TakiFn takiFn(String key) => kFunctions.firstWhere((f) => f.key == key);

/// App-wide light theme. Manrope for UI, with Noto Sans Thai as a fallback so
/// Thai (and other) content never tofus. Sora is used explicitly for the wordmark
/// and headings.
ThemeData takiTheme() {
  final base = ThemeData(brightness: Brightness.light, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: T.bg,
    colorScheme: ColorScheme.fromSeed(
            seedColor: T.indigo, brightness: Brightness.light)
        .copyWith(surface: T.surface, onSurface: T.text),
    textTheme: base.textTheme.apply(
      fontFamily: 'Manrope',
      fontFamilyFallback: const ['NotoSansThai'],
      bodyColor: T.text,
      displayColor: T.text,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: T.indigo),
    bottomSheetTheme: const BottomSheetThemeData(backgroundColor: T.surface),
  );
}

/// The two smiley speech bubbles. [leftScale]/[rightScale] drive the splash
/// "trade sizes" animation (default 1.0 = still). [animateBlink] makes the six
/// smiley features (2 eyes + mouth per face) blink in a gentle left-to-right wave,
/// like the "…" typing-dots indicator — used on both the splash and the hub.
class TakiLogo extends StatefulWidget {
  const TakiLogo(
      {super.key,
      this.size = 64,
      this.leftScale = 1,
      this.rightScale = 1,
      this.animateBlink = false});
  final double size;
  final double leftScale;
  final double rightScale;
  final bool animateBlink;

  @override
  State<TakiLogo> createState() => _TakiLogoState();
}

class _TakiLogoState extends State<TakiLogo>
    with SingleTickerProviderStateMixin {
  AnimationController? _c;

  @override
  void initState() {
    super.initState();
    if (widget.animateBlink) {
      _c = AnimationController(
          vsync: this, duration: const Duration(milliseconds: 1400))
        ..repeat();
    }
  }

  @override
  void dispose() {
    _c?.dispose();
    super.dispose();
  }

  // Six features (Le, Re, Lmouth, then right face) blink in a traveling wave.
  List<double> _ops(double phase) => List<double>.generate(6, (int i) {
        final double v =
            0.5 + 0.5 * math.cos(2 * math.pi * phase - i * 0.9);
        return 0.35 + 0.65 * v; // gentle: never fully off
      });

  Widget _paint(List<double> ops) => SizedBox(
        width: widget.size,
        height: widget.size * (66 / 136),
        child: CustomPaint(
          painter: _TwoBubbles(
            leftScale: widget.leftScale,
            rightScale: widget.rightScale,
            faceOps: ops,
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final AnimationController? c = _c;
    if (c == null) return _paint(const [1, 1, 1, 1, 1, 1]);
    return AnimatedBuilder(
        animation: c, builder: (_, __) => _paint(_ops(c.value)));
  }
}

class _TwoBubbles extends CustomPainter {
  _TwoBubbles({
    this.leftScale = 1,
    this.rightScale = 1,
    required this.faceOps, // [Le, Re, Lmouth, Re-eye, Re-eye2, Rmouth]
  });
  final double leftScale, rightScale;
  final List<double> faceOps;

  static const double _vbW = 136;

  @override
  void paint(Canvas canvas, Size size) {
    final double s = size.width / _vbW;
    canvas.save();
    canvas.scale(s);
    _bubble(canvas,
        dx: 0,
        mirror: false,
        body: T.indigo,
        face: Colors.white,
        scale: leftScale,
        eye1: faceOps[0],
        eye2: faceOps[1],
        mouth: faceOps[2]);
    _bubble(canvas,
        dx: 66,
        mirror: true,
        body: T.cyan,
        face: T.faceDark,
        scale: rightScale,
        eye1: faceOps[3],
        eye2: faceOps[4],
        mouth: faceOps[5]);
    canvas.restore();
  }

  void _bubble(Canvas canvas,
      {required double dx,
      required bool mirror,
      required Color body,
      required Color face,
      required double scale,
      required double eye1,
      required double eye2,
      required double mouth}) {
    canvas.save();
    canvas.translate(dx, 0);
    if (scale != 1.0) {
      canvas.translate(35, 27);
      canvas.scale(scale);
      canvas.translate(-35, -27);
    }
    // Body (ellipse) unioned with the tail so there's no seam.
    final Path bodyP = Path()
      ..addOval(Rect.fromCenter(
          center: const Offset(35, 27), width: 64, height: 48));
    final Path tail = Path();
    if (!mirror) {
      tail
        ..moveTo(20, 46)
        ..cubicTo(17, 56, 9, 60, 4, 63)
        ..cubicTo(17, 60, 28, 54, 32, 45)
        ..close();
    } else {
      tail
        ..moveTo(50, 46)
        ..cubicTo(53, 56, 61, 60, 66, 63)
        ..cubicTo(53, 60, 42, 54, 38, 45)
        ..close();
    }
    final Path bubble = Path.combine(PathOperation.union, bodyP, tail);
    canvas.drawPath(bubble, Paint()..color = body..isAntiAlias = true);

    Color f(double a) => face.withValues(alpha: face.a * a.clamp(0, 1));
    canvas.drawCircle(
        const Offset(27, 22), 3, Paint()..color = f(eye1)..isAntiAlias = true);
    canvas.drawCircle(
        const Offset(43, 22), 3, Paint()..color = f(eye2)..isAntiAlias = true);
    final Path m = Path()
      ..moveTo(26, 34)
      ..quadraticBezierTo(35, 44, 44, 34);
    canvas.drawPath(
        m,
        Paint()
          ..color = f(mouth)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.6
          ..strokeCap = StrokeCap.round
          ..isAntiAlias = true);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TwoBubbles old) =>
      old.leftScale != leftScale ||
      old.rightScale != rightScale ||
      old.faceOps != faceOps;
}

/// The "Taki·Taki" wordmark — Sora ExtraBold with the middle interpunct in the
/// brand accent color. Optionally the two "i"s can be tinted ([iColor1] for the
/// first Taki, [iColor2] for the second) to echo the two bubble colors.
class TakiWordmark extends StatelessWidget {
  const TakiWordmark(
      {super.key,
      this.fontSize = 22,
      this.color = T.text,
      this.dot = T.indigo,
      this.iColor1,
      this.iColor2});
  final double fontSize;
  final Color color;
  final Color dot;
  final Color? iColor1; // tint for the first "i" (default: same as [color])
  final Color? iColor2; // tint for the second "i"

  @override
  Widget build(BuildContext context) {
    final TextStyle base = TextStyle(
      fontFamily: 'Sora',
      fontWeight: FontWeight.w800,
      fontSize: fontSize,
      letterSpacing: -0.02 * fontSize,
      color: color,
      height: 1.0,
    );
    return RichText(
      text: TextSpan(style: base, children: [
        const TextSpan(text: 'Tak'),
        TextSpan(text: 'i', style: iColor1 == null ? null : TextStyle(color: iColor1)),
        TextSpan(text: '·', style: TextStyle(color: dot)),
        const TextSpan(text: 'Tak'),
        TextSpan(text: 'i', style: iColor2 == null ? null : TextStyle(color: iColor2)),
      ]),
    );
  }
}

/// The shared RECORDING pill — red pulsing dot + "RECORDING". Compliance: shown
/// whenever the mic is live.
class RecordingPill extends StatefulWidget {
  const RecordingPill({super.key});
  @override
  State<RecordingPill> createState() => _RecordingPillState();
}

class _RecordingPillState extends State<RecordingPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 1100))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
      decoration: BoxDecoration(
        color: T.recBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: T.recBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          FadeTransition(
            opacity: Tween<double>(begin: 1, end: 0.25).animate(_c),
            child: Container(
                width: 9,
                height: 9,
                decoration: const BoxDecoration(
                    color: T.recDot, shape: BoxShape.circle)),
          ),
          const SizedBox(width: 7),
          const Text('RECORDING',
              style: TextStyle(
                  color: T.recText,
                  fontFamily: 'Manrope',
                  fontWeight: FontWeight.w800,
                  fontSize: 11,
                  letterSpacing: 0.5)),
        ],
      ),
    );
  }
}
