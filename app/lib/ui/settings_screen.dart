/// Settings — your gender, the cloud translation keys, and (later) your owned
/// languages + purchases. Styled to the Kalam look.
library;

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../brand.dart';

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
    return KFrame(
      title: 'Settings',
      onBack: () => Navigator.of(context).pop(),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _label('Your gender'),
          _hint('Used so you speak with the correct forms (Thai ครับ / ค่ะ).'),
          const SizedBox(height: 10),
          Row(
            children: [
              _genderButton('male', 'Male  ครับ', Icons.male),
              const SizedBox(width: 12),
              _genderButton('female', 'Female  ค่ะ', Icons.female),
            ],
          ),
          const SizedBox(height: 26),
          _label('Cloud translation'),
          _hint(cloudOn
              ? 'Cloud is ON — high-quality online, on-device offline.'
              : 'Add a Google key for much better online translation + voices.'),
          const SizedBox(height: 12),
          _field(_key, 'Google Cloud API key'),
          const SizedBox(height: 14),
          _field(_gemini, 'Gemini API key (optional)'),
          const SizedBox(height: 28),
          KActionButton(icon: Icons.check, label: 'Save', onTap: _save),
          const SizedBox(height: 26),
          _label('Languages & upgrades'),
          _hint('Your installed languages and purchases will live here.'),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  Widget _label(String text) => Text(text,
      style: const TextStyle(
          color: K.cream, fontSize: 17, fontWeight: FontWeight.w600));

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(text, style: const TextStyle(color: K.navyMuted, fontSize: 13)),
      );

  Widget _genderButton(String value, String label, IconData icon) {
    final bool active = _gender == value;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _gender = value),
        borderRadius: BorderRadius.circular(K.rTile),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            color: active ? K.blue : K.cream,
            borderRadius: BorderRadius.circular(K.rTile),
            border: Border.all(color: K.gold, width: K.tileBorder),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: active ? K.cream : K.blue, size: 24),
              const SizedBox(width: 8),
              Text(label,
                  style: TextStyle(
                      color: active ? K.cream : K.navy,
                      fontSize: 15,
                      fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _field(TextEditingController controller, String label) {
    return TextField(
      controller: controller,
      obscureText: _obscure,
      style: const TextStyle(color: K.cream),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: const TextStyle(color: K.navyMuted),
        filled: true,
        fillColor: K.navyPanel,
        enabledBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: K.gold, width: 2),
          borderRadius: BorderRadius.circular(12),
        ),
        focusedBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: K.gold, width: 2.5),
          borderRadius: BorderRadius.circular(12),
        ),
        suffixIcon: IconButton(
          icon: Icon(_obscure ? Icons.visibility : Icons.visibility_off,
              color: K.gold),
          onPressed: () => setState(() => _obscure = !_obscure),
        ),
      ),
    );
  }
}
