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
import 'flashcards_screen.dart';
import 'interpreter_screen.dart';
import 'live_ocr_screen.dart';
import 'message_screen.dart';
import 'paired_screen.dart';
import 'saved_screen.dart';
import 'seminar_screen.dart';
import 'settings_screen.dart';
import 'take_turns_screen.dart';
import 'teaching_screen.dart';

/// A phone silhouette: white (cream) screen, blue border, thicker blue bars top
/// and bottom, with a cream "home" dot centered in the bottom blue footer.
class _PhoneShape extends StatelessWidget {
  const _PhoneShape();
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      height: 64,
      decoration: BoxDecoration(
        color: K.cream,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: K.blue, width: 3),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 9, child: ColoredBox(color: K.blue)),
          const Spacer(),
          Container(
            height: 14,
            color: K.blue,
            alignment: Alignment.center,
            child: const SizedBox(
              width: 7,
              height: 7,
              child: DecoratedBox(
                  decoration:
                      BoxDecoration(color: K.cream, shape: BoxShape.circle)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Two (taller) phones with a chain link between them.
const Widget _phoneLinkIcon = Row(
  mainAxisSize: MainAxisSize.min,
  children: [
    _PhoneShape(),
    SizedBox(width: 3),
    Icon(Icons.link, color: K.blue, size: 26),
    SizedBox(width: 3),
    _PhoneShape(),
  ],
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
            borderRadius: BorderRadius.circular(24),
            child: const Icon(Icons.settings, color: K.gold, size: 44),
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
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // Size the tiles so all four rows fit in the frame — no scroll.
                    const int cols = 2;
                    const int rows = 5;
                    const double pad = 12;
                    const double gap = 12;
                    final double tileW =
                        (constraints.maxWidth - pad * 2 - gap * (cols - 1)) / cols;
                    final double tileH =
                        (constraints.maxHeight - pad * 2 - gap * (rows - 1)) / rows;
                    return GridView.count(
                      physics: const NeverScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(pad),
                      crossAxisCount: cols,
                      mainAxisSpacing: gap,
                      crossAxisSpacing: gap,
                      childAspectRatio: tileH <= 0 ? 1.0 : tileW / tileH,
                      children: [
                    KTile(
                      icon: kBubblesIcon(size: 80),
                      label: 'Quick Chat',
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
                      icon: const Icon(Icons.campaign, color: K.blue, size: 64),
                      label: 'Seminar',
                      onTap: () => _push(context,
                          SeminarScreen(prefs: prefs, myLang: machine.myLang)),
                    ),
                    KTile(
                      icon: const Icon(Icons.earbuds, color: K.blue, size: 56),
                      label: 'Interpreter',
                      onTap: () => _push(
                          context,
                          InterpreterScreen(
                              prefs: prefs,
                              langA: machine.myLang,
                              langB: machine.theirLang)),
                    ),
                    KTile(
                      icon: const Icon(Icons.photo_camera, color: K.blue, size: 60),
                      label: 'Camera',
                      onTap: () => _push(
                          context,
                          LiveOcrScreen(
                              myLang: machine.myLang,
                              theirLang: machine.theirLang,
                              apiKey: prefs.googleApiKey)),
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
                      icon: const Icon(Icons.lightbulb_outline,
                          color: K.blue, size: 60),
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
                      icon: const Icon(Icons.translate, color: K.blue, size: 60),
                      label: 'Message',
                      onTap: () => _push(
                          context,
                          MessageScreen(
                              prefs: prefs,
                              myLang: machine.myLang,
                              theirLang: machine.theirLang)),
                    ),
                    KTile(
                      icon: const Icon(Icons.bookmarks_outlined,
                          color: K.blue, size: 56),
                      label: 'Saved',
                      onTap: () => _push(context, SavedScreen(prefs: prefs)),
                    ),
                    KTile(
                      icon: const Icon(Icons.style_outlined,
                          color: K.blue, size: 56),
                      label: 'Flashcards',
                      onTap: () => _push(
                          context,
                          FlashcardsScreen(
                              prefs: prefs, lang: machine.theirLang)),
                    ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
