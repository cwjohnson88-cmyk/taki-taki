/// Settings — your gender + language, cloud keys, your languages, and the Taki·Taki
/// store (upgrade + Buddy-Pass gifting via QR). Neutral (surface) header. Purchases
/// are scaffolded for now (no payment backend yet); the layout + Buddy-Pass QR flow
/// are real.
library;

import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../app_prefs.dart';
import '../i18n/i18n.dart';
import '../license/license_service.dart';
import '../pipeline/adapters/offline_model_store.dart';
import '../taki.dart';
import '../turn/turn_machine.dart';
import 'app_qr_screen.dart';
import 'guide_screen.dart';
import 'key_setup_screen.dart';
import 'license_screen.dart';
import '../store/billing.dart';
import '../store/store_screen.dart';
import 'taki_ui.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen(
      {super.key, required this.prefs, this.machine, this.embedded = false});
  final AppPrefs prefs;

  /// Optional — lets "I speak" change the live session language.
  final TurnMachine? machine;

  /// Desktop: render as a side-drawer panel (compact header + close X, no
  /// full-screen chrome) instead of a full page.
  final bool embedded;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  static const Color _c = T.indigo; // Settings accent
  late final TextEditingController _name =
      TextEditingController(text: widget.prefs.studentName);
  late final TextEditingController _key =
      TextEditingController(text: widget.prefs.googleApiKeyRaw);
  late final TextEditingController _gemini =
      TextEditingController(text: widget.prefs.geminiApiKeyRaw);
  late final TextEditingController _deepgram =
      TextEditingController(text: widget.prefs.deepgramApiKeyRaw);
  late String _gender = widget.prefs.ownerGender;
  bool _obscure = true;

  bool _offlineInstalled = false;
  bool _downloadingOffline = false;
  double _offlineProgress = 0;

  String get _myLang => widget.machine?.myLang ?? widget.prefs.myLang ?? 'en';
  String get _theirLang => widget.machine?.theirLang ?? widget.prefs.theirLang;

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
    _name.dispose();
    _key.dispose();
    _gemini.dispose();
    _deepgram.dispose();
    super.dispose();
  }

  Future<void> _saveKeys() async {
    await widget.prefs.setGoogleApiKey(_key.text);
    await widget.prefs.setGeminiApiKey(_gemini.text);
    await widget.prefs.setDeepgramApiKey(_deepgram.text);
    await widget.prefs.setOwnerGender(_gender);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Saved')));
  }

  Future<void> _pickMyLang() async {
    final String? code = await takiLanguageSheet(context,
        current: _myLang, title: tr('picker_youSpeak'), accent: _c);
    if (code == null || !mounted) return;
    // Kick the engine re-prepare (MT/TTS warm-up takes seconds) but flip the
    // UI language FIRST — the switch must be instant, like the home-page swap.
    final Future<void>? enginePrep = widget.machine?.setMyLang(code);
    await widget.prefs.setNativeLang(code); // the app always reopens in this
    if (mounted) setState(() {});
    await enginePrep;
    if (mounted) setState(() {});
  }

  Future<void> _pickTheirLang() async {
    final String? code = await takiLanguageSheet(context,
        current: _theirLang, title: tr('picker_translateTo'), accent: _c);
    if (code == null || !mounted) return;
    await widget.machine?.setTheirLang(code);
    if (mounted) setState(() {});
  }

  void _soon() {
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('settings_soon'))));
  }

  void _buddyPass() {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const BuddyPassScreen()));
  }

  void _getApp() {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const AppQrScreen()));
  }

  void _openGuide() {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => const GuideScreen()));
  }

  /// The personable name header at the very top of Settings: an avatar with the
  /// first initial + the editable name. Saved live to prefs.studentName (the
  /// same name entered at first run and pre-filled into the Seminar join).
  Widget _nameHeader() {
    final String trimmed = _name.text.trim();
    final String initial =
        trimmed.isEmpty ? '?' : trimmed.substring(0, 1).toUpperCase();
    return Row(
      children: [
        Container(
          width: 54,
          height: 54,
          decoration: BoxDecoration(
            color: _c.withValues(alpha: 0.15),
            shape: BoxShape.circle,
          ),
          alignment: Alignment.center,
          child: Text(initial,
              style: TextStyle(
                  fontFamily: 'Sora',
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: _c)),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: TextField(
            controller: _name,
            textCapitalization: TextCapitalization.words,
            textInputAction: TextInputAction.done,
            onChanged: (String v) {
              widget.prefs.setStudentName(v);
              setState(() {}); // refresh the avatar initial live
            },
            style: TextStyle(
                fontFamily: 'Sora',
                fontSize: 20,
                fontWeight: FontWeight.w700,
                color: T.text),
            decoration: InputDecoration(
              labelText: tr('settings_yourName'),
              isDense: true,
              border: InputBorder.none,
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // The EFFECTIVE value, not the stored one: a key that exists but cannot be
    // used (no subscription) must not report the cloud as on, or the user is
    // told they have a feature that will never fire.
    final bool cloudOn = widget.prefs.googleApiKey.isNotEmpty;
    final Widget list = ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _nameHeader(),
          const SizedBox(height: 18),
          TakiSegmented(
            color: _c,
            options: [tr('gender_female'), tr('gender_male')],
            selected: _gender == 'female' ? 0 : 1,
            onSelect: (int i) async {
              final String v = i == 0 ? 'female' : 'male';
              setState(() => _gender = v);
              await widget.prefs.setOwnerGender(v);
            },
          ),
          const SizedBox(height: 12),
          _row(Icons.record_voice_over_rounded, tr('settings_iSpeak'),
              languageLabel(_myLang), _pickMyLang),
          const SizedBox(height: 10),
          _row(Icons.language_rounded, tr('settings_theirLang'),
              languageLabel(_theirLang), _pickTheirLang),
          const SizedBox(height: 26),
          _appearanceCard(),
          const SizedBox(height: 10),
          _censorCard(),
          const SizedBox(height: 12),
          _savePhotosCard(),
          const SizedBox(height: 10),
          _storeRow(Icons.help_outline_rounded, tr('settings_guide'),
              tr('settings_guideSub'), _openGuide),
          const SizedBox(height: 26),
          _label(tr('settings_languages')),
          _hint(cloudOn
              ? tr('settings_cloudOn')
              : tr('settings_cloudOff')),
          const SizedBox(height: 12),
          TakiButton(
            color: _c,
            filled: false,
            icon: Icons.auto_awesome_rounded,
            label: 'Guided setup (premium keys)',
            height: 50,
            onTap: () async {
              await Navigator.of(context).push(MaterialPageRoute<bool>(
                  builder: (_) => KeySetupScreen(prefs: widget.prefs)));
              if (mounted) {
                setState(() {
                  _key.text = widget.prefs.googleApiKeyRaw;
                  _deepgram.text = widget.prefs.deepgramApiKeyRaw;
                });
              }
            },
          ),
          const SizedBox(height: 12),
          _field(_key, tr('settings_googleKey')),
          const SizedBox(height: 12),
          _field(_gemini, tr('settings_geminiKey')),
          const SizedBox(height: 12),
          _field(_deepgram, 'Deepgram key — premium speech (Pro)'),
          const SizedBox(height: 14),
          TakiButton(
              color: _c,
              icon: Icons.check_rounded,
              label: tr('settings_saveKeys'),
              height: 52,
              onTap: _saveKeys),
          const SizedBox(height: 14),
          ValueListenableBuilder<bool>(
            valueListenable: LicenseService.instance.licensed,
            builder: (_, licensed, __) => _row(
              licensed ? Icons.verified_rounded : Icons.workspace_premium_rounded,
              'License (Pro)',
              licensed
                  ? 'Licensed to ${LicenseService.instance.info?.company ?? 'you'}'
                  : 'Activate your one-time company license',
              () async {
                await Navigator.of(context).push(MaterialPageRoute<void>(
                    builder: (_) => LicenseScreen(prefs: widget.prefs)));
                if (mounted) setState(() {});
              },
            ),
          ),
          const SizedBox(height: 10),
          // The ONLY route to buy anything: locked languages are inert in every
          // picker by design, so without this row there is no way to own more.
          _row(Icons.translate_rounded, tr('settings_getMore'), tr('browse'),
              () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => StoreScreen(
                        prefs: widget.prefs,
                        // FakeBilling until the store products are configured:
                        // grants instantly so the flow is testable end-to-end.
                        // Swap for the real implementation at launch.
                        billing: FakeBilling(),
                      )))),
          const SizedBox(height: 10),
          _offlinePackRow(),
          const SizedBox(height: 26),
          _label(tr('settings_store')),
          const SizedBox(height: 10),
          _upgradeCard(),
          const SizedBox(height: 12),
          _storeRow(Icons.qr_code_2_rounded, tr('getapp_row'),
              tr('getapp_rowSub'), _getApp),
          const SizedBox(height: 10),
          _storeRow(Icons.card_giftcard_rounded, tr('buddypass_gift'),
              tr('buddypass_giftSub'), _buddyPass),
          const SizedBox(height: 16),
        ]);
    // Desktop drawer panel: compact header + close X, no full-screen chrome.
    if (widget.embedded) {
      return Material(
        color: T.bg,
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 14, 8, 4),
                child: Row(
                  children: [
                    Text(tr('settings_title'),
                        style: TextStyle(
                            color: T.text,
                            fontSize: 20,
                            fontWeight: FontWeight.w800)),
                    const Spacer(),
                    Builder(
                      builder: (ctx) => IconButton(
                        icon: Icon(Icons.close_rounded, color: T.subtext),
                        onPressed: () => Scaffold.of(ctx).closeDrawer(),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(child: list),
            ],
          ),
        ),
      );
    }
    // Phone / full page: keep the framed screen, content capped + centered.
    return TakiFrame(
      color: _c,
      neutral: true,
      settingsAction: false, // don't show a Settings gear on Settings itself
      title: tr('settings_title'),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: list,
        ),
      ),
    );
  }

  Widget _offlinePackRow() {
    final String status = _offlineInstalled
        ? tr('settings_offlineInstalled')
        : _downloadingOffline
            ? trv('settings_offlineDownloading', {'pct': '${(_offlineProgress * 100).round()}'})
            : tr('settings_offlineHint');
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.border),
      ),
      child: Row(
        children: [
          Icon(Icons.download_for_offline_rounded, color: T.fg(_c), size: 28),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('settings_offlinePack'),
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
              child: Text(tr('settings_download'),
                  style: TextStyle(color: T.fg(_c), fontWeight: FontWeight.w800)),
            ),
        ],
      ),
    );
  }

  /// Label + toggle inside ONE bordered card, so "Appearance" reads as the
  /// card's caption (like a form section), not as a 4th segmented option —
  /// a plain label directly above a full-width 3-way pill misread as one.
  Widget _appearanceCard() {
    const List<String> modes = ['light', 'dark'];
    // T.dark is already resolved upstream (main.dart) — including the
    // fallback for a stored 'system' value from before this toggle dropped
    // that option — so it's the correct "currently selected" bucket here.
    final int sel = T.dark ? 1 : 0;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(tr('settings_appearance'),
              style: TextStyle(
                  color: T.subtext,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.8)),
          const SizedBox(height: 10),
          TakiSegmented(
            color: _c,
            options: [tr('appearance_light'), tr('appearance_dark')],
            selected: sel,
            onSelect: (int i) async {
              await widget.prefs.setThemeMode(modes[i]);
              if (mounted) setState(() {}); // reflect immediately here
            },
          ),
        ],
      ),
    );
  }

  /// Censor toggle for the LIVE talk modes (Quick Chat, Phone Link, Seminar).
  /// ON by default so a traveler never says a swear by accident; OFF speaks/hears
  /// every word. Camera, Learn and Message are always uncensored.
  Widget _censorCard() {
    return ValueListenableBuilder<bool>(
      valueListenable: widget.prefs.censor,
      builder: (BuildContext context, bool on, _) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(T.rCard),
          border: Border.all(color: T.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('settings_censor').toUpperCase(),
                style: TextStyle(
                    color: T.subtext,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8)),
            const SizedBox(height: 4),
            Text(tr('settings_censorSub'),
                style: TextStyle(color: T.subtext, fontSize: 13, height: 1.35)),
            const SizedBox(height: 10),
            TakiSegmented(
              color: _c,
              options: [tr('censor_on'), tr('censor_off')],
              selected: on ? 0 : 1,
              onSelect: (int i) => widget.prefs.setCensor(i == 0),
            ),
          ],
        ),
      ),
    );
  }

  /// Opt-out for copying Camera captures into the DEVICE photo gallery. Default
  /// ON (long-standing behavior); off keeps captures inside the app only.
  Widget _savePhotosCard() {
    return ValueListenableBuilder<bool>(
      valueListenable: widget.prefs.savePhotosToGallery,
      builder: (BuildContext context, bool on, _) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: T.surface,
          borderRadius: BorderRadius.circular(T.rCard),
          border: Border.all(color: T.border),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('settings_savePhotos').toUpperCase(),
                style: TextStyle(
                    color: T.subtext,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8)),
            const SizedBox(height: 4),
            Text(tr('settings_savePhotosSub'),
                style: TextStyle(color: T.subtext, fontSize: 13, height: 1.35)),
            const SizedBox(height: 10),
            TakiSegmented(
              color: _c,
              options: [tr('savePhotos_on'), tr('savePhotos_off')],
              selected: on ? 0 : 1,
              onSelect: (int i) => widget.prefs.setSavePhotosToGallery(i == 0),
            ),
          ],
        ),
      ),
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
              Icon(icon, color: T.fg(_c), size: 24),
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
              Icon(Icons.chevron_right_rounded, color: T.fg(_c), size: 22),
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
                    Text(tr('upgrade_title'),
                        style: TextStyle(
                            fontFamily: 'Sora',
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w800)),
                    const SizedBox(height: 3),
                    Text(tr('upgrade_sub'),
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
                child: Text(tr('upgrade_cta'),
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
              Icon(icon, color: T.fg(_c), size: 30),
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
              Icon(Icons.chevron_right_rounded, color: T.fg(_c), size: 24),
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
      title: tr('buddypass_title'),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Text(tr('buddypass_intro'),
              style: TextStyle(color: T.text, fontSize: 16, height: 1.5)),
          const SizedBox(height: 22),
          if (!_bought) ...[
            TakiButton(
              color: _c,
              icon: Icons.card_giftcard_rounded,
              label: tr('buddypass_buy'),
              onTap: () => setState(() => _bought = true),
            ),
            const SizedBox(height: 12),
            Center(
              child: Text(tr('buddypass_preview'),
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
            Text(tr('buddypass_scanHint'),
                textAlign: TextAlign.center,
                style: TextStyle(color: T.text, fontSize: 15, height: 1.5)),
          ],
        ],
      ),
    );
  }
}
