/// Settings — your gender + language, cloud keys, your languages, and the Kalam
/// store (upgrade + Buddy-Pass gifting via QR). Purchases are scaffolded for now
/// (no payment backend yet); the layout + Buddy-Pass QR flow are real.
library;

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app_prefs.dart';
import '../brand.dart';
import '../languages.dart';
import '../pipeline/adapters/offline_model_store.dart';
import '../turn/turn_machine.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.prefs, this.machine});
  final AppPrefs prefs;

  /// Optional — lets "I speak" change the live session language.
  final TurnMachine? machine;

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

  bool _offlineInstalled = false;
  bool _downloadingOffline = false;
  double _offlineProgress = 0;

  String get _myLang =>
      widget.machine?.myLang ?? widget.prefs.myLang ?? 'en';

  @override
  void initState() {
    super.initState();
    offlineModelStore.isInstalled().then((bool v) {
      if (mounted) setState(() => _offlineInstalled = v);
    });
  }

  Future<void> _downloadOfflinePack() async {
    setState(() {
      _downloadingOffline = true;
      _offlineProgress = 0;
    });
    try {
      await offlineModelStore.download(onProgress: (double p) {
        if (mounted) setState(() => _offlineProgress = p);
      });
      if (mounted) {
        setState(() {
          _offlineInstalled = true;
          _downloadingOffline = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Offline voice pack installed')));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _downloadingOffline = false);
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Download failed: $e')));
      }
    }
  }

  @override
  void dispose() {
    _key.dispose();
    _gemini.dispose();
    super.dispose();
  }

  Future<void> _saveKeys() async {
    await widget.prefs.setGoogleApiKey(_key.text);
    await widget.prefs.setGeminiApiKey(_gemini.text);
    await widget.prefs.setOwnerGender(_gender);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Saved')));
  }

  Future<void> _pickMyLang() async {
    final String? code =
        await kLanguageSheet(context, current: _myLang, title: 'You speak');
    if (code == null) return;
    await widget.machine?.setMyLang(code);
    await widget.prefs.setNativeLang(code); // the app always reopens in this
    if (mounted) setState(() {});
  }

  Future<void> _pickCountry() async {
    final ({String name, String lang})? picked =
        await showModalBottomSheet<({String name, String lang})>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Text('Country you are in',
                  style: TextStyle(
                      color: K.gold, fontSize: 16, fontWeight: FontWeight.w600)),
            ),
            for (final ({String name, String lang}) c in kCountries)
              ListTile(
                title: Text(c.name,
                    style: TextStyle(
                        color: widget.prefs.country == c.name
                            ? K.gold
                            : K.cream,
                        fontSize: 18,
                        fontWeight: widget.prefs.country == c.name
                            ? FontWeight.w600
                            : FontWeight.w400)),
                subtitle: Text(languageName(c.lang),
                    style: const TextStyle(color: K.navyMuted, fontSize: 13)),
                trailing: widget.prefs.country == c.name
                    ? const Icon(Icons.check, color: K.gold)
                    : null,
                onTap: () => Navigator.of(ctx).pop(c),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    await widget.prefs.setCountry(picked.name);
    await widget.machine?.setTheirLang(picked.lang);
    if (mounted) setState(() {});
  }

  void _soon() {
    ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Coming soon — store not live yet.')));
  }

  void _buddyPass() {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const BuddyPassScreen()));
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
          _label('You'),
          _hint('Used so you speak with the correct forms (Thai ครับ / ค่ะ).'),
          const SizedBox(height: 10),
          Row(
            children: [
              _genderButton('male', 'Male  ครับ', Icons.male),
              const SizedBox(width: 12),
              _genderButton('female', 'Female  ค่ะ', Icons.female),
            ],
          ),
          const SizedBox(height: 12),
          _row(Icons.record_voice_over, 'I speak', languageName(_myLang),
              _pickMyLang),
          const SizedBox(height: 12),
          _row(
              Icons.public,
              'Country I am in',
              widget.prefs.country.isEmpty ? 'Choose' : widget.prefs.country,
              _pickCountry),
          const SizedBox(height: 26),
          _label('Cloud translation'),
          _hint(cloudOn
              ? 'Cloud is ON — high-quality online, on-device offline.'
              : 'Add a Google key for much better online translation + voices.'),
          const SizedBox(height: 12),
          _field(_key, 'Google Cloud API key'),
          const SizedBox(height: 14),
          _field(_gemini, 'Gemini API key (optional)'),
          const SizedBox(height: 14),
          KActionButton(icon: Icons.check, label: 'Save keys', onTap: _saveKeys),
          const SizedBox(height: 26),
          _label('Languages'),
          _hint('All languages are included and work offline once prepared.'),
          const SizedBox(height: 10),
          _row(Icons.translate, 'Get more languages', 'Browse', _soon),
          const SizedBox(height: 12),
          _offlinePackRow(),
          const SizedBox(height: 26),
          _label('Kalam store'),
          const SizedBox(height: 10),
          _storeCard(Icons.workspace_premium, 'Upgrade to Full',
              'Unlock every feature, no limits', _soon),
          const SizedBox(height: 12),
          _storeCard(Icons.qr_code_2, 'Gift a Buddy-Pass',
              'Give someone a 7-day full pass by QR', _buddyPass),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _offlinePackRow() {
    final String status = _offlineInstalled
        ? '✓ Installed — voice works with no connection'
        : _downloadingOffline
            ? 'Downloading… ${(_offlineProgress * 100).round()}%'
            : 'Download once (~150 MB) for offline voice (all languages)';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: K.cream,
        borderRadius: BorderRadius.circular(K.rTile),
        border: Border.all(color: K.gold, width: K.tileBorder),
      ),
      child: Row(
        children: [
          const Icon(Icons.download_for_offline, color: K.blue, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Offline voice pack',
                    style: TextStyle(
                        color: K.navy,
                        fontSize: 16,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(status,
                    style: const TextStyle(color: K.creamMuted, fontSize: 13)),
              ],
            ),
          ),
          if (_downloadingOffline)
            const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2, color: K.blue))
          else if (!_offlineInstalled)
            TextButton(
              onPressed: _downloadOfflinePack,
              child: const Text('Download',
                  style:
                      TextStyle(color: K.blue, fontWeight: FontWeight.w700)),
            ),
        ],
      ),
    );
  }

  Widget _label(String text) => Text(text,
      style: const TextStyle(
          color: K.cream, fontSize: 18, fontWeight: FontWeight.w600));

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child:
            Text(text, style: const TextStyle(color: K.navyMuted, fontSize: 14)),
      );

  Widget _genderButton(String value, String label, IconData icon) {
    final bool active = _gender == value;
    return Expanded(
      child: InkWell(
        // Persist immediately (like "I speak" / "Country" beside it) — otherwise
        // leaving Settings without tapping "Save keys" reverted the choice.
        onTap: () async {
          setState(() => _gender = value);
          await widget.prefs.setOwnerGender(value);
        },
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
                      fontSize: 16,
                      fontWeight: FontWeight.w600)),
            ],
          ),
        ),
      ),
    );
  }

  /// A tappable cream row: icon + title + trailing value + chevron.
  Widget _row(IconData icon, String title, String value, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(K.rBox),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: K.cream,
          borderRadius: BorderRadius.circular(K.rBox),
          border: Border.all(color: K.gold, width: K.boxBorder),
        ),
        child: Row(
          children: [
            Icon(icon, color: K.blue, size: 24),
            const SizedBox(width: 12),
            Text(title,
                style: const TextStyle(
                    color: K.navy, fontSize: 16, fontWeight: FontWeight.w600)),
            const Spacer(),
            Text(value,
                style: const TextStyle(color: K.creamMuted, fontSize: 15)),
            const Icon(Icons.chevron_right, color: K.gold, size: 22),
          ],
        ),
      ),
    );
  }

  /// A bigger store card: icon + title + subtitle.
  Widget _storeCard(
      IconData icon, String title, String subtitle, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(K.rTile),
      child: Container(
        padding: const EdgeInsets.all(15),
        decoration: BoxDecoration(
          color: K.cream,
          borderRadius: BorderRadius.circular(K.rTile),
          border: Border.all(color: K.gold, width: K.pillBorder),
        ),
        child: Row(
          children: [
            Icon(icon, color: K.blue, size: 32),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          color: K.navy,
                          fontSize: 17,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(subtitle,
                      style:
                          const TextStyle(color: K.creamMuted, fontSize: 14)),
                ],
              ),
            ),
            const Icon(Icons.chevron_right, color: K.gold, size: 24),
          ],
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

/// Buddy-Pass — gift a temporary full pass. Generates a QR the recipient scans
/// in the free app. Payment is a preview placeholder for now.
class BuddyPassScreen extends StatefulWidget {
  const BuddyPassScreen({super.key});

  @override
  State<BuddyPassScreen> createState() => _BuddyPassScreenState();
}

class _BuddyPassScreenState extends State<BuddyPassScreen> {
  bool _bought = false;
  late final String _token =
      'KALAM-PASS-7D-${DateTime.now().millisecondsSinceEpoch.toRadixString(36).toUpperCase()}';

  @override
  Widget build(BuildContext context) {
    return KFrame(
      title: 'Buddy-Pass',
      onBack: () => Navigator.of(context).pop(),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          const Text(
              'Met someone you want to talk to? Gift them a 7-day full pass. '
              'They install the free Kalam app and scan your code — then you can '
              'both communicate right away.',
              style: TextStyle(color: K.cream, fontSize: 16, height: 1.5)),
          const SizedBox(height: 22),
          if (!_bought) ...[
            KActionButton(
              icon: Icons.card_giftcard,
              label: 'Buy a 7-day pass',
              onTap: () => setState(() => _bought = true),
            ),
            const SizedBox(height: 12),
            const Center(
              child: Text('Payment coming soon — this is a preview.',
                  style: TextStyle(color: K.navyMuted, fontSize: 13)),
            ),
          ] else ...[
            Center(
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: K.cream,
                  borderRadius: BorderRadius.circular(K.rTile),
                  border: Border.all(color: K.gold, width: K.tileBorder),
                ),
                child: Column(
                  children: [
                    QrImageView(
                      data: _token,
                      version: QrVersions.auto,
                      size: 210,
                      backgroundColor: K.cream,
                      eyeStyle: const QrEyeStyle(
                          eyeShape: QrEyeShape.square, color: K.navy),
                      dataModuleStyle: const QrDataModuleStyle(
                          dataModuleShape: QrDataModuleShape.square,
                          color: K.navy),
                    ),
                    const SizedBox(height: 10),
                    Text(_token,
                        style: const TextStyle(
                            color: K.creamMuted, fontSize: 12)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            const Text(
                'Have your friend open Kalam and scan this. Their 7-day full '
                'access starts when they scan.',
                textAlign: TextAlign.center,
                style: TextStyle(color: K.cream, fontSize: 15, height: 1.5)),
          ],
        ],
      ),
    );
  }
}
