/// Settings: the Google Cloud Translation API key (enables the cloud hybrid for
/// high-quality online translation) + the owner's gender.
library;

import 'package:flutter/material.dart';

import '../app_prefs.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.prefs});
  final AppPrefs prefs;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _key =
      TextEditingController(text: widget.prefs.googleApiKey);
  late final TextEditingController _gemini =
      TextEditingController(text: widget.prefs.geminiApiKey);
  late String _gender = widget.prefs.ownerGender;
  bool _obscure = true;

  @override
  void dispose() {
    _key.dispose();
    _gemini.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await widget.prefs.setGoogleApiKey(_key.text);
    await widget.prefs.setGeminiApiKey(_gemini.text);
    await widget.prefs.setOwnerGender(_gender);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Saved')));
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final bool cloudOn = widget.prefs.googleApiKey.isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Translation quality',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            cloudOn
                ? 'Cloud translation is ON — high-quality online, ML Kit offline.'
                : 'Cloud translation is OFF — using on-device ML Kit only. Add a '
                    'Google Cloud Translation API key for much better Thai online.',
            style: TextStyle(color: Theme.of(context).colorScheme.outline),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _key,
            obscureText: _obscure,
            decoration: InputDecoration(
              labelText: 'Google Cloud Translation API key',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(
                icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text('Gender-aware translation (Gemini)',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Optional. With a free Gemini API key, free-form translations use the '
            'correct gendered forms for you AND the person you\'re talking to '
            '(e.g. Spanish cansado/cansada) — not just the phrasebook.',
            style: TextStyle(color: Theme.of(context).colorScheme.outline),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _gemini,
            obscureText: _obscure,
            decoration: const InputDecoration(
              labelText: 'Gemini API key (optional)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 24),
          Text('Your gender (for correct Thai)',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'male', label: Text('Male (ครับ)')),
              ButtonSegment(value: 'female', label: Text('Female (ค่ะ)')),
            ],
            selected: {_gender},
            onSelectionChanged: (s) => setState(() => _gender = s.first),
          ),
          const SizedBox(height: 28),
          FilledButton(
            onPressed: _save,
            child: const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Text('Save'),
            ),
          ),
        ],
      ),
    );
  }
}
