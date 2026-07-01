/// Settings — your gender + language, cloud keys, your languages, and the Taki·Taki
/// store (upgrade + Buddy-Pass gifting via QR). Neutral (surface) header. Purchases
/// are scaffolded for now (no payment backend yet); the layout + Buddy-Pass QR flow
/// are real.
library;

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app_prefs.dart';
import '../languages.dart';
import '../pipeline/adapters/offline_model_store.dart';
import '../taki.dart';
import '../turn/turn_machine.dart';
import 'taki_ui.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.prefs, this.machine});
  final AppPrefs prefs;

  /// Optional — lets "I speak" change the live session language.
  final TurnMachine? machine;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const Color _c = T.indigo; // Settings accent
  late final TextEditingController _key =
      TextEditingController(text: widget.prefs.googleApiKey);
  late final TextEditingController _gemini =
      TextEditingController(text: widget.prefs.geminiApiKey);
  late String _gender = widget.prefs.ownerGender;
  bool _obscure = true;

  bool _offlineInstalled = false;
  bool _downloadingOffline = false;
  double _offlineProgress = 0;

  String get _myLang => widget.machine?.myLang ?? widget.prefs.myLang ?? 'en';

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
    final String? code = await takiLanguageSheet(context,
        current: _myLang, title: 'You speak', accent: _c);
    if (code == null) return;
    await widget.machine?.setMyLang(code);
    await widget.prefs.setNativeLang(code); // the app always reopens in this
    if (mounted) setState(() {});
  }

  Future<void> _pickCountry() async {
    final ({String name, String lang})? picked =
        await showModalBottomSheet<({String name, String lang})>(
      context: context,
      backgroundColor: T.surface,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(T.rSheet)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.78),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                      color: T.border,
                      borderRadius: BorderRadius.circular(2))),
              Padding(
                padding: EdgeInsets.fromLTRB(20, 14, 20, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text('Country you are in',
                      style: TextStyle(
                          fontFamily: 'Sora',
                          color: T.text,
                          fontSize: 18,
                          fontWeight: FontWeight.w800)),
                ),
              ),
              Flexible(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  children: [
                    for (final ({String name, String lang}) c in kCountries)
                      _CountryRow(
                        name: c.name,
                        lang: languageName(c.lang),
                        selected: widget.prefs.country == c.name,
                        onTap: () => Navigator.of(ctx).pop(c),
                      ),
                  ],
                ),
              ),
            ],
          ),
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
    return TakiFrame(
      color: _c,
      neutral: true,
      title: 'Settings',
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _label('YOU'),
          _hint('Used so you speak with the correct forms (Thai ครับ / ค่ะ).'),
          const SizedBox(height: 10),
          TakiSegmented(
            color: _c,
            options: const ['Female  ค่ะ', 'Male  ครับ'],
            selected: _gender == 'female' ? 0 : 1,
            onSelect: (int i) async {
              final String v = i == 0 ? 'female' : 'male';
              setState(() => _gender = v);
              await widget.prefs.setOwnerGender(v);
            },
          ),
          const SizedBox(height: 12),
          _row(Icons.record_voice_over_rounded, 'I speak',
              languageName(_myLang), _pickMyLang),
          const SizedBox(height: 10),
          _row(
              Icons.public_rounded,
              'Country I am in',
              widget.prefs.country.isEmpty ? 'Choose' : widget.prefs.country,
              _pickCountry),
          const SizedBox(height: 26),
          _label('APPEARANCE'),
          const SizedBox(height: 10),
          _appearanceToggle(),
          const SizedBox(height: 26),
          _label('LANGUAGES'),
          _hint(cloudOn
              ? 'Cloud is ON — high-quality online, on-device offline.'
              : 'Add a Google key for much better online translation + voices.'),
          const SizedBox(height: 12),
          _field(_key, 'Google Cloud API key'),
          const SizedBox(height: 12),
          _field(_gemini, 'Gemini API key (optional)'),
          const SizedBox(height: 14),
          TakiButton(
              color: _c,
              icon: Icons.check_rounded,
              label: 'Save keys',
              height: 52,
              onTap: _saveKeys),
          const SizedBox(height: 14),
          _row(Icons.translate_rounded, 'Get more languages', 'Browse', _soon),
          const SizedBox(height: 10),
          _offlinePackRow(),
          const SizedBox(height: 26),
          _label('STORE'),
          const SizedBox(height: 10),
          _upgradeCard(),
          const SizedBox(height: 12),
          _storeRow(Icons.qr_code_2_rounded, 'Gift a Buddy-Pass',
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
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.border),
      ),
      child: Row(
        children: [
          const Icon(Icons.download_for_offline_rounded, color: _c, size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Offline voice pack',
                    style: TextStyle(
                        color: T.text,
                        fontSize: 16,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(status,
                    style: TextStyle(color: T.subtext, fontSize: 13)),
              ],
            ),
          ),
          if (_downloadingOffline)
            const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2, color: _c))
          else if (!_offlineInstalled)
            TextButton(
              onPressed: _downloadOfflinePack,
              child: const Text('Download',
                  style: TextStyle(color: _c, fontWeight: FontWeight.w800)),
            ),
        ],
      ),
    );
  }

  Widget _appearanceToggle() {
    const List<String> modes = ['system', 'light', 'dark'];
    final int sel = modes.indexOf(widget.prefs.themeMode.value).clamp(0, 2);
    return TakiSegmented(
      color: _c,
      options: const ['System', 'Light', 'Dark'],
      selected: sel,
      onSelect: (int i) async {
        await widget.prefs.setThemeMode(modes[i]);
        if (mounted) setState(() {}); // reflect immediately on this screen
      },
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.only(left: 4, bottom: 2),
        child: Text(text,
            style: TextStyle(
                color: T.subtext,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.8)),
      );

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.only(left: 4, top: 2),
        child: Text(text,
            style: TextStyle(color: T.subtext, fontSize: 13, height: 1.4)),
      );

  /// A tappable surface row: icon + title + trailing value + chevron.
  Widget _row(IconData icon, String title, String value, VoidCallback onTap) {
    return Material(
      color: T.surface,
      borderRadius: BorderRadius.circular(T.rCard),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(color: T.border),
          ),
          child: Row(
            children: [
              Icon(icon, color: _c, size: 24),
              const SizedBox(width: 12),
              Text(title,
                  style: TextStyle(
                      color: T.text,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
              const Spacer(),
              Flexible(
                child: Text(value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: T.subtext, fontSize: 15)),
              ),
              const Icon(Icons.chevron_right_rounded, color: _c, size: 22),
            ],
          ),
        ),
      ),
    );
  }

  /// Indigo-gradient "Upgrade to Full" promo card.
  Widget _upgradeCard() {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(T.rTile),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _soon,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment(-0.3, -1),
              end: Alignment(0.3, 1),
              colors: [Color(0xFF7C78F2), Color(0xFF4F46E5)],
            ),
            borderRadius: BorderRadius.circular(T.rTile),
            boxShadow: [
              BoxShadow(
                  color: _c.withValues(alpha: 0.33),
                  blurRadius: 14,
                  offset: const Offset(0, 6)),
            ],
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Upgrade to Full',
                        style: TextStyle(
                            fontFamily: 'Sora',
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w800)),
                    const SizedBox(height: 3),
                    Text('All 17 packs, no limits, offline',
                        style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.9),
                            fontSize: 13)),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(T.rPill)),
                child: const Text('Go Full · \$19.99',
                    style: TextStyle(
                        color: _c,
                        fontWeight: FontWeight.w800,
                        fontSize: 14)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// A store row (Buddy-Pass): icon + title + subtitle.
  Widget _storeRow(
      IconData icon, String title, String subtitle, VoidCallback onTap) {
    return Material(
      color: T.surface,
      borderRadius: BorderRadius.circular(T.rCard),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(15),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(T.rCard),
            border: Border.all(color: T.border),
          ),
          child: Row(
            children: [
              Icon(icon, color: _c, size: 30),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: TextStyle(
                            color: T.text,
                            fontSize: 16,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(subtitle,
                        style:
                            TextStyle(color: T.subtext, fontSize: 13)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: _c, size: 24),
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
      style: TextStyle(color: T.text),
      decoration: InputDecoration(
        labelText: label,
        labelStyle: TextStyle(color: T.subtext),
        filled: true,
        fillColor: T.surface,
        enabledBorder: OutlineInputBorder(
          borderSide: BorderSide(color: T.border, width: 1.5),
          borderRadius: BorderRadius.circular(T.rCard),
        ),
        focusedBorder: OutlineInputBorder(
          borderSide: const BorderSide(color: _c, width: 2),
          borderRadius: BorderRadius.circular(T.rCard),
        ),
        suffixIcon: IconButton(
          icon: Icon(
              _obscure
                  ? Icons.visibility_rounded
                  : Icons.visibility_off_rounded,
              color: T.subtext),
          onPressed: () => setState(() => _obscure = !_obscure),
        ),
      ),
    );
  }
}

class _CountryRow extends StatelessWidget {
  const _CountryRow(
      {required this.name,
      required this.lang,
      required this.selected,
      required this.onTap});
  final String name;
  final String lang;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const Color c = T.indigo;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: selected ? c.withValues(alpha: 0.10) : T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(
                  color: selected ? c.withValues(alpha: 0.55) : T.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name,
                          style: TextStyle(
                              fontFamily: 'Sora',
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: T.text)),
                      Text(lang,
                          style: TextStyle(
                              fontSize: 13, color: T.subtext)),
                    ],
                  ),
                ),
                if (selected)
                  const Icon(Icons.check_circle_rounded, color: c, size: 24),
              ],
            ),
          ),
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
  static const Color _c = T.indigo;
  bool _bought = false;
  late final String _token =
      'TAKI-PASS-7D-${DateTime.now().millisecondsSinceEpoch.toRadixString(36).toUpperCase()}';

  @override
  Widget build(BuildContext context) {
    return TakiFrame(
      color: _c,
      title: 'Buddy-Pass',
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text(
              'Met someone you want to talk to? Gift them a 7-day full pass. '
              'They install the free Taki·Taki app and scan your code — then you '
              'can both communicate right away.',
              style: TextStyle(color: T.text, fontSize: 16, height: 1.5)),
          const SizedBox(height: 22),
          if (!_bought) ...[
            TakiButton(
              color: _c,
              icon: Icons.card_giftcard_rounded,
              label: 'Buy a 7-day pass',
              onTap: () => setState(() => _bought = true),
            ),
            const SizedBox(height: 12),
            Center(
              child: Text('Payment coming soon — this is a preview.',
                  style: TextStyle(color: T.subtext, fontSize: 13)),
            ),
          ] else ...[
            Center(
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: T.surface,
                  borderRadius: BorderRadius.circular(T.rTile),
                  border: Border.all(color: _c, width: 1.5),
                ),
                child: Column(
                  children: [
                    QrImageView(
                      data: _token,
                      version: QrVersions.auto,
                      size: 210,
                      backgroundColor: Colors.white,
                      eyeStyle: QrEyeStyle(
                          eyeShape: QrEyeShape.square, color: T.text),
                      dataModuleStyle: QrDataModuleStyle(
                          dataModuleShape: QrDataModuleShape.square,
                          color: T.text),
                    ),
                    const SizedBox(height: 10),
                    Text(_token,
                        style: TextStyle(color: T.subtext, fontSize: 12)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text(
                'Have your friend open Taki·Taki and scan this. Their 7-day full '
                'access starts when they scan.',
                textAlign: TextAlign.center,
                style: TextStyle(color: T.text, fontSize: 15, height: 1.5)),
          ],
        ],
      ),
    );
  }
}
