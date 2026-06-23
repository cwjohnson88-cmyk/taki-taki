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

/// Two round speech bubbles facing each other (the right one mirror-flipped),
/// spaced apart — like two sides of a conversation.
Widget get _talkIcon => SizedBox(
      width: 74,
      height: 62,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          const Positioned(
              left: 0,
              top: 0,
              child: Icon(Icons.chat_bubble, color: K.blue, size: 42)),
          Positioned(
            right: 0,
            bottom: 0,
            child: Transform.flip(
              flipX: true,
              child: const Icon(Icons.chat_bubble, color: K.blue, size: 34),
            ),
          ),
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
            onTap: () => _push(context, SettingsScreen(prefs: prefs)),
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
                      onTap: () => _push(context, const SavedScreen()),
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
