/// Taki·Taki home hub — the entry screen. Logo header, a "you speak / translate
/// to" switcher, and the rainbow grid of ten color-coded function tiles. Design:
/// design_handoff_taki_taki/README.md.
library;

import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../i18n/i18n.dart';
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
import 'seminar_screen.dart';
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

  Future<void> _pickLanguage(BuildContext context, {required bool mine}) async {
    final String? code = await takiLanguageSheet(context,
        current: mine ? machine.myLang : machine.theirLang,
        accent: T.indigo,
        title: mine ? tr('picker_youSpeak') : tr('picker_translateTo'));
    if (code == null) return;
    if (mine) {
      // Kick the engine re-prepare but flip the UI language FIRST — the switch
      // must be instant; MT/TTS warm-up (seconds) continues in the background.
      final Future<void> enginePrep = machine.setMyLang(code);
      await prefs.setNativeLang(code);
      await enginePrep;
    } else {
      await machine.setTheirLang(code);
    }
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
        return LiveOcrScreen(
            myLang: machine.myLang,
            theirLang: machine.theirLang,
            apiKey: prefs.googleApiKey);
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
        return Scaffold(
          backgroundColor: T.bg,
          body: SafeArea(
            child: Column(
              children: [
                _header(context),
                _switcher(context),
                Expanded(child: _grid(context)),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _header(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 10, 8),
      child: Row(
        children: [
          const TakiLogo(size: 46, animateBlink: true),
          const SizedBox(width: 10),
          TakiWordmark(fontSize: 20, iColor1: T.indigo, iColor2: T.cyan),
          const Spacer(),
          IconButton(
            onPressed: () =>
                _push(context, SettingsScreen(prefs: prefs, machine: machine)),
            icon: Icon(Icons.settings_rounded, color: T.subtext, size: 28),
          ),
        ],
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

  Widget _grid(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const int cols = 2, rows = 5;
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
            for (final TakiFn f in kFunctions)
              _FnTile(fn: f, onTap: () => _push(context, _screenFor(context, f.key))),
          ],
        );
      },
    );
  }
}

/// A rainbow gradient function tile: gradient fill, colored drop shadow, white
/// icon + white label near the bottom-left.
class _FnTile extends StatelessWidget {
  const _FnTile({required this.fn, required this.onTap});
  final TakiFn fn;
  final VoidCallback onTap;

  /// Most tiles use their Material icon; Quick Chat and Phone Link use our own
  /// custom brand glyphs (hollow talk bubbles / linked phones).
  Widget _glyph() {
    switch (fn.key) {
      case 'quickchat':
        return takiChatGlyph(size: 46, color: Colors.white);
      case 'phonelink':
        return takiPhoneLinkGlyph(height: 40, color: Colors.white);
      default:
        return Icon(fn.icon, color: Colors.white, size: 42);
    }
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
                Text(tr('fn_${fn.key}'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontFamily: 'Manrope',
                        color: Colors.white,
                        fontSize: 14,
                        fontWeight: FontWeight.w800)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
