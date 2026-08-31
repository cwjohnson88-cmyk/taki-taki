/// Client-facing "choose your language" screen for Counter Mode / Desktop Pro.
///
/// The operator turns the computer toward a walk-up customer; the customer taps
/// their own language from big buttons that show each language IN ITS OWN SCRIPT
/// (so a non-English speaker recognizes it instantly). The picked code is
/// returned so the caller can set the conversation to speak that language.
///
/// A rotating multilingual prompt at the top ("Tap your language") makes the
/// intent clear regardless of what the customer reads.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../languages.dart';
import '../taki.dart';

class ClientLanguageScreen extends StatefulWidget {
  const ClientLanguageScreen({super.key});

  @override
  State<ClientLanguageScreen> createState() => _ClientLanguageScreenState();
}

class _ClientLanguageScreenState extends State<ClientLanguageScreen> {
  // "Tap your language" in a spread of languages, cycled at the top.
  static const List<String> _prompts = [
    'Tap your language',
    'แตะภาษาของคุณ',
    'اضغط على لغتك',
    '选择您的语言',
    'भाषा चुनें',
    'Toca tu idioma',
    'あなたの言語をタップ',
    'Нажмите свой язык',
    '언어를 선택하세요',
    'Toque no seu idioma',
  ];
  int _promptIx = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted) setState(() => _promptIx = (_promptIx + 1) % _prompts.length);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Color c = T.indigo;
    return Scaffold(
      backgroundColor: T.bg,
      body: SafeArea(
        child: Column(
          children: [
            // Header: rotating prompt + a close button for the operator.
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  Icon(Icons.translate_rounded, color: c, size: 30),
                  const SizedBox(width: 12),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 350),
                      child: Text(
                        _prompts[_promptIx],
                        key: ValueKey<int>(_promptIx),
                        style: TextStyle(
                            color: T.text,
                            fontSize: 26,
                            fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    icon: Icon(Icons.close_rounded, color: T.subtext, size: 28),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                gridDelegate:
                    const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 260,
                  mainAxisExtent: 96,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                itemCount: kSupportedLanguages.length,
                itemBuilder: (context, i) {
                  final AppLanguage l = kSupportedLanguages[i];
                  return _LangButton(
                    lang: l,
                    onTap: () => Navigator.of(context).pop(l.code),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LangButton extends StatelessWidget {
  const _LangButton({required this.lang, required this.onTap});
  final AppLanguage lang;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: T.surface,
      borderRadius: BorderRadius.circular(T.rCard),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(color: T.border, width: 1.5),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // The language in its OWN script — the big, recognizable label.
              Text(
                lang.nativeName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: T.text, fontSize: 24, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 2),
              // English name underneath (for the operator).
              Text(
                lang.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: T.subtext, fontSize: 13),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
