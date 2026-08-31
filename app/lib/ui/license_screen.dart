/// License activation for Taki·Taki Desktop Pro.
///
/// One-time purchase, verified OFFLINE (no server). The buyer pastes the key
/// they received after purchasing on `practicalpathpdfs.com`; the app checks the
/// signature locally and unlocks the premium cloud engines company-wide. Shows
/// "Licensed to {company}" when active.
library;

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../license/license_service.dart';
import '../taki.dart';
import 'taki_ui.dart';

class LicenseScreen extends StatefulWidget {
  const LicenseScreen({super.key, required this.prefs});
  final AppPrefs prefs;

  @override
  State<LicenseScreen> createState() => _LicenseScreenState();
}

class _LicenseScreenState extends State<LicenseScreen> {
  static const Color _c = T.indigo;
  late final TextEditingController _key =
      TextEditingController(text: widget.prefs.licenseKey);
  String _msg = '';
  bool _error = false;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _activate() async {
    final LicenseInfo? i =
        await LicenseService.instance.activate(widget.prefs, _key.text);
    if (!mounted) return;
    setState(() {
      if (i != null) {
        _error = false;
        _msg = 'Activated — licensed to ${i.company}.';
      } else {
        _error = true;
        _msg = 'That license key isn\'t valid. Check it was pasted in full.';
      }
    });
  }

  Future<void> _deactivate() async {
    await LicenseService.instance.clear(widget.prefs);
    if (!mounted) return;
    setState(() {
      _key.text = '';
      _error = false;
      _msg = 'License removed from this computer.';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      appBar: AppBar(
        backgroundColor: T.bg,
        foregroundColor: T.text,
        elevation: 0,
        title: const Text('License'),
      ),
      body: ValueListenableBuilder<bool>(
        valueListenable: LicenseService.instance.licensed,
        builder: (context, licensed, _) {
          final LicenseInfo? info = LicenseService.instance.info;
          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: licensed
                      ? Colors.green.withValues(alpha: 0.12)
                      : T.surface,
                  borderRadius: BorderRadius.circular(T.rCard),
                  border: Border.all(
                      color: licensed ? Colors.green.shade600 : T.border,
                      width: 1.5),
                ),
                child: Row(
                  children: [
                    Icon(
                        licensed
                            ? Icons.verified_rounded
                            : Icons.lock_outline_rounded,
                        color: licensed ? Colors.green.shade600 : T.subtext,
                        size: 34),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                              licensed
                                  ? 'Licensed to ${info?.company ?? 'you'}'
                                  : 'Not licensed',
                              style: TextStyle(
                                  color: T.text,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800)),
                          const SizedBox(height: 2),
                          Text(
                              licensed
                                  ? '${info?.unlimited == true ? 'Company-wide' : '${info?.seats} seats'}'
                                      ' · ${info?.edition.toUpperCase()} · issued ${info?.issued}'
                                  : 'Premium cloud engines unlock with a license.',
                              style: TextStyle(color: T.subtext, fontSize: 13)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              Text(
                'Enter the license key emailed to you after purchase. It works '
                'offline and can be used on every machine in your company.',
                style: TextStyle(color: T.subtext, fontSize: 14, height: 1.4),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _key,
                minLines: 1,
                maxLines: 3,
                style: TextStyle(color: T.text, fontSize: 13),
                decoration: InputDecoration(
                  labelText: 'License key (TAKI3-…)',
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
                ),
              ),
              const SizedBox(height: 14),
              TakiButton(
                color: _c,
                icon: Icons.key_rounded,
                label: 'Activate license',
                height: 54,
                onTap: _activate,
              ),
              if (_msg.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(_msg,
                    style: TextStyle(
                        color: _error ? Colors.red.shade400 : Colors.green.shade600,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600)),
              ],
              if (licensed) ...[
                const SizedBox(height: 20),
                TakiButton(
                  color: T.subtext,
                  filled: false,
                  icon: Icons.link_off_rounded,
                  label: 'Remove license from this computer',
                  height: 48,
                  onTap: _deactivate,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
