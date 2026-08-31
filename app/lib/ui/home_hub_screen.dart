/// Taki·Taki home hub — the entry screen. Logo header, a "you speak / translate
/// to" switcher, and the rainbow grid of ten color-coded function tiles. Design:
/// design_handoff_taki_taki/README.md.
library;

import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../hub_profiles.dart';
import '../i18n/i18n.dart';
import 'pack_download.dart';
import 'taki_ui.dart';
import '../phrasebook/phrasebook.dart';
import '../taki.dart';
import '../turn/turn_machine.dart';
import 'ambient_screen.dart';
import 'flashcards_screen.dart';
import 'interpreter_screen.dart';
import 'live_ocr_screen.dart';
import 'message_screen.dart';
import 'paired_screen.dart';
import 'saved_screen.dart';
import 'scanner_screen.dart';
import 'seminar_screen.dart';
import 'client_language_screen.dart';
import 'settings_screen.dart';
import 'take_turns_screen.dart';
import 'teaching_screen.dart';

class HomeHubScreen extends StatelessWidget {
  const HomeHubScreen({
    super.key,
    required this.machine,
    required this.prefs,
    required this.phrasebook,
  });

  final TurnMachine machine;
  final AppPrefs prefs;
  final Phrasebook phrasebook;

  /// Desktop is ALWAYS the host in Counter Mode, so entering Phone Link on a
  /// computer skips the Host/Join choice and starts hosting immediately.
  static final bool _isDesktop =
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  static final bool _hostImmediately = _isDesktop;

  /// Automation hook only: TAKI_AUTOHOST jumps straight into hosting on launch.
  static final bool _autoHost =
      Platform.environment.containsKey('TAKI_AUTOHOST');
  static bool _autoHostLaunched = false;

  void _push(BuildContext context, Widget screen) {
    Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
  }

  /// Show the big client language chooser; when the customer taps their
  /// language, set the conversation to it and open Quick Chat.
  Future<void> _askClientLanguage(BuildContext context) async {
    final String? code = await Navigator.of(context).push(
        MaterialPageRoute<String>(
            builder: (_) => const ClientLanguageScreen()));
    if (code == null) return;
    await machine.setTheirLang(code);
    if (context.mounted) _push(context, _screenFor(context, 'quickchat'));
  }

  Future<void> _pickLanguage(BuildContext context, {required bool mine}) async {
    final String? code = await takiLanguageSheet(context,
        current: mine ? machine.myLang : machine.theirLang,
        accent: T.indigo,
        entitlements: prefs.entitlements,
        title: mine ? tr('picker_youSpeak') : tr('picker_translateTo'));
    if (code == null || !context.mounted) return;
    if (mine) {
      // Kick the engine re-prepare but flip the UI language FIRST — the switch
      // must be instant; MT/TTS warm-up (seconds) continues in the background.
      final Future<void> enginePrep = machine.setMyLang(code);
      await prefs.setNativeLang(code);
      await enginePrep;
    } else {
      await machine.setTheirLang(code);
    }
    // Offer this language's flashcard audio if it isn't on the device yet. It
    // asks first and it's fine to decline — declining just means those words
    // are spoken by the live voice instead of playing instantly offline.
    if (context.mounted) await ensurePackWithUi(context, code);
  }

  Widget _screenFor(BuildContext context, String key) {
    switch (key) {
      case 'quickchat':
        return TakeTurnsScreen(
            machine: machine, prefs: prefs, phrasebook: phrasebook);
      case 'phonelink':
        return PairedScreen(
            prefs: prefs,
            myLang: machine.myLang,
            autoHost: _hostImmediately || _autoHost);
      case 'seminar':
        return SeminarScreen(prefs: prefs, myLang: machine.myLang);
      case 'interpreter':
        return InterpreterScreen(
            prefs: prefs, langA: machine.myLang, langB: machine.theirLang);
      case 'camera':
        // Desktop: a drop-in file "Scanner" (webcams are awkward on a computer);
        // phones keep the live camera OCR.
        return _isDesktop
            ? ScannerScreen(
                myLang: machine.myLang,
                theirLang: machine.theirLang,
                apiKey: () => prefs.googleApiKey)
            : LiveOcrScreen(
                myLang: machine.myLang,
                theirLang: machine.theirLang,
                apiKey: prefs.googleApiKey,
                prefs: prefs);
      case 'listen':
        return AmbientScreen(
            prefs: prefs,
            sourceLang: machine.theirLang,
            targetLang: machine.myLang);
      case 'learn':
        return TeachingScreen(
            prefs: prefs,
            phrasebook: phrasebook,
            myLang: machine.myLang,
            theirLang: machine.theirLang);
      case 'message':
        return MessageScreen(
            prefs: prefs, myLang: machine.myLang, theirLang: machine.theirLang);
      case 'saved':
        return SavedScreen(prefs: prefs);
      case 'flashcards':
        return FlashcardsScreen(prefs: prefs, lang: machine.theirLang);
    }
    return const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    if (_autoHost && !_autoHostLaunched) {
      _autoHostLaunched = true;
      WidgetsBinding.instance.addPostFrameCallback(
          (_) => _push(context, _screenFor(context, 'phonelink')));
    }
    return AnimatedBuilder(
      animation: machine,
      builder: (context, _) {
        return ValueListenableBuilder<String>(
          valueListenable: prefs.hubProfile,
          builder: (context, profileKey, _) {
            // Profiles are a DESKTOP-only feature; the phone app always shows the
            // full hub (all features), exactly as before.
            final HubProfile profile =
                _isDesktop ? hubProfileFor(profileKey) : hubProfileFor('full');
            return Scaffold(
              backgroundColor: T.bg,
              // Desktop settings = a left overlay panel (drawer) over the hub.
              drawer: _isDesktop
                  ? Drawer(
                      width: 400,
                      backgroundColor: T.bg,
                      child: SettingsScreen(
                          prefs: prefs, machine: machine, embedded: true),
                    )
                  : null,
              body: SafeArea(
                // Desktop: hybrid layout (left rail + top bar + card grid).
                // Phone: the original stacked hub, unchanged.
                // Builder gives us a context BELOW this Scaffold so the rail's
                // settings button can reliably open the drawer via Scaffold.of.
                child: _isDesktop
                    ? Builder(builder: (ctx) => _desktopHub(ctx, profile))
                    : _mobileHub(context, profile),
              ),
            );
          },
        );
      },
    );
  }

  /// The mobile (phone/tablet) stacked hub. On a phone (narrow) it fills the
  /// screen exactly as before; on a landscape tablet (wide) the whole hub is
  /// capped to a centered column so cards and the language bar don't stretch
  /// awkwardly across the full width.
  Widget _mobileHub(BuildContext context, HubProfile profile) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final Widget hub = Column(
          children: [
            _header(context, profile),
            _switcher(context),
            Expanded(child: _grid(context, profile)),
          ],
        );
        if (constraints.maxWidth <= 800) return hub;
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: hub,
          ),
        );
      },
    );
  }

  Widget _header(BuildContext context, HubProfile profile) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
      child: Row(
        children: [
          const TakiLogo(size: 46, animateBlink: true),
          const SizedBox(width: 10),
          TakiWordmark(fontSize: 20, iColor1: T.indigo, iColor2: T.cyan),
          const Spacer(),
          // "Hand them the phone": show the big customer-facing language chooser,
          // they tap their own script, and we jump straight into Quick Chat in
          // it. This is the fastest path to the app's core job — two people who
          // don't share a language starting to talk — and it used to be
          // UNREACHABLE on phones (they force the 'full' profile, whose `ask` is
          // false), so the screen existed but nobody could ever open it.
          // Icon-only on a phone header; labelled where there's room.
          if (profile.ask || !_isDesktop)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: _isDesktop
                  ? TakiButton(
                      color: T.cyan,
                      filled: false,
                      height: 44,
                      icon: Icons.translate_rounded,
                      label: tr('hub_askLanguage'),
                      onTap: () => _askClientLanguage(context),
                    )
                  : IconButton(
                      tooltip: tr('hub_askLanguage'),
                      icon: Icon(Icons.translate_rounded, color: T.cyan, size: 26),
                      onPressed: () => _askClientLanguage(context),
                    ),
            ),
          // Workspace profile picker — DESKTOP only (phone keeps the full hub).
          if (_isDesktop)
            IconButton(
              tooltip: profile.name,
              onPressed: () => _pickProfile(context, profile),
              icon: Icon(profile.icon, color: T.indigo, size: 26),
            ),
          IconButton(
            onPressed: () =>
                _push(context, SettingsScreen(prefs: prefs, machine: machine)),
            icon: Icon(Icons.settings_rounded, color: T.subtext, size: 28),
          ),
        ],
      ),
    );
  }

  Future<void> _pickProfile(BuildContext context, HubProfile current) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: T.surface,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
              child: Row(
                children: [
                  Icon(Icons.tune_rounded, color: T.indigo),
                  const SizedBox(width: 10),
                  Text('Workspace',
                      style: TextStyle(
                          color: T.text,
                          fontSize: 18,
                          fontWeight: FontWeight.w800)),
                ],
              ),
            ),
            for (final HubProfile p in kHubProfiles)
              ListTile(
                leading: Icon(p.icon,
                    color: p.key == current.key ? T.indigo : T.subtext),
                title: Text(p.name,
                    style: TextStyle(
                        color: T.text,
                        fontWeight: p.key == current.key
                            ? FontWeight.w800
                            : FontWeight.w600)),
                trailing: p.key == current.key
                    ? Icon(Icons.check_circle_rounded, color: T.indigo)
                    : null,
                onTap: () {
                  prefs.setHubProfile(p.key);
                  Navigator.of(ctx).pop();
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Widget _switcher(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: T.border),
      ),
      child: Row(
        children: [
          Expanded(
              child: _switcherSide(
                  tr('youSpeak'), languageLabel(machine.myLang),
                  () => _pickLanguage(context, mine: true))),
          InkWell(
            onTap: () async {
              machine.swapLanguages();
              // The new "I speak" language becomes the UI language, live — same
              // as choosing it in the picker or Settings.
              await prefs.setNativeLang(machine.myLang);
            },
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                  color: const Color(0xFFEEF0FE),
                  borderRadius: BorderRadius.circular(12)),
              child: const Icon(Icons.swap_horiz_rounded,
                  color: T.indigo, size: 24),
            ),
          ),
          Expanded(
              child: _switcherSide(
                  tr('translateTo'), languageLabel(machine.theirLang),
                  () => _pickLanguage(context, mine: false))),
        ],
      ),
    );
  }

  Widget _switcherSide(String label, String value, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Text(label,
                style: TextStyle(
                    fontFamily: 'Manrope',
                    fontSize: 9,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                    color: T.subtext)),
            const SizedBox(height: 2),
            Text(value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontFamily: 'Sora',
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: T.text)),
          ],
        ),
      ),
    );
  }

  Widget _grid(BuildContext context, HubProfile profile) {
    final List<TakiFn> fns =
        kFunctions.where((f) => profile.fns.contains(f.key)).toList();
    return LayoutBuilder(
      builder: (context, constraints) {
        const int cols = 2;
        final int rows = (fns.length / cols).ceil().clamp(1, 5);
        const double pad = 16, gap = 10;
        final double tileW =
            (constraints.maxWidth - pad * 2 - gap * (cols - 1)) / cols;
        final double tileH =
            (constraints.maxHeight - pad * 2 - gap * (rows - 1)) / rows;
        return GridView.count(
          physics: const NeverScrollableScrollPhysics(),
          padding: const EdgeInsets.all(pad),
          crossAxisCount: cols,
          mainAxisSpacing: gap,
          crossAxisSpacing: gap,
          childAspectRatio: tileH <= 0 ? 1.0 : tileW / tileH,
          children: [
            for (final TakiFn f in fns)
              _FnTile(fn: f, onTap: () => _push(context, _screenFor(context, f.key))),
          ],
        );
      },
    );
  }

  // Rail tooltip labels — the rail only renders on desktop, so use the desktop
  // wording (Camera→Scanner, Phone Link→Link to Phone).
  String _fnLabel(TakiFn fn) {
    switch (fn.key) {
      case 'camera':
        return tr('fn_scanner');
      case 'phonelink':
        return tr('fn_linktophone');
      default:
        return tr('fn_${fn.key}');
    }
  }

  // ---- Desktop hybrid layout: left rail + top bar + card grid ---------------

  Widget _desktopHub(BuildContext context, HubProfile profile) {
    final List<TakiFn> fns =
        kFunctions.where((f) => profile.fns.contains(f.key)).toList();
    return Row(
      children: [
        // LEFT RAIL — logo, quick-launch icons, settings.
        Container(
          width: 86,
          decoration: BoxDecoration(
            color: T.surface,
            border: Border(right: BorderSide(color: T.border)),
          ),
          child: Column(
            children: [
              const SizedBox(height: 16),
              const TakiLogo(size: 40, animateBlink: true),
              const SizedBox(height: 18),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  children: [for (final TakiFn f in fns) _railItem(context, f)],
                ),
              ),
              _railBtn(context, Icons.settings_rounded, tr('settings_title'),
                  () => Scaffold.of(context).openDrawer()),
              const SizedBox(height: 10),
            ],
          ),
        ),
        // MAIN — prominent centered wordmark, control bar, card grid.
        Expanded(
          child: Column(
            children: [
              _desktopWordmark(),
              _desktopTopBar(context, profile),
              Expanded(child: _desktopGrid(context, fns)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _railItem(BuildContext context, TakiFn fn) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      child: Tooltip(
        message: _fnLabel(fn),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => _push(context, _screenFor(context, fn.key)),
            borderRadius: BorderRadius.circular(14),
            child: Container(
              height: 56,
              decoration: BoxDecoration(
                color: fn.base.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(14),
              ),
              // Quick Chat uses the same custom round talk-bubble glyph as its
              // tile so the rail and the tile match across from each other.
              child: Center(
                child: fn.key == 'quickchat'
                    ? takiChatGlyph(size: 28, color: fn.base)
                    : Icon(fn.icon, color: fn.base, size: 26),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _railBtn(
      BuildContext context, IconData icon, String tip, VoidCallback onTap) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: Tooltip(
        message: tip,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(14),
            child: SizedBox(
                height: 52, child: Icon(icon, color: T.subtext, size: 26)),
          ),
        ),
      ),
    );
  }

  /// The big, centered brand wordmark that crowns the desktop hub, with the
  /// motto beneath it in smaller purple letters.
  Widget _desktopWordmark() {
    return Padding(
      padding: const EdgeInsets.only(top: 22, bottom: 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TakiWordmark(fontSize: 42, iColor1: T.indigo, iColor2: T.cyan),
          const SizedBox(height: 6),
          Text(
            tr('brand_motto'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontFamily: 'Manrope',
              fontSize: 15,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.3,
              color: Color(0xFF8B2FD6), // brand purple (Interpreter accent)
            ),
          ),
        ],
      ),
    );
  }

  Widget _desktopTopBar(BuildContext context, HubProfile profile) {
    return Container(
      height: 70,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: T.bg,
        border: Border(bottom: BorderSide(color: T.border)),
      ),
      child: Row(
        children: [
          // Language pair pill.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            decoration: BoxDecoration(
              color: T.surface,
              borderRadius: BorderRadius.circular(T.rCard),
              border: Border.all(color: T.border),
            ),
            child: Row(
              children: [
                _switcherSide(tr('youSpeak'), languageLabel(machine.myLang),
                    () => _pickLanguage(context, mine: true)),
                InkWell(
                  onTap: () async {
                    machine.swapLanguages();
                    await prefs.setNativeLang(machine.myLang);
                  },
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    width: 36,
                    height: 36,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                        color: const Color(0xFFEEF0FE),
                        borderRadius: BorderRadius.circular(10)),
                    child: const Icon(Icons.swap_horiz_rounded,
                        color: T.indigo, size: 22),
                  ),
                ),
                _switcherSide(tr('translateTo'), languageLabel(machine.theirLang),
                    () => _pickLanguage(context, mine: false)),
              ],
            ),
          ),
          const Spacer(),
          if (profile.ask)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TakiButton(
                color: T.cyan,
                filled: false,
                height: 44,
                icon: Icons.translate_rounded,
                label: 'Ask language',
                onTap: () => _askClientLanguage(context),
              ),
            ),
          // Workspace profile picker.
          Tooltip(
            message: profile.name,
            child: TextButton.icon(
              onPressed: () => _pickProfile(context, profile),
              icon: Icon(profile.icon, color: T.indigo, size: 22),
              label: Text(profile.name,
                  style: TextStyle(
                      color: T.text, fontWeight: FontWeight.w700)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _desktopGrid(BuildContext context, List<TakiFn> fns) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1040),
        child: GridView.builder(
          padding: const EdgeInsets.all(24),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 320,
            childAspectRatio: 1.5,
            crossAxisSpacing: 16,
            mainAxisSpacing: 16,
          ),
          itemCount: fns.length,
          itemBuilder: (context, i) => _FnTile(
              fn: fns[i],
              onTap: () => _push(context, _screenFor(context, fns[i].key))),
        ),
      ),
    );
  }
}

/// A rainbow gradient function tile: gradient fill, colored drop shadow, white
/// icon + white label near the bottom-left.
class _FnTile extends StatelessWidget {
  const _FnTile({required this.fn, required this.onTap});
  final TakiFn fn;
  final VoidCallback onTap;

  static final bool _isDesktop =
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  /// Most tiles use their Material icon; Quick Chat uses our custom talk-bubble
  /// glyph. Phone Link uses linked phones on mobile, but on desktop it's a
  /// computer-plus-phone glyph (matching the left rail) since one side is a PC.
  /// Icons are large on the roomy desktop tiles and the original compact size
  /// on the phone (the desktop-only enlargement must NOT bleed onto mobile).
  Widget _glyph() {
    final bool d = _isDesktop;
    switch (fn.key) {
      case 'quickchat':
        return takiChatGlyph(size: d ? 92 : 46, color: Colors.white);
      case 'phonelink':
        return d
            ? Icon(fn.icon, color: Colors.white, size: 88)
            : takiPhoneLinkGlyph(height: 40, color: Colors.white);
      default:
        return Icon(fn.icon, color: Colors.white, size: d ? 88 : 42);
    }
  }

  /// Desktop relabels: Camera→Scanner, Phone Link→Link to Phone.
  String _label() {
    if (_isDesktop) {
      if (fn.key == 'camera') return tr('fn_scanner');
      if (fn.key == 'phonelink') return tr('fn_linktophone');
    }
    return tr('fn_${fn.key}');
  }

  @override
  Widget build(BuildContext context) {
    final BorderRadius radius = BorderRadius.circular(T.rTile);
    // Outer box paints the rounded gradient + a soft rounded drop shadow. The
    // inner Material is clipped to the SAME radius so the ink ripple can't spill
    // into the corners — no leftover square nubs.
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: const Alignment(-0.3, -1),
          end: const Alignment(0.3, 1),
          colors: [fn.top, fn.base],
        ),
        borderRadius: radius,
        boxShadow: [
          BoxShadow(
              color: fn.base.withValues(alpha: 0.33),
              blurRadius: 14,
              offset: const Offset(0, 6)),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Center(child: _glyph())),
                Text(
                    _label(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontFamily: 'Manrope',
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w800)),
                // One clause saying what makes this tile different from its
                // neighbours. "Quick Chat / Phone Link / Interpreter / Listen"
                // are four answers to "I want to talk to this person" and the
                // label alone never distinguished them.
                Text(
                    tr('fnsub_${fn.key}'),
                    // Two lines: most of the 36 languages render LONGER than
                    // English, and a clipped explanation explains nothing.
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontFamily: 'Manrope',
                        color: Colors.white.withValues(alpha: 0.82),
                        fontSize: 11,
                        height: 1.25,
                        fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
