/// Kalam home hub — the app's entry screen. Big language switcher + a grid of
/// large color-coded icon tiles that launch each mode. Designed stress-first:
/// big targets, clear icons, legible labels.
library;

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../brand.dart';
import '../languages.dart';
import '../phrasebook/phrasebook.dart';
import '../turn/turn_machine.dart';
import 'ambient_screen.dart';
import 'ocr_screen.dart';
import 'paired_screen.dart';
import 'saved_screen.dart';
import 'settings_screen.dart';
import 'take_turns_screen.dart';
import 'teaching_screen.dart';

/// Two phones with a chain link between them.
const Widget _phoneLinkIcon = Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    Icon(Icons.smartphone, color: K.blue, size: 46),
    SizedBox(width: 1),
    Icon(Icons.link, color: K.blue, size: 24),
    SizedBox(width: 1),
    Icon(Icons.smartphone, color: K.blue, size: 46),
  ],
);

/// An OVAL comic speech bubble (wider than tall) with a tail pointing toward the
/// speaker. [tailRight] mirrors it for the right-hand bubble.
class _BubblePainter extends CustomPainter {
  const _BubblePainter({required this.tailRight});
  final bool tailRight;

  @override
  void paint(Canvas canvas, Size size) {
    final Paint p = Paint()
      ..color = K.blue
      ..isAntiAlias = true;
    final double w = size.width;
    final double h = size.height;
    final double bodyH = h * 0.80; // leave room for the tail below
    canvas.drawOval(Rect.fromLTWH(0, 0, w, bodyH), p);
    final double s = tailRight ? 1.0 : -1.0;
    final double cx = w / 2;
    final Path tail = Path()
      ..moveTo(cx + s * w * 0.04, bodyH * 0.86)
      ..lineTo(cx + s * w * 0.46, h) // apex at the bottom, outward
      ..lineTo(cx + s * w * 0.30, bodyH * 0.70)
      ..close();
    canvas.drawPath(tail, p);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Two OVAL speech bubbles facing each other, spaced apart — a conversation.
const Widget _talkIcon = SizedBox(
  width: 82,
  height: 64,
  child: Stack(
    clipBehavior: Clip.none,
    children: [
      Positioned(
          left: 0,
          top: 0,
          child: SizedBox(
              width: 54,
              height: 42,
              child: CustomPaint(painter: _BubblePainter(tailRight: false)))),
      Positioned(
          right: 0,
          bottom: 0,
          child: SizedBox(
              width: 48,
              height: 38,
              child: CustomPaint(painter: _BubblePainter(tailRight: true)))),
    ],
  ),
);

class HomeHubScreen extends StatelessWidget {
  const HomeHubScreen({
    super.key,
    required this.machine,
    required this.prefs,
    required this.phrasebook,
  });

  final TurnMachine machine;
  final AppPrefs prefs;
  final Phrasebook phrasebook;

  void _push(BuildContext context, Widget screen) {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  Future<void> _pickLanguage(BuildContext context, {required bool mine}) async {
    final String? code = await kLanguageSheet(context,
        current: mine ? machine.myLang : machine.theirLang);
    if (code == null) return;
    if (mine) {
      await machine.setMyLang(code);
    } else {
      await machine.setTheirLang(code);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: machine,
      builder: (context, _) {
        return KFrame(
          title: 'Kalam',
          titleWidget: const Text('Kalam',
              style: TextStyle(
                  color: K.cream,
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1)),
          trailing: InkWell(
            onTap: () =>
                _push(context, SettingsScreen(prefs: prefs, machine: machine)),
            borderRadius: BorderRadius.circular(22),
            child: const Icon(Icons.settings, color: K.gold, size: 26),
          ),
          body: Column(
            children: [
              KLangBar(
                left: languageName(machine.myLang),
                right: languageName(machine.theirLang),
                onTapLeft: () => _pickLanguage(context, mine: true),
                onTapRight: () => _pickLanguage(context, mine: false),
                onSwap: machine.swapLanguages,
              ),
              Expanded(
                child: GridView.count(
                  padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
                  crossAxisCount: 2,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 14,
                  childAspectRatio: 1.0,
                  children: [
                    KTile(
                      icon: _talkIcon,
                      label: 'Talk',
                      onTap: () => _push(
                          context,
                          TakeTurnsScreen(
                              machine: machine,
                              prefs: prefs,
                              phrasebook: phrasebook)),
                    ),
                    KTile(
                      icon: _phoneLinkIcon,
                      label: 'Phone Link',
                      onTap: () => _push(context,
                          PairedScreen(prefs: prefs, myLang: machine.myLang)),
                    ),
                    KTile(
                      icon: const Icon(Icons.hearing, color: K.blue, size: 60),
                      label: 'Listen',
                      onTap: () => _push(
                          context,
                          AmbientScreen(
                              prefs: prefs,
                              sourceLang: machine.theirLang,
                              targetLang: machine.myLang)),
                    ),
                    KTile(
                      icon: const Icon(Icons.photo_camera, color: K.blue, size: 60),
                      label: 'Camera',
                      onTap: () => _push(
                          context,
                          OcrScreen(
                              myLang: machine.myLang,
                              theirLang: machine.theirLang)),
                    ),
                    KTile(
                      icon: const Icon(Icons.lightbulb, color: K.blue, size: 58),
                      label: 'Learn',
                      onTap: () => _push(
                          context,
                          TeachingScreen(
                              prefs: prefs,
                              phrasebook: phrasebook,
                              myLang: machine.myLang,
                              theirLang: machine.theirLang)),
                    ),
                    KTile(
                      icon: const Icon(Icons.save, color: K.blue, size: 56),
                      label: 'Saved',
                      onTap: () => _push(context, SavedScreen(prefs: prefs)),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
