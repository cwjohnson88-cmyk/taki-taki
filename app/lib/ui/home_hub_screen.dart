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
    final String? code = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: K.navy,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final AppLanguage l in kSupportedLanguages)
              ListTile(
                title: Text(l.name, style: const TextStyle(color: K.cream)),
                trailing: (mine ? machine.myLang : machine.theirLang) == l.code
                    ? const Icon(Icons.check, color: K.gold)
                    : null,
                onTap: () => Navigator.pop(ctx, l.code),
              ),
          ],
        ),
      ),
    );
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
                  padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 1.0,
                  children: [
                    KTile(
                      icon: Icons.forum,
                      label: 'Talk',
                      onTap: () => _push(
                          context,
                          TakeTurnsScreen(
                              machine: machine,
                              prefs: prefs,
                              phrasebook: phrasebook)),
                    ),
                    KTile(
                      icon: Icons.phonelink,
                      label: 'Phone Link',
                      onTap: () => _push(context,
                          PairedScreen(prefs: prefs, myLang: machine.myLang)),
                    ),
                    KTile(
                      icon: Icons.hearing,
                      label: 'Listen',
                      onTap: () => _push(
                          context,
                          AmbientScreen(
                              prefs: prefs,
                              sourceLang: machine.theirLang,
                              targetLang: machine.myLang)),
                    ),
                    KTile(
                      icon: Icons.photo_camera,
                      label: 'Camera',
                      onTap: () => _push(
                          context,
                          OcrScreen(
                              myLang: machine.myLang,
                              theirLang: machine.theirLang)),
                    ),
                    KTile(
                      icon: Icons.school,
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
                      icon: Icons.menu_book,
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
