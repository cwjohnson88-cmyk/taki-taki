/// Taki·Taki design system — the new visual identity (light-first, color-coded
/// "rainbow" functions, two smiley speech bubbles). Source of truth:
/// design_handoff_taki_taki/README.md. Fonts: Sora (display/wordmark) + Manrope
/// (UI) + Noto Sans Thai. Honors the seven principles: big, high-contrast,
/// color-coded, pictographic, instant, calm/professional, sure.
library;

import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'i18n/i18n.dart';

/// Theme + brand tokens. Light is primary; dark values provided for the dark pass.
abstract final class T {
  /// Current mode — set once from the OS brightness at the app root. The six
  /// theme tokens below resolve against it, so the whole app flips light/dark.
  static bool dark = false;

  // Theme tokens (light / dark). These are the ONLY colors that flip.
  static const Color _bgL = Color(0xFFEEF0F4), _bgD = Color(0xFF0B0D12);
  static const Color _surfaceL = Color(0xFFFFFFFF), _surfaceD = Color(0xFF161922);
  static const Color _surface2L = Color(0xFFF4F5F2), _surface2D = Color(0xFF10131B);
  static const Color _borderL = Color(0xFFE1E3E8), _borderD = Color(0xFF272C39);
  static const Color _textL = Color(0xFF15171C), _textD = Color(0xFFFFFFFF);
  static const Color _subtextL = Color(0xFF6B7076), _subtextD = Color(0xFF9AA0B5);

  static Color get bg => dark ? _bgD : _bgL; // screen background
  static Color get surface => dark ? _surfaceD : _surfaceL; // cards, sheets
  static Color get surface2 => dark ? _surface2D : _surface2L; // subtle chips
  static Color get border => dark ? _borderD : _borderL; // hairlines
  static Color get text => dark ? _textD : _textL; // primary text
  static Color get subtext => dark ? _subtextD : _subtextL; // secondary text

  // Brand (constant in both themes)
  static const Color indigo = Color(0xFF6366F1); // logo left bubble / accents
  static const Color cyan = Color(0xFF22D3EE); // logo right bubble / interpunct
  static const Color faceDark = Color(0xFF06283A); // dark smiley face

  /// A readable "on-band" version of a function [c] for headers/accents on a
  /// tinted band: darkened in light mode, brightened in dark mode.
  static Color on(Color c) =>
      Color.lerp(c, dark ? Colors.white : Colors.black, dark ? 0.42 : 0.30)!;

  /// Readable foreground for accent-colored text/icons that sit on the dark or
  /// light SURFACE (not on a colored band): plain white in dark mode (max
  /// contrast, per the "everything visible" rule), the accent [c] in light
  /// mode (where the colored accent already reads fine on white).
  static Color fg(Color c) => dark ? Colors.white : c;

  /// The soft "highlighted" band tint of a function [c] — pale in light mode,
  /// a deep tint of the same hue in dark mode.
  static Color band(Color c) =>
      Color.lerp(c, dark ? _bgD : Colors.white, dark ? 0.70 : 0.74)!;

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

/// Whether a UI language code is written right-to-left (drives app-wide RTL).
bool isRtlLang(String? code) {
  final String c = (code ?? '').toLowerCase().split(RegExp(r'[-_]')).first;
  return c == 'ar' || c == 'he' || c == 'iw' || c == 'fa' || c == 'ur';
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

/// App-wide light theme. Manrope for UI, with a Thai font as a fallback so Thai
/// (and other) content never tofus. Sora is used explicitly for the wordmark and
/// headings. [thaiFont] is the chosen Thai style ('NotoSansThaiLooped' scholastic
/// default, or 'NotoSansThai' modern) — the modern face is kept as a secondary
/// fallback so any glyph the looped face lacks still renders.
ThemeData takiTheme({bool dark = false, String thaiFont = 'NotoSansThaiLooped'}) {
  final Brightness b = dark ? Brightness.dark : Brightness.light;
  final base = ThemeData(brightness: b, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: dark ? T._bgD : T._bgL,
    colorScheme: ColorScheme.fromSeed(seedColor: T.indigo, brightness: b)
        .copyWith(
            surface: dark ? T._surfaceD : T._surfaceL,
            onSurface: dark ? T._textD : T._textL),
    textTheme: base.textTheme.apply(
      fontFamily: 'Manrope',
      fontFamilyFallback: <String>[thaiFont, 'NotoSansThai'],
      bodyColor: dark ? T._textD : T._textL,
      displayColor: dark ? T._textD : T._textL,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: T.indigo),
    bottomSheetTheme:
        BottomSheetThemeData(backgroundColor: dark ? T._surfaceD : T._surfaceL),
    dialogTheme: DialogThemeData(
        backgroundColor: dark ? T._surfaceD : T._surfaceL),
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
        height: widget.size * (_TwoBubbles._vbH / _TwoBubbles._vbW),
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

  // Chat-thread layout matching the app icon: the purple "message" bubble is
  // larger and sits top-left; the teal "reply" is 0.8125× its size, offset
  // right and dropped below — same proportions as assets/icon/icon.png.
  static const double _vbW = 114.5;
  static const double _vbH = 85.3;
  static const double _replyScale = 0.8125;
  static const double _replyDx = 60;
  static const double _replyDy = 34;

  @override
  void paint(Canvas canvas, Size size) {
    final double s = size.width / _vbW;
    canvas.save();
    canvas.scale(s);
    _bubble(canvas,
        dx: 0,
        dy: 0,
        baseScale: 1,
        mirror: false,
        body: T.indigo,
        face: Colors.white,
        scale: leftScale,
        eye1: faceOps[0],
        eye2: faceOps[1],
        mouth: faceOps[2]);
    _bubble(canvas,
        dx: _replyDx,
        dy: _replyDy,
        baseScale: _replyScale,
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
      required double dy,
      required double baseScale,
      required bool mirror,
      required Color body,
      required Color face,
      required double scale,
      required double eye1,
      required double eye2,
      required double mouth}) {
    canvas.save();
    canvas.translate(dx, dy);
    if (baseScale != 1.0) canvas.scale(baseScale);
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
      this.color,
      this.dot = T.indigo,
      this.iColor1,
      this.iColor2});
  final double fontSize;
  final Color? color; // default: theme text color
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
      color: color ?? T.text,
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

// ── Custom brand glyphs (our own icons, not Material) ────────────────────────

/// A HOLLOW oval comic speech bubble outline (no fill — the tile gradient shows
/// through), tail toward/away per [tailRight]. Used to build [takiChatGlyph].
class _ChatBubblePainter extends CustomPainter {
  const _ChatBubblePainter(this.color, {required this.tailRight});
  final Color color;
  final bool tailRight;

  @override
  void paint(Canvas canvas, Size size) {
    final double w = size.width, h = size.height;
    final double bodyH = h * 0.80; // room for the tail below
    final double s = tailRight ? 1.0 : -1.0;
    final double cx = w / 2;
    final Path body = Path()..addOval(Rect.fromLTWH(0, 0, w, bodyH));
    final Path tail = Path()
      ..moveTo(cx + s * w * 0.04, bodyH * 0.86)
      ..lineTo(cx + s * w * 0.46, h)
      ..lineTo(cx + s * w * 0.30, bodyH * 0.70)
      ..close();
    final Path bubble = Path.combine(PathOperation.union, body, tail);
    canvas.drawPath(
        bubble,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = (w * 0.11).clamp(2.2, 5.0)
          ..strokeJoin = StrokeJoin.round
          ..isAntiAlias = true);
  }

  @override
  bool shouldRepaint(covariant _ChatBubblePainter old) =>
      old.color != color || old.tailRight != tailRight;
}

/// Quick Chat icon: two hollow oval speech bubbles facing each other with a gap
/// — the "conversation". Our own glyph (recreated from the pre-handoff design).
Widget takiChatGlyph({double size = 44, Color color = Colors.white}) {
  final double w = size, h = size * 0.95;
  return SizedBox(
    width: w,
    height: h,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 0,
          top: 0,
          child: SizedBox(
            width: w * 0.58,
            height: h * 0.54,
            child: CustomPaint(painter: _ChatBubblePainter(color, tailRight: false)),
          ),
        ),
        Positioned(
          right: 0,
          bottom: 0,
          child: SizedBox(
            width: w * 0.52,
            height: h * 0.48,
            child: CustomPaint(painter: _ChatBubblePainter(color, tailRight: true)),
          ),
        ),
      ],
    ),
  );
}

/// A single hollow phone silhouette: rounded-rect outline, a speaker bar near the
/// top, and a round home button near the bottom. Screen is transparent.
class _TakiPhone extends StatelessWidget {
  const _TakiPhone({required this.w, required this.color});
  final double w;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final double h = w * 1.92;
    final double bw = (h * 0.05).clamp(2.0, 3.4); // outline / bar weight
    return Container(
      width: w,
      height: h,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(w * 0.28),
        border: Border.all(color: color, width: bw),
      ),
      child: Column(
        children: [
          SizedBox(height: h * 0.13),
          Container(
            width: w * 0.42,
            height: bw,
            decoration: BoxDecoration(
                color: color, borderRadius: BorderRadius.circular(bw)),
          ),
          const Spacer(),
          Container(
            width: w * 0.22,
            height: w * 0.22,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          SizedBox(height: h * 0.10),
        ],
      ),
    );
  }
}

/// Phone Link icon: two phones with a chain link between them. Our own glyph
/// (recreated from the pre-handoff design), recolored for the gradient tile.
Widget takiPhoneLinkGlyph({double height = 40, Color color = Colors.white}) {
  final double pw = height / 1.92;
  return SizedBox(
    height: height,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _TakiPhone(w: pw, color: color),
        SizedBox(width: height * 0.05),
        Icon(Icons.link_rounded, color: color, size: height * 0.52),
        SizedBox(width: height * 0.05),
        _TakiPhone(w: pw, color: color),
      ],
    ),
  );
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
          Text(tr('rec_recording'),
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
