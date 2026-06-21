/// First-run screen: pick the owner's (your) language. Persisted so the app
/// always opens in it afterward. The other side defaults to Thai.
library;

import 'package:flutter/material.dart';

import '../languages.dart';

class FirstRunScreen extends StatefulWidget {
  const FirstRunScreen({super.key, required this.onPicked});

  /// Called with the chosen owner language code.
  final void Function(String code) onPicked;

  @override
  State<FirstRunScreen> createState() => _FirstRunScreenState();
}

class _FirstRunScreenState extends State<FirstRunScreen> {
  String _selected = 'en';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 32, 24, 8),
              child: Text(
                'What language do you speak?',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Text(
                'The app will always open in your language. You can change it later.',
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final AppLanguage lang in kSupportedLanguages)
                    ListTile(
                      title: Text(lang.name),
                      trailing: lang.code == _selected
                          ? const Icon(Icons.check, color: Colors.indigo)
                          : null,
                      selected: lang.code == _selected,
                      onTap: () => setState(() => _selected = lang.code),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton(
                onPressed: () => widget.onPicked(_selected),
                child: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('Continue'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
