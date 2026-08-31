/// Shared Taki·Taki screen chrome — the reusable building blocks that carry a
/// function's color into its screen (header band, buttons, mini language bar,
/// tinted cards, segmented toggles, tabs) plus the light language picker sheet.
/// Every function screen is built from these so the look stays consistent.
///
/// Design source of truth: design_handoff_taki_taki/README.md.
library;


import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../i18n/i18n.dart';
import '../languages.dart';
import '../settings_access.dart';
import '../entitlements/entitlements.dart';
import '../taki.dart';

/// A function screen scaffold: a colored header band (the function color) with a
/// back arrow, centered white title, and an optional trailing widget; the body
/// sits on the neutral [T.bg]. [headerColor] overrides the band (Seminar uses a
/// darker amber for legible white text).
class TakiFrame extends StatelessWidget {
  const TakiFrame({
    super.key,
    required this.color,
    required this.title,
    required this.body,
    this.onBack,
    this.trailing,
    this.subtitle,
    this.headerColor,
    this.neutral = false,
    this.resizeToAvoidBottomInset = true,
    this.wide = false,
    this.settingsAction = true,
    this.recording = false,
  });

  final Color color;
  final String title;
  final Widget body;
  final VoidCallback? onBack;
  final Widget? trailing;
  final String? subtitle;
  final Color? headerColor;

  /// Settings uses a plain surface header (not a function color).
  final bool neutral;

  /// Show a Settings gear at the top-right of every screen so it's reachable
  /// from anywhere — including while a Phone Link / Seminar connection is live
  /// (opening Settings keeps this screen mounted underneath). The Settings
  /// screen itself sets this false.
  final bool settingsAction;

  /// False for screens that manage their own keyboard-avoidance (e.g. Quick
  /// Chat keeps its meta cards a fixed size and reorders instead of letting
  /// the whole body compress when the keyboard opens).
  final bool resizeToAvoidBottomInset;

  /// True for multi-panel screens that fill the desktop width themselves (Quick
  /// Chat, Phone Link, Seminar). Everything else is capped to a tidy centered
  /// column on desktop so form/list content isn't stretched edge-to-edge.
  final bool wide;

  /// True while THIS screen is capturing the microphone. Renders the shared
  /// pulsing [RecordingPill] directly under the header.
  ///
  /// The recording indicator is a compliance requirement (CLAUDE.md: "must be
  /// visible whenever the mic is capturing — not optional, not cosmetic"), and
  /// three screens were shipping without one because each screen had to
  /// remember to add its own. Putting it on the frame makes it the default for
  /// every current and future screen; pass `recording: <your mic flag>`.
  final bool recording;

  /// Cap body width on any WIDE viewport — desktop, laptop, or a tablet held in
  /// landscape — so single-column form/list content reads as a tidy centered
  /// column instead of stretching edge-to-edge. Size-based (not platform-based)
  /// so tablets get the same polish as desktop; phones (narrow) are untouched,
  /// and `wide` screens that manage their own multi-panel layout opt out.
  Widget _capBody(Widget b) {
    if (wide) return b;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <= 800) return b;
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 760),
            child: b,
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final double topPad = MediaQuery.of(context).padding.top;
    final Color src = headerColor ?? color;
    final bool rtl = Directionality.of(context) == TextDirection.rtl;
    // "Highlighted", not solid: a soft tint of the function color for the band,
    // with the title/controls in a readable version of that same hue — pale/dark
    // in light mode, deep/bright in dark mode (see T.band / T.on).
    final Color band = neutral ? T.surface : T.band(src);
    final Color onBand = neutral ? T.text : T.on(src);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness:
            T.dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: T.dark ? Brightness.dark : Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: T.bg,
        resizeToAvoidBottomInset: resizeToAvoidBottomInset,
        body: Column(
          children: [
            Container(
              width: double.infinity,
              color: band,
              padding: EdgeInsets.only(top: topPad + 6, bottom: 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    height: 46,
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 60),
                          child: Text(
                            title,
                            textAlign: TextAlign.center,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'Sora',
                              fontWeight: FontWeight.w800,
                              fontSize: 19,
                              color: onBand,
                            ),
                          ),
                        ),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: _RoundIconButton(
                            icon: rtl
                                ? Icons.arrow_forward_rounded
                                : Icons.arrow_back_rounded,
                            color: onBand,
                            onTap:
                                onBack ?? () => Navigator.of(context).maybePop(),
                          ),
                        ),
                        if (trailing != null ||
                            (settingsAction && SettingsAccess.available))
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: Padding(
                              padding:
                                  const EdgeInsetsDirectional.only(end: 10),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (trailing != null) trailing!,
                                  if (settingsAction &&
                                      SettingsAccess.available) ...[
                                    if (trailing != null)
                                      const SizedBox(width: 2),
                                    _RoundIconButton(
                                      icon: Icons.settings_rounded,
                                      color: onBand,
                                      onTap: () =>
                                          SettingsAccess.open(context),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
                      child: Text(subtitle!,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontFamily: 'Manrope',
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: onBand.withValues(alpha: 0.85))),
                    ),
                ],
              ),
            ),
            // Mic-live indicator, directly under the header so it's visible on
            // every screen that captures audio (compliance — see [recording]).
            if (recording)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: const RecordingPill(),
              ),
            // bottom: true clears the on-screen nav bar / gesture inset so
            // fixed bottom buttons (talk buttons, save bars, etc.) never sit
            // flush against or under it.
            Expanded(child: SafeArea(top: false, child: _capBody(body))),
          ],
        ),
      ),
    );
  }
}

class _RoundIconButton extends StatelessWidget {
  const _RoundIconButton(
      {required this.icon, required this.onTap, this.color = Colors.white});
  final IconData icon;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 52,
      child: IconButton(
        onPressed: onTap,
        icon: Icon(icon, color: color, size: 26),
        splashRadius: 24,
      ),
    );
  }
}

/// A big primary action button in a function [color]. [filled] = solid color with
/// white content; otherwise a white surface card with a colored border + content.
class TakiButton extends StatelessWidget {
  const TakiButton({
    super.key,
    required this.color,
    required this.label,
    required this.onTap,
    this.icon,
    this.filled = true,
    this.height = 58,
    this.foreground,
  });

  final Color color;
  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool filled;
  final double height;

  /// Overrides the label/icon color on an OUTLINED button (the border stays
  /// [color]). Used where the default colored-on-dark text is too low-contrast.
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final bool enabled = onTap != null;
    // Outlined: white label/icon on dark, accent on light (border stays accent).
    final Color fg = filled ? Colors.white : (foreground ?? T.fg(color));
    final Widget content = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, color: fg, size: 24),
          const SizedBox(width: 8),
        ],
        Flexible(
          child: Text(label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  fontFamily: 'Manrope',
                  fontWeight: FontWeight.w800,
                  fontSize: 16,
                  color: fg)),
        ),
      ],
    );
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: Material(
        color: filled ? color : T.surface,
        borderRadius: BorderRadius.circular(T.rPill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            height: height,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(T.rPill),
              border: filled ? null : Border.all(color: color, width: 2),
            ),
            child: content,
          ),
        ),
      ),
    );
  }
}

/// A compact in-screen language switcher: "them ⇄ you" on a surface card. Tapping
/// a side opens the picker; the middle button swaps. [color] tints the swap chip.
class TakiLangBar extends StatelessWidget {
  const TakiLangBar({
    super.key,
    required this.left,
    required this.right,
    required this.color,
    this.onTapLeft,
    this.onTapRight,
    this.onSwap,
  });

  final String left;
  final String right;
  final Color color;
  final VoidCallback? onTapLeft;
  final VoidCallback? onTapRight;
  final VoidCallback? onSwap;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: color, width: 1.5),
      ),
      child: Row(
        children: [
          Expanded(child: _side(left, onTapLeft)),
          Material(
            color: color.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(11),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onSwap,
              child: SizedBox(
                width: 38,
                height: 38,
                child: Icon(Icons.swap_horiz_rounded,
                    color: T.fg(color), size: 22),
              ),
            ),
          ),
          Expanded(child: _side(right, onTapRight)),
        ],
      ),
    );
  }

  Widget _side(String value, VoidCallback? onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Text(value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: TextStyle(
                fontFamily: 'Sora',
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: T.text)),
      ),
    );
  }
}

/// A meta-labeled content card. [filled] = solid [color] with white text (your
/// side); otherwise a white surface card with colored meta (their side / result).
/// [tint] optionally fills a surface card with a pale wash of the color.
class TakiMetaCard extends StatelessWidget {
  const TakiMetaCard({
    super.key,
    required this.color,
    required this.meta,
    required this.text,
    this.filled = false,
    this.tint = false,
    this.big = true,
    this.onReplay,
    this.expand = false,
    this.editController,
    this.editFocusNode,
    this.onEditSubmitted,
    this.onEditChanged,
    this.emptyHint,
    this.onEdit,
    this.hintLocale,
    this.foreground,
  });

  final Color color;
  final String meta;
  final String text;
  final bool filled;
  final bool tint;
  final bool big;
  final VoidCallback? onReplay;
  final bool expand;

  /// When set, the card shows an inline, autofocused text field instead of
  /// static text — tap the card ([onEdit]) to type directly into it rather
  /// than opening a separate dialog.
  final TextEditingController? editController;

  /// Focus for the inline editor — the screen watches it to detect when the
  /// keyboard is dismissed (box closed) so it can commit the typed text.
  final FocusNode? editFocusNode;
  final ValueChanged<String>? onEditSubmitted;

  /// Fired on every keystroke while editing — drives live auto-translate.
  final ValueChanged<String>? onEditChanged;

  /// Shown in place of the default "…" placeholder while [text] is empty and
  /// not editing — e.g. "Tap to type".
  final String? emptyHint;

  /// Tapping anywhere on the card (when it's not already the active editor)
  /// starts editing THIS box — regardless of whether it's empty or shows a
  /// previous turn. Replay is a separate affordance (the speaker icon), so a
  /// plain tap always means "type here", never "play this".
  final VoidCallback? onEdit;

  /// Hints the on-screen keyboard to switch to this language's layout
  /// (`TextField.hintLocales`) — honored only if the user already has that
  /// language enabled as a keyboard.
  final Locale? hintLocale;

  /// Forces the meta label, body text, and speaker icon to this color instead
  /// of the accent — for screens that want white text on the dark surface.
  final Color? foreground;

  @override
  Widget build(BuildContext context) {
    final Color bg = filled
        ? color
        : tint
            ? color.withValues(alpha: 0.10)
            : T.surface;
    // Meta label + speaker icon: white on dark, accent on light (T.fg) so
    // they always contrast with the surface. [foreground] can still force a
    // specific color; filled cards keep white-on-color.
    final Color metaColor = foreground ??
        (filled ? Colors.white.withValues(alpha: 0.85) : T.fg(color));
    final Color textColor = filled ? Colors.white : (foreground ?? T.text);
    final bool editing = editController != null;
    final bool canReplay = !editing && onReplay != null && text.isNotEmpty;

    final Widget inner = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(meta.toUpperCase(),
                  style: TextStyle(
                      fontFamily: 'Manrope',
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.6,
                      color: metaColor)),
            ),
            // Replay lives ONLY on this icon (a 40x40 tap target) — the card
            // body's tap is reserved for editing, so a plain tap never plays.
            if (canReplay)
              InkWell(
                onTap: onReplay,
                borderRadius: BorderRadius.circular(20),
                child: SizedBox(
                  width: 40,
                  height: 40,
                  child: Center(
                    child: Icon(Icons.volume_up_rounded,
                        color: metaColor, size: 20),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        expand
            ? Expanded(
                child: SingleChildScrollView(child: _body(textColor)))
            : _body(textColor),
      ],
    );

    return InkWell(
      // Tapping the body always means "edit this box" (never replay) — the
      // speaker icon above handles replay. Null only while it's already the
      // active editor.
      onTap: editing ? null : onEdit,
      borderRadius: BorderRadius.circular(T.rCard),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(T.rCard),
          border: filled ? null : Border.all(color: color, width: 1.5),
        ),
        child: inner,
      ),
    );
  }

  Widget _body(Color textColor) {
    final TextStyle style = TextStyle(
        fontFamily: 'Manrope',
        fontSize: big ? 21 : 15,
        height: 1.35,
        fontWeight: big ? FontWeight.w700 : FontWeight.w600,
        color: textColor);
    if (editController != null) {
      return TextField(
        controller: editController,
        focusNode: editFocusNode,
        autofocus: true,
        minLines: 1,
        maxLines: 4,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.send,
        hintLocales: hintLocale == null ? null : [hintLocale!],
        style: style,
        cursorColor: textColor,
        onChanged: onEditChanged,
        onSubmitted: onEditSubmitted,
        decoration: InputDecoration(
          isDense: true,
          border: InputBorder.none,
          hintText: emptyHint,
          hintStyle: style.copyWith(color: textColor.withValues(alpha: 0.45)),
        ),
      );
    }
    if (text.isEmpty && emptyHint != null) {
      return Text(emptyHint!,
          style: style.copyWith(color: textColor.withValues(alpha: 0.45)));
    }
    return Text(text.isEmpty ? '…' : text, style: style);
  }
}

/// A segmented two-option toggle (e.g. Host / Join, Female / Male). The active
/// segment fills with [color].
class TakiSegmented extends StatelessWidget {
  const TakiSegmented({
    super.key,
    required this.color,
    required this.options,
    required this.selected,
    required this.onSelect,
  });

  final Color color;
  final List<String> options;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rPill),
        border: Border.all(color: color, width: 1.5),
      ),
      child: Row(
        children: [
          for (int i = 0; i < options.length; i++)
            Expanded(
              child: Material(
                color: i == selected ? color : Colors.transparent,
                borderRadius: BorderRadius.circular(T.rPill - 4),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => onSelect(i),
                  child: Container(
                    height: 40,
                    alignment: Alignment.center,
                    child: Text(options[i],
                        style: TextStyle(
                            fontFamily: 'Manrope',
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                            color: i == selected ? Colors.white : T.subtext)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// A single pill for a horizontal tab bar. Active = solid [color]; else surface.
class TakiTabPill extends StatelessWidget {
  const TakiTabPill({
    super.key,
    required this.label,
    required this.active,
    required this.color,
    required this.onTap,
  });

  final String label;
  final bool active;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Material(
        color: active ? color : T.surface,
        borderRadius: BorderRadius.circular(T.rPill),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(T.rPill),
              border: active ? null : Border.all(color: color, width: 1.5),
            ),
            child: Text(label,
                style: TextStyle(
                    fontFamily: 'Manrope',
                    fontWeight: FontWeight.w800,
                    fontSize: 14,
                    height: 1.1, // room for descenders (p/g/y) — don't clip
                    color: active ? Colors.white : T.subtext)),
          ),
        ),
      ),
    );
  }
}

/// The light Taki MULTI-select language sheet — pick a set (e.g. languages to
/// listen for). Returns the chosen codes, or null if dismissed.
Future<List<String>?> takiMultiLanguageSheet(
  BuildContext context, {
  required List<String> selected,
  String title = 'Languages',
  Color accent = T.indigo,
}) {
  final Set<String> chosen = selected.toSet();
  // Alphabetical by the name shown (localized to the current UI language).
  final List<AppLanguage> langs = kSupportedLanguages.toList()
    ..sort((a, b) => languageLabel(a.code)
        .toLowerCase()
        .compareTo(languageLabel(b.code).toLowerCase()));
  return showModalBottomSheet<List<String>>(
    context: context,
    backgroundColor: T.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(T.rSheet)),
    ),
    builder: (BuildContext ctx) {
      return StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setL) {
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.82),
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
                    padding: const EdgeInsets.fromLTRB(20, 12, 12, 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(title,
                              style: TextStyle(
                                  fontFamily: 'Sora',
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                  color: T.text)),
                        ),
                        TextButton(
                          onPressed: () =>
                              Navigator.pop(ctx, chosen.toList()..sort()),
                          child: Text('Done',
                              style: TextStyle(
                                  color: accent, fontWeight: FontWeight.w800)),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(20, 0, 20, 6),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text('None selected = any language',
                          style: TextStyle(color: T.subtext, fontSize: 12)),
                    ),
                  ),
                  Flexible(
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      itemCount: langs.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 6),
                      itemBuilder: (BuildContext c, int i) {
                        final AppLanguage l = langs[i];
                        final bool on = chosen.contains(l.code);
                        return Material(
                          color: on ? accent.withValues(alpha: 0.10) : T.surface,
                          borderRadius: BorderRadius.circular(T.rCard),
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () => setL(() {
                              if (on) {
                                chosen.remove(l.code);
                              } else {
                                chosen.add(l.code);
                              }
                            }),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 14),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(T.rCard),
                                border: Border.all(
                                    color: on
                                        ? accent.withValues(alpha: 0.55)
                                        : T.border),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(languageLabel(l.code),
                                            style: TextStyle(
                                                fontFamily: 'Sora',
                                                fontSize: 16,
                                                fontWeight: FontWeight.w700,
                                                color: T.text)),
                                        if (l.nativeName != languageLabel(l.code))
                                          Text(l.nativeName,
                                              style: TextStyle(
                                                  fontSize: 13,
                                                  color: T.subtext)),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                      on
                                          ? Icons.check_circle_rounded
                                          : Icons.circle_outlined,
                                      color: on ? accent : T.border,
                                      size: 24),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    },
  );
}

/// The light Taki language picker bottom sheet. Returns the chosen code or null.
/// [only] optionally restricts the list (e.g. languages with packs).
Future<String?> takiLanguageSheet(
  BuildContext context, {
  required String current,
  String title = 'Language',
  Color accent = T.indigo,
  Iterable<String>? only,
  List<MapEntry<String, String>> extraTop = const <MapEntry<String, String>>[],
  Entitlements? entitlements,
}) {
  // Languages the user does not own are shown but INERT — greyed, no tap, no
  // ripple. Deliberately still listed: seeing the full list is what tells a
  // traveller the app covers their destination. Hiding them would make the app
  // look like it only supports three languages.
  final Entitlements ent = entitlements ?? const Entitlements.everything();
  final List<AppLanguage> langs = kSupportedLanguages
      .where((l) => only == null || only.contains(l.code))
      .toList()
    // Alphabetical by the name shown (localized to the current UI language).
    ..sort((a, b) => languageLabel(a.code)
        .toLowerCase()
        .compareTo(languageLabel(b.code).toLowerCase()));
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: T.surface,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(T.rSheet)),
    ),
    builder: (BuildContext ctx) {
      // Search state lives here so the sheet can filter without a full widget.
      // 37 languages in one alphabetical scroll was the app's most-used control
      // and had no way to jump to one.
      String query = '';
      return StatefulBuilder(builder: (BuildContext ctx, StateSetter setSheet) {
      final String q = query.trim().toLowerCase();
      // Match the localized name, the native name, AND the code — so a Thai
      // speaker can type "ไทย", an English speaker "thai", either "th".
      final List<AppLanguage> shown = q.isEmpty
          ? langs
          : langs
              .where((l) =>
                  languageLabel(l.code).toLowerCase().contains(q) ||
                  l.nativeName.toLowerCase().contains(q) ||
                  l.name.toLowerCase().contains(q) ||
                  l.code.toLowerCase().startsWith(q))
              .toList();
      return SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
              maxHeight: MediaQuery.of(ctx).size.height * 0.78),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                    color: T.border, borderRadius: BorderRadius.circular(2)),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 12, 12, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(title,
                          style: TextStyle(
                              fontFamily: 'Sora',
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: T.text)),
                    ),
                    IconButton(
                      onPressed: () => Navigator.pop(ctx),
                      icon: Icon(Icons.close_rounded, color: T.subtext),
                    ),
                  ],
                ),
              ),
              // Search — only worth the space once the list is long enough to
              // scroll. Hidden for short filtered pickers (e.g. `only:` lists).
              if (langs.length > 8)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: TextField(
                    autofocus: false,
                    textInputAction: TextInputAction.search,
                    onChanged: (String v) => setSheet(() => query = v),
                    style: TextStyle(color: T.text, fontSize: 15),
                    decoration: InputDecoration(
                      isDense: true,
                      hintText: tr('picker_search'),
                      hintStyle: TextStyle(color: T.subtext, fontSize: 15),
                      prefixIcon:
                          Icon(Icons.search_rounded, color: T.subtext, size: 20),
                      filled: true,
                      fillColor: T.bg,
                      contentPadding:
                          const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(T.rCard),
                        borderSide: BorderSide(color: T.border),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(T.rCard),
                        borderSide: BorderSide(color: accent, width: 1.5),
                      ),
                    ),
                  ),
                ),
              if (shown.isEmpty && q.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 26),
                  child: Text(tr('picker_noMatch'),
                      style: TextStyle(color: T.subtext, fontSize: 14)),
                ),
              Flexible(
                child: ListView.separated(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  itemCount: (q.isEmpty ? extraTop.length : 0) + shown.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 6),
                  itemBuilder: (BuildContext c, int i) {
                    final int nTop = q.isEmpty ? extraTop.length : 0;
                    if (i < nTop) {
                      final MapEntry<String, String> e = extraTop[i];
                      final bool on = e.key == current;
                      return Material(
                        color: on ? accent.withValues(alpha: 0.10) : T.surface,
                        borderRadius: BorderRadius.circular(T.rCard),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => Navigator.pop(ctx, e.key),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 14),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(T.rCard),
                              border: Border.all(
                                  color: on
                                      ? accent.withValues(alpha: 0.55)
                                      : T.border),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(e.value,
                                      style: TextStyle(
                                          fontFamily: 'Sora',
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                          color: T.text)),
                                ),
                                if (on)
                                  Icon(Icons.check_circle_rounded,
                                      color: accent, size: 24),
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    final AppLanguage l = shown[i - nTop];
                    final bool on = l.code == current;
                    final bool locked = !ent.owns(l.code);
                    return Material(
                      color: locked
                          ? T.surface
                          : (on ? accent.withValues(alpha: 0.10) : T.surface),
                      borderRadius: BorderRadius.circular(T.rCard),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        // null onTap = no ripple and no selection, so a locked
                        // row cannot be chosen even by a double-tap race.
                        onTap: locked ? null : () => Navigator.pop(ctx, l.code),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 14),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(T.rCard),
                            border: Border.all(
                                color: on
                                    ? accent.withValues(alpha: 0.55)
                                    : T.border),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(languageLabel(l.code),
                                        style: TextStyle(
                                            fontFamily: 'Sora',
                                            fontSize: 16,
                                            fontWeight: FontWeight.w700,
                                            color: locked
                                                ? T.subtext.withValues(alpha: .45)
                                                : T.text)),
                                    if (l.nativeName != languageLabel(l.code))
                                      Text(l.nativeName,
                                          style: TextStyle(
                                              fontFamily: 'Manrope',
                                              fontSize: 13,
                                              color: locked
                                                  ? T.subtext.withValues(alpha: .35)
                                                  : T.subtext)),
                                  ],
                                ),
                              ),
                              if (locked)
                                Icon(Icons.lock_outline_rounded,
                                    color: T.subtext.withValues(alpha: .45),
                                    size: 20)
                              else if (on)
                                Icon(Icons.check_circle_rounded,
                                    color: accent, size: 24),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      );
      });
    },
  );
}

/// Ask the user for the 4-digit pairing code shown on [hostName]'s screen.
///
/// Returns the code, or null if they cancelled (in which case the caller must
/// NOT connect — joining and being silently refused is worse than not trying).
/// Shared by Phone Link and Seminar so the flow is identical in both.
Future<String?> askPairingCode(
    BuildContext context, String hostName, Color accent) async {
  final TextEditingController ctl = TextEditingController();
  final String? code = await showDialog<String>(
    context: context,
    builder: (BuildContext ctx) => AlertDialog(
      backgroundColor: T.surface,
      title: Text(tr('pl_enterCodeTitle'),
          style: TextStyle(color: T.text, fontWeight: FontWeight.w800)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(trv('pl_enterCodeBody', <String, String>{'name': hostName}),
              style: TextStyle(color: T.subtext, height: 1.4)),
          const SizedBox(height: 14),
          TextField(
            controller: ctl,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 4,
            textAlign: TextAlign.center,
            style: TextStyle(
                color: T.text,
                fontSize: 30,
                fontWeight: FontWeight.w800,
                letterSpacing: 8),
            decoration: InputDecoration(
              counterText: '',
              hintText: '0000',
              hintStyle: TextStyle(color: T.border, letterSpacing: 8),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(T.rCard),
                borderSide: BorderSide(color: T.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(T.rCard),
                borderSide: BorderSide(color: accent, width: 2),
              ),
            ),
            // Enter submits, so the whole flow is type-four-digits-and-go.
            onSubmitted: (String v) =>
                Navigator.pop(ctx, v.trim().length == 4 ? v.trim() : null),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: Text(tr('cancel'), style: TextStyle(color: T.subtext)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(
              ctx, ctl.text.trim().length == 4 ? ctl.text.trim() : null),
          child: Text(tr('pl_connect'),
              style: TextStyle(color: T.fg(accent), fontWeight: FontWeight.w800)),
        ),
      ],
    ),
  );
  ctl.dispose();
  return code;
}
