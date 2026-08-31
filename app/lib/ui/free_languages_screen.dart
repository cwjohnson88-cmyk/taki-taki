/// "Pick your free languages" — the first thing a new user gets after choosing
/// their own language.
///
/// The model (see lib/entitlements/entitlements.dart): your own language is
/// always yours, plus [Entitlements.freeChoices] you choose here. Free forever,
/// fully offline, including while travelling — nothing here expires and nothing
/// asks for money.
///
/// Shown again later if slots remain, so a user who skipped can still claim
/// them. Claims are irreversible on purpose: a free slot that could be moved
/// around is really an "all languages" tier with extra steps.
library;

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../entitlements/entitlements.dart';
import '../i18n/i18n.dart';
import '../languages.dart';
import '../taki.dart';
import 'pack_download.dart';

class FreeLanguagesScreen extends StatefulWidget {
  const FreeLanguagesScreen({
    super.key,
    required this.prefs,
    required this.onDone,
  });

  final AppPrefs prefs;

  /// Called once the user has claimed (or declined) — the app moves on.
  final VoidCallback onDone;

  @override
  State<FreeLanguagesScreen> createState() => _FreeLanguagesScreenState();
}

class _FreeLanguagesScreenState extends State<FreeLanguagesScreen> {
  final Set<String> _chosen = <String>{};
  String _query = '';
  bool _saving = false;

  static final Color _c = takiFn('flashcards').base;

  int get _slots => widget.prefs.realEntitlements.freeSlotsLeft;

  Future<void> _confirm() async {
    if (_chosen.isEmpty || _saving) return;
    setState(() => _saving = true);
    // Claim first, THEN download. A download that fails (no signal on a plane,
    // airport wifi portal) must not cost the user the language they picked —
    // ownership is a purchase decision, the audio is just a file we can fetch
    // any time later.
    for (final String code in _chosen) {
      await widget.prefs.claimFreeLanguage(code);
    }
    for (final String code in _chosen) {
      if (!mounted) return;
      await ensurePackWithUi(context, code, ask: false);
    }
    if (mounted) widget.onDone();
  }

  @override
  Widget build(BuildContext context) {
    final Entitlements ent = widget.prefs.realEntitlements;
    final String q = _query.trim().toLowerCase();
    final List<AppLanguage> langs = kSupportedLanguages
        .where((AppLanguage l) => !ent.owns(l.code)) // never offer what's owned
        .where((AppLanguage l) =>
            q.isEmpty ||
            languageLabel(l.code).toLowerCase().contains(q) ||
            l.nativeName.toLowerCase().contains(q) ||
            l.name.toLowerCase().contains(q))
        .toList()
      ..sort((AppLanguage a, AppLanguage b) => languageLabel(a.code)
          .toLowerCase()
          .compareTo(languageLabel(b.code).toLowerCase()));

    final int left = (_slots - _chosen.length).clamp(0, _slots);

    return Scaffold(
      backgroundColor: T.bg,
      body: SafeArea(
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 24, 22, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(tr('freeLang_title'),
                      style: TextStyle(
                          fontFamily: 'Sora',
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          color: T.text)),
                  const SizedBox(height: 8),
                  Text(
                    trv('freeLang_body', <String, String>{'n': '$_slots'}),
                    style: TextStyle(
                        fontFamily: 'Manrope',
                        fontSize: 14,
                        height: 1.45,
                        color: T.subtext),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: TextField(
                onChanged: (String v) => setState(() => _query = v),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: tr('picker_search'),
                  prefixIcon: Icon(Icons.search_rounded, color: T.subtext),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(T.rCard),
                    borderSide: BorderSide(color: T.border),
                  ),
                ),
              ),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                itemCount: langs.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (BuildContext c, int i) {
                  final AppLanguage l = langs[i];
                  final bool on = _chosen.contains(l.code);
                  // Full when the remaining slots are spoken for — but an
                  // already-chosen row must stay tappable so it can be undone.
                  final bool full = left == 0 && !on;
                  return Material(
                    color: on ? _c.withValues(alpha: 0.10) : T.surface,
                    borderRadius: BorderRadius.circular(T.rCard),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: full
                          ? null
                          : () => setState(() =>
                              on ? _chosen.remove(l.code) : _chosen.add(l.code)),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 14),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(T.rCard),
                          border: Border.all(
                              color: on
                                  ? _c.withValues(alpha: 0.55)
                                  : T.border),
                        ),
                        child: Row(
                          children: <Widget>[
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text(languageLabel(l.code),
                                      style: TextStyle(
                                          fontFamily: 'Sora',
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: full
                                              ? T.subtext.withValues(alpha: .45)
                                              : T.text)),
                                  if (l.nativeName != languageLabel(l.code))
                                    Text(l.nativeName,
                                        style: TextStyle(
                                            fontFamily: 'Manrope',
                                            fontSize: 13,
                                            color: T.subtext)),
                                ],
                              ),
                            ),
                            if (on)
                              Icon(Icons.check_circle_rounded,
                                  color: _c, size: 24),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Row(
                children: <Widget>[
                  // Skipping keeps the slots — they are offered again later, so
                  // nobody loses a free language by tapping past this screen.
                  TextButton(
                    onPressed: _saving ? null : widget.onDone,
                    child: Text(tr('freeLang_later'),
                        style: TextStyle(color: T.subtext)),
                  ),
                  const Spacer(),
                  SizedBox(
                    height: 50,
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: _c),
                      onPressed:
                          (_chosen.isEmpty || _saving) ? null : _confirm,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          _saving
                              ? tr('freeLang_getting')
                              : trv('freeLang_claim',
                                  <String, String>{'n': '${_chosen.length}'}),
                          style: const TextStyle(
                              fontFamily: 'Sora', fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
