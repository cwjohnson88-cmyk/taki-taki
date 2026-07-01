/// First-run: the user picks THEIR language (drives the whole UI + always reopens
/// in it). New Taki·Taki look — centered logo, big welcoming language rows. A
/// compact gender choice is kept (needed for correct Thai he/she wording).
library;

import 'package:flutter/material.dart';

import '../languages.dart';
import '../taki.dart';

class FirstRunScreen extends StatefulWidget {
  const FirstRunScreen({super.key, required this.onPicked});

  /// Called with the chosen owner language code and gender ('male'|'female').
  final void Function(String code, String gender) onPicked;

  @override
  State<FirstRunScreen> createState() => _FirstRunScreenState();
}

class _FirstRunScreenState extends State<FirstRunScreen> {
  String _gender = 'male';

  @override
  Widget build(BuildContext context) {
    // Owner-language list excludes nothing; put common ones first for a friendly start.
    final List<AppLanguage> langs = kSupportedLanguages
        .where((l) => l.code != 'km') // Khmer is visual-only (no UI/audio yet)
        .toList();
    return Scaffold(
      backgroundColor: T.bg,
      body: SafeArea(
        child: Column(
          children: [
            const SizedBox(height: 24),
            const TakiLogo(size: 84),
            const SizedBox(height: 18),
            const Text('What language do you speak?',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontFamily: 'Sora',
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    color: T.text)),
            const SizedBox(height: 6),
            const Text('The app opens in your language. You can change it later.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontFamily: 'Manrope', fontSize: 14, color: T.subtext)),
            const SizedBox(height: 14),
            // Compact gender (for correct Thai he/she forms).
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text('I am:  ',
                      style: TextStyle(color: T.subtext, fontSize: 13)),
                  _genderChip('Female', 'female'),
                  const SizedBox(width: 8),
                  _genderChip('Male', 'male'),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                itemCount: langs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final AppLanguage l = langs[i];
                  return _langRow(l);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _genderChip(String label, String value) {
    final bool on = _gender == value;
    return InkWell(
      onTap: () => setState(() => _gender = value),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 7),
        decoration: BoxDecoration(
          color: on ? T.indigo : T.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: on ? T.indigo : T.border),
        ),
        child: Text(label,
            style: TextStyle(
                fontFamily: 'Manrope',
                fontWeight: FontWeight.w700,
                fontSize: 14,
                color: on ? Colors.white : T.text)),
      ),
    );
  }

  Widget _langRow(AppLanguage l) {
    return Material(
      color: T.surface,
      borderRadius: BorderRadius.circular(T.rTile),
      child: InkWell(
        onTap: () => widget.onPicked(l.code, _gender),
        borderRadius: BorderRadius.circular(T.rTile),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(T.rTile),
            border: Border.all(color: T.border, width: 1.5),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l.name,
                        style: const TextStyle(
                            fontFamily: 'Sora',
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: T.text)),
                    if (l.nativeName != l.name)
                      Text(l.nativeName,
                          style: const TextStyle(
                              fontFamily: 'Manrope',
                              fontSize: 13,
                              color: T.subtext)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: T.indigo),
            ],
          ),
        ),
      ),
    );
  }
}
