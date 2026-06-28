/// Kalam brand system — the single source of truth for the navy / gold / cream
/// look (Practical Path palette). Colors, metrics, theme, and the reusable
/// building blocks (frame, header, language bar, tiles, buttons, bubbles) so
/// every screen stays consistent. Design tenets: big color-coded targets, clear
/// icons, calm/elegant/professional, rounded-soft, legible for older eyes.
library;

import 'package:flutter/material.dart';

import 'languages.dart';

/// Kalam palette.
abstract final class K {
  static const Color navy = Color(0xFF1C2E4A); // background
  static const Color navyPanel = Color(0xFF233A5E); // raised navy panels
  static const Color gold = Color(0xFFC9A24A); // borders + accents
  static const Color cream = Color(0xFFEEE6CC); // tiles / cards (warmer cream)
  static const Color blue = Color(0xFF2C5AA0); // icons + "me" bubbles
  static const Color creamMuted = Color(0xFF6B7689); // muted text on cream
  static const Color navyMuted = Color(0xFF8A97AD); // muted text on navy
  static const Color stop = Color(0xFF993C1D); // stop / destructive
  static const Color black = Color(0xFF000000); // mat outside the gold frame

  // Border widths (thick outer frame, crisp thin inner boxes).
  static const double frameBorder = 4;
  static const double tileBorder = 4;
  static const double pillBorder = 3;
  static const double boxBorder = 2;

  // Corner radii.
  static const double rFrame = 26;
  static const double rTile = 18;
  static const double rPill = 14;
  static const double rBox = 16;

  static const String fontName = 'Talk';
}

/// App-wide theme.
ThemeData kalamTheme() {
  final base = ThemeData(brightness: Brightness.dark, useMaterial3: true);
  return base.copyWith(
    scaffoldBackgroundColor: K.navy,
    colorScheme: const ColorScheme.dark(
      surface: K.navy,
      primary: K.blue,
      secondary: K.gold,
      onSurface: K.cream,
    ),
    textTheme: base.textTheme.apply(
      bodyColor: K.cream,
      displayColor: K.cream,
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: K.gold),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: K.navy,
      dragHandleColor: K.gold, // the little grab bar at the top, in gold
    ),
  );
}

/// The shared language-picker sheet used EVERYWHERE a language is chosen — gold
/// drag handle, the selected language in gold, larger legible rows.
Future<String?> kLanguageSheet(
  BuildContext context, {
  required String current,
  List<AppLanguage>? options,
  String? title,
  List<MapEntry<String, String>>? extraTop,
}) {
  final List<AppLanguage> list = options ?? kSupportedLanguages;
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: K.navy,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text(title,
                  style: const TextStyle(color: K.gold, fontSize: 16)),
            ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                if (extraTop != null)
                  for (final MapEntry<String, String> e in extraTop)
                    ListTile(
                      title: Text(e.value,
                          style: TextStyle(
                              color: e.key == current ? K.gold : K.cream,
                              fontSize: 19,
                              fontWeight: e.key == current
                                  ? FontWeight.w600
                                  : FontWeight.w400)),
                      trailing: e.key == current
                          ? const Icon(Icons.check, color: K.gold)
                          : null,
                      onTap: () => Navigator.pop(ctx, e.key),
                    ),
                for (final AppLanguage l in list)
                  ListTile(
                    title: Text(l.name,
                        style: TextStyle(
                            color: l.code == current ? K.gold : K.cream,
                            fontSize: 19,
                            fontWeight: l.code == current
                                ? FontWeight.w600
                                : FontWeight.w400)),
                    trailing: l.code == current
                        ? const Icon(Icons.check, color: K.gold)
                        : null,
                    onTap: () => Navigator.pop(ctx, l.code),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

/// Multi-select language sheet — for "languages I'm listening for". Returns the
/// chosen codes (empty list = "Any language"), or null if dismissed. Capping at
/// [max] keeps detection within Google's reliable range.
Future<List<String>?> kMultiLanguageSheet(
  BuildContext context, {
  required List<String> selected,
  String? title,
  int max = 4,
}) {
  final Set<String> chosen = selected.toSet();
  return showModalBottomSheet<List<String>>(
    context: context,
    backgroundColor: K.navy,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (BuildContext ctx, StateSetter setSheet) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 2),
                child: Text(title,
                    style: const TextStyle(color: K.gold, fontSize: 16)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
              child: Text(
                  chosen.isEmpty
                      ? 'None picked = Any language (auto-detect)'
                      : '${chosen.length} selected  (max $max)',
                  style: const TextStyle(color: K.creamMuted, fontSize: 13)),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final AppLanguage l in kSupportedLanguages)
                    CheckboxListTile(
                      value: chosen.contains(l.code),
                      activeColor: K.gold,
                      checkColor: K.navy,
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(l.name,
                          style:
                              const TextStyle(color: K.cream, fontSize: 18)),
                      onChanged: (bool? v) => setSheet(() {
                        if (v == true) {
                          if (chosen.length < max) chosen.add(l.code);
                        } else {
                          chosen.remove(l.code);
                        }
                      }),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(ctx, <String>[]),
                      child: const Text('Any language',
                          style: TextStyle(color: K.cream, fontSize: 16)),
                    ),
                  ),
                  Expanded(
                    child: TextButton(
                      onPressed: () => Navigator.pop(ctx, chosen.toList()),
                      child: const Text('Done',
                          style: TextStyle(
                              color: K.gold,
                              fontSize: 17,
                              fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

/// The framed screen: navy background with the bold gold border, a gold-divided
/// header on top, and the page body below. [trailing] sits in the header's right
/// corner; [onBack] shows a back chevron (null on the home hub).
class KFrame extends StatelessWidget {
  const KFrame({
    super.key,
    required this.title,
    required this.body,
    this.onBack,
    this.trailing,
    this.titleWidget,
  });

  final String title;
  final Widget body;
  final VoidCallback? onBack;
  final Widget? trailing;
  final Widget? titleWidget;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: K.black,
      body: SafeArea(
        // Black "mat" surrounding the frame, so the gold border reads against it:
        // navy inside → gold border → black outside.
        child: Container(
          color: K.black,
          padding: const EdgeInsets.fromLTRB(7, 10, 7, 7),
          child: Container(
            decoration: BoxDecoration(
              color: K.navy,
              borderRadius: BorderRadius.circular(K.rFrame),
              border: Border.all(color: K.gold, width: K.frameBorder),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                _header(context),
                Expanded(child: body),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _header(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 18, 12, 18),
      decoration: const BoxDecoration(
        border: Border(
            bottom: BorderSide(color: K.gold, width: K.frameBorder)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: onBack == null
                ? const SizedBox.shrink()
                : InkWell(
                    onTap: onBack,
                    borderRadius: BorderRadius.circular(26),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(vertical: 2),
                      child: Icon(Icons.chevron_left, color: K.gold, size: 48),
                    ),
                  ),
          ),
          Expanded(
            child: Center(
              child: titleWidget ??
                  Text(title,
                      style: const TextStyle(
                          color: K.cream,
                          fontSize: 23,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.5)),
            ),
          ),
          SizedBox(
            width: 56,
            child: Align(
                alignment: Alignment.centerRight,
                child: trailing ?? const SizedBox.shrink()),
          ),
        ],
      ),
    );
  }
}

/// The cream language-switcher pill: "English ⇄ ไทย", each side tappable.
class KLangBar extends StatelessWidget {
  const KLangBar({
    super.key,
    required this.left,
    required this.right,
    this.onTapLeft,
    this.onTapRight,
    this.onSwap,
  });

  final String left;
  final String right;
  final VoidCallback? onTapLeft;
  final VoidCallback? onTapRight;
  final VoidCallback? onSwap;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 14, 8, 6),
      decoration: BoxDecoration(
        color: K.cream,
        borderRadius: BorderRadius.circular(K.rPill),
        border: Border.all(color: K.gold, width: K.pillBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: onTapLeft,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 15),
                child: Text(left,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: K.navy, fontSize: 20, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
          InkWell(
            onTap: onSwap,
            borderRadius: BorderRadius.circular(20),
            child: const Padding(
              padding: EdgeInsets.all(6),
              child: Icon(Icons.swap_horiz, color: K.gold, size: 26),
            ),
          ),
          Expanded(
            child: InkWell(
              onTap: onTapRight,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 15),
                child: Text(right,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        color: K.navy, fontSize: 20, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A big color-coded hub tile: large icon (any widget), label near the bottom.
class KTile extends StatelessWidget {
  const KTile(
      {super.key, required this.icon, required this.label, required this.onTap});
  final Widget icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(K.rTile),
      child: Container(
        decoration: BoxDecoration(
          color: K.cream,
          borderRadius: BorderRadius.circular(K.rTile),
          border: Border.all(color: K.gold, width: K.tileBorder),
        ),
        padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
        child: Column(
          children: [
            // Scale the icon to whatever space the (now smaller) tile gives it.
            Expanded(
              child: Center(
                child: FittedBox(fit: BoxFit.contain, child: icon),
              ),
            ),
            const SizedBox(height: 6),
            Text(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: K.navy, fontSize: 18, fontWeight: FontWeight.w600)),
          ],
        ),
      ),
    );
  }
}

/// A HOLLOW oval comic speech bubble — cream (white) inside, [color] outline,
/// with a tail toward the speaker. Body + tail are merged into one path so the
/// outline is clean (no seam where the tail meets the body).
class KBubblePainter extends CustomPainter {
  const KBubblePainter(this.color, {required this.tailRight});
  final Color color;
  final bool tailRight;

  @override
  void paint(Canvas canvas, Size size) {
    final double w = size.width;
    final double h = size.height;
    final double bodyH = h * 0.80; // leave room for the tail below
    final double s = tailRight ? 1.0 : -1.0;
    final double cx = w / 2;

    final Path body = Path()..addOval(Rect.fromLTWH(0, 0, w, bodyH));
    final Path tail = Path()
      ..moveTo(cx + s * w * 0.04, bodyH * 0.86)
      ..lineTo(cx + s * w * 0.46, h)
      ..lineTo(cx + s * w * 0.30, bodyH * 0.70)
      ..close();
    final Path bubble = Path.combine(PathOperation.union, body, tail);

    final Paint fill = Paint()
      ..color = K.cream
      ..isAntiAlias = true;
    final Paint stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = (w * 0.08).clamp(2.0, 6.0)
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    canvas.drawPath(bubble, fill);
    canvas.drawPath(bubble, stroke);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Two oval speech bubbles facing each other with a GAP between them — a
/// conversation. [size] is the overall width. Reused by the Talk tile + Saved.
Widget kBubblesIcon({double size = 74, Color color = K.blue}) {
  final double w = size;
  final double h = size * 0.95;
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
            width: w * 0.55,
            height: h * 0.50,
            child:
                CustomPaint(painter: KBubblePainter(color, tailRight: false)),
          ),
        ),
        Positioned(
          right: 0,
          bottom: 0,
          child: SizedBox(
            width: w * 0.49,
            height: h * 0.45,
            child: CustomPaint(painter: KBubblePainter(color, tailRight: true)),
          ),
        ),
      ],
    ),
  );
}

/// A big cream action button (gold-bordered): icon + label. Width-filling.
class KActionButton extends StatelessWidget {
  const KActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconColor = K.blue,
    this.thick = true,
    this.background = K.cream,
    this.foreground = K.navy,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color iconColor;
  final bool thick;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(K.rTile),
      child: Opacity(
        opacity: onTap == null ? 0.5 : 1,
        child: Container(
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(K.rTile),
            border: Border.all(
                color: K.gold, width: thick ? K.tileBorder : K.pillBorder),
          ),
          padding: const EdgeInsets.symmetric(vertical: 17, horizontal: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: iconColor, size: 33),
              const SizedBox(width: 10),
              Flexible(
                child: Text(label,
                    style: TextStyle(
                        color: foreground,
                        fontSize: 19,
                        fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A compact playback button: icon stacked over a single-line label (FittedBox so
/// it never wraps awkwardly). Wrap in Expanded for an even row. Used by Learn and
/// Practice so their controls match.
class KPlayButton extends StatelessWidget {
  const KPlayButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.iconColor = K.blue,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color iconColor;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(K.rBox),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
        decoration: BoxDecoration(
          color: K.cream,
          borderRadius: BorderRadius.circular(K.rBox),
          border: Border.all(color: K.gold, width: K.pillBorder),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: iconColor, size: 26),
            const SizedBox(height: 5),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(label,
                  maxLines: 1,
                  style: const TextStyle(
                      color: K.navy, fontSize: 15, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }
}

/// A chat bubble. [mine] = solid navy-blue (right); else cream/gold (left). Both
/// gold-bordered. Shows the big [primary] line and small [secondary] underneath.
class KBubble extends StatelessWidget {
  const KBubble(
      {super.key,
      required this.mine,
      required this.primary,
      required this.secondary});
  final bool mine;
  final String primary;
  final String secondary;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.only(
      topLeft: Radius.circular(mine ? K.rBox : 4),
      topRight: Radius.circular(mine ? 4 : K.rBox),
      bottomLeft: const Radius.circular(K.rBox),
      bottomRight: const Radius.circular(K.rBox),
    );
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 5),
        constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.74),
        decoration: BoxDecoration(
          color: mine ? K.blue : K.cream,
          borderRadius: radius,
          border: Border.all(color: K.gold, width: K.boxBorder),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(primary,
                style: TextStyle(
                    color: mine ? K.cream : K.navy,
                    fontSize: 19,
                    fontWeight: FontWeight.w600)),
            if (secondary.isNotEmpty) ...[
              const SizedBox(height: 3),
              Text(secondary,
                  style: TextStyle(
                      color: mine ? const Color(0xFFE3D4A6) : K.creamMuted,
                      fontSize: 16)),
            ],
          ],
        ),
      ),
    );
  }
}

/// A small status banner on navy (thin gold border) — e.g. "… is talking".
class KStatusBanner extends StatelessWidget {
  const KStatusBanner({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: K.navyPanel,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: K.gold, width: K.boxBorder),
      ),
      child: Center(child: child),
    );
  }
}
