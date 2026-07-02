/// Quick Chat (take-turns) — two people share one phone, tapping turns. Wears the
/// indigo function color. Wires the [TurnMachine] to: a mini language switcher, a
/// live dual transcript (heard + translation), the RECORDING pill (COMPLIANCE —
/// visible whenever the mic captures), a guest-gender chip, and per-direction talk
/// buttons ("them" outlined, "you" filled). Tap a card to replay it.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../languages.dart';
import '../phrasebook/phrasebook.dart';
import '../phrasebook/thai_gender.dart';
import '../saved/conversation_saver.dart';
import '../saved/saved_store.dart';
import '../i18n/i18n.dart';
import '../taki.dart';
import '../turn/turn_machine.dart';
import '../turn/turn_state.dart';
import 'taki_ui.dart';

class TakeTurnsScreen extends StatefulWidget {
  const TakeTurnsScreen({
    super.key,
    required this.machine,
    required this.prefs,
    required this.phrasebook,
  });

  final TurnMachine machine;
  final AppPrefs prefs;
  final Phrasebook phrasebook;

  @override
  State<TakeTurnsScreen> createState() => _TakeTurnsScreenState();
}

class _TakeTurnsScreenState extends State<TakeTurnsScreen> {
  static final Color _c = takiFn('quickchat').base; // indigo
  TurnMachine get machine => widget.machine;
  SavedStore? _saved;

  /// Which language is being typed inline into its meta card (null = neither).
  String? _typingLang;
  final TextEditingController _typeCtl = TextEditingController();

  /// Live translation preview shown in the OTHER card while typing — updated
  /// on a short debounce; the actual turn (history + auto-speak) only commits
  /// after a longer pause (or the keyboard's send action). Never requires Enter.
  String _livePreview = '';
  Timer? _previewTimer;
  Timer? _commitTimer;
  static const Duration _previewDebounce = Duration(milliseconds: 350);
  static const Duration _commitDebounce = Duration(milliseconds: 1300);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => machine.prepareSession());
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    _commitTimer?.cancel();
    _typeCtl.dispose();
    super.dispose();
  }

  Future<void> _pickLanguage(
      {required String title,
      required String current,
      required void Function(String) onPick}) async {
    final String? selected = await takiLanguageSheet(context,
        current: current, title: title, accent: _c);
    if (selected != null) onPick(selected);
  }

  /// Offline / no-mic fallback: tap either meta card (while empty and idle)
  /// to type directly into it instead of speaking — no separate dialog.
  void _startTyping(String lang) {
    _previewTimer?.cancel();
    _commitTimer?.cancel();
    _typeCtl.clear();
    setState(() {
      _typingLang = lang;
      _livePreview = '';
    });
  }

  /// Auto-translate as you type: a short debounce updates the live preview in
  /// the other card; a longer pause commits the turn (history + auto-speak) —
  /// no Enter/Send required, though the keyboard's send action still commits
  /// immediately for anyone who wants to.
  void _onTypingChanged(String srcLang, String otherLang, String value) {
    _previewTimer?.cancel();
    _commitTimer?.cancel();
    final String text = value.trim();
    if (text.isEmpty) {
      setState(() => _livePreview = '');
    } else {
      _previewTimer = Timer(_previewDebounce, () async {
        final String out = await machine.previewTranslate(text, srcLang, otherLang);
        if (mounted && _typingLang == srcLang) setState(() => _livePreview = out);
      });
      _commitTimer = Timer(_commitDebounce, () {
        if (mounted && _typingLang == srcLang) _submitTyped(srcLang, value);
      });
    }
  }

  Future<void> _submitTyped(String lang, String text) async {
    _previewTimer?.cancel();
    _commitTimer?.cancel();
    final String t = text.trim();
    setState(() {
      _typingLang = null;
      _livePreview = '';
    });
    if (t.isEmpty) return;
    await machine.submitTyped(
      lang == machine.myLang
          ? TurnDirection.mineToTheirs
          : TurnDirection.theirsToMine,
      t,
    );
  }

  Future<void> _saveTranscript() async {
    if (machine.history.isEmpty) return;
    _saved ??= await SavedStore.load();
    if (!mounted) return;
    final bool ok = await saveConversationWithDetails(
      context,
      _saved!,
      kind: 'Quick Chat',
      langs:
          '${languageName(machine.myLang)} ⇄ ${languageName(machine.theirLang)}',
      lines: List<Map<String, dynamic>>.from(machine.history),
    );
    if (ok && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(tr('qc_transcriptSaved'))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: machine,
      builder: (context, _) {
        final bool idle = machine.state == TurnState.idle;
        final String srcLang = machine.currentTurn?.sourceLang ?? machine.myLang;
        final String tgtLang = machine.currentTurn?.targetLang ?? machine.theirLang;
        final bool editingSrc = idle && _typingLang == srcLang;
        final bool editingTgt = idle && _typingLang == tgtLang;
        // While one card is being typed into, the OTHER shows the live,
        // debounced preview instead of the last committed turn's text.
        final String srcDisplay =
            editingTgt && _livePreview.isNotEmpty ? _livePreview : machine.sourceText;
        final String tgtDisplay =
            editingSrc && _livePreview.isNotEmpty ? _livePreview : machine.targetText;

        final Widget srcCard = Expanded(
          child: TakiMetaCard(
            color: _c,
            meta: trv('qc_heard', {'lang': languageName(srcLang)}),
            text: srcDisplay,
            expand: true,
            onReplay: () => machine.replay(srcDisplay, srcLang),
            editController: editingSrc ? _typeCtl : null,
            onEditChanged: (String v) => _onTypingChanged(srcLang, tgtLang, v),
            onEditSubmitted: (String v) => _submitTyped(srcLang, v),
            // Phrased in THIS card's own language, not the owner's UI
            // language — the guest's box should read "Tap to type" in Thai.
            emptyHint: idle ? I18n.trIn('qc_tapToType', srcLang) : null,
            onTapEmpty: idle && _typingLang == null
                ? () => _startTyping(srcLang)
                : null,
            hintLocale: localeFor(srcLang),
            onTypeNew: idle && _typingLang == null
                ? () => _startTyping(srcLang)
                : null,
          ),
        );
        final Widget tgtCard = Expanded(
          child: TakiMetaCard(
            color: _c,
            tint: true,
            meta: trv('qc_translation', {'lang': languageName(tgtLang)}),
            text: tgtDisplay,
            expand: true,
            onReplay: () => machine.replay(tgtDisplay, tgtLang),
            editController: editingTgt ? _typeCtl : null,
            onEditChanged: (String v) => _onTypingChanged(tgtLang, srcLang, v),
            onEditSubmitted: (String v) => _submitTyped(tgtLang, v),
            emptyHint: idle ? I18n.trIn('qc_tapToType', tgtLang) : null,
            onTapEmpty: idle && _typingLang == null
                ? () => _startTyping(tgtLang)
                : null,
            hintLocale: localeFor(tgtLang),
            onTypeNew: idle && _typingLang == null
                ? () => _startTyping(tgtLang)
                : null,
          ),
        );
        // Whichever card is being edited renders FIRST (top) so it's always
        // clear of the keyboard and never resizes — the keyboard (we disable
        // Scaffold's own resize below) just overlaps the OTHER, inactive card
        // instead of squeezing both.
        final List<Widget> cardOrder = _typingLang == tgtLang
            ? [tgtCard, const SizedBox(height: 12), srcCard]
            : [srcCard, const SizedBox(height: 12), tgtCard];

        return TakiFrame(
          color: _c,
          title: tr('fn_quickchat'),
          trailing: _GuestGender(machine: machine),
          resizeToAvoidBottomInset: _typingLang == null,
          body: machine.state == TurnState.preparing
              ? const _PreparingView()
              : Column(
                  children: [
                    TakiLangBar(
                      left: languageName(machine.theirLang),
                      right: languageName(machine.myLang),
                      color: _c,
                      onTapLeft: idle
                          ? () => _pickLanguage(
                              title: tr('qc_theirLanguage'),
                              current: machine.theirLang,
                              onPick: machine.setTheirLang)
                          : null,
                      onTapRight: idle
                          ? () => _pickLanguage(
                              title: tr('qc_yourLanguage'),
                              current: machine.myLang,
                              onPick: machine.setMyLang)
                          : null,
                      onSwap: idle ? machine.swapLanguages : null,
                    ),
                    SizedBox(
                      height: 34,
                      child: Center(
                        child: machine.isRecording
                            ? const RecordingPill()
                            : const SizedBox.shrink(),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                        child: Column(
                          children: cardOrder,
                        ),
                      ),
                    ),
                    if (machine.errorMessage != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 2),
                        child: Text(machine.errorMessage!,
                            style: const TextStyle(color: T.recText)),
                      ),
                    if (idle && machine.history.isNotEmpty)
                      TextButton.icon(
                        onPressed: _saveTranscript,
                        icon: Icon(Icons.bookmark_add_outlined,
                            color: _c, size: 22),
                        label: Text(tr('save'),
                            style: TextStyle(
                                color: _c,
                                fontSize: 15,
                                fontWeight: FontWeight.w700)),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                      child: _TalkButtons(machine: machine, color: _c),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

/// Guest (partner) gender chip in the header — tap to toggle who you're talking TO.
class _GuestGender extends StatelessWidget {
  const _GuestGender({required this.machine});
  final TurnMachine machine;

  @override
  Widget build(BuildContext context) {
    final bool female = machine.partnerGender == Gender.female;
    final Color c = takiFn('quickchat').base;
    final Color on = T.on(c);
    return Material(
      color: c.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () =>
            machine.setPartnerGender(female ? Gender.male : Gender.female),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(female ? Icons.female_rounded : Icons.male_rounded,
                  size: 18, color: on),
              const SizedBox(width: 4),
              Text(tr('qc_guest'),
                  style: TextStyle(
                      color: on,
                      fontFamily: 'Manrope',
                      fontSize: 13,
                      fontWeight: FontWeight.w800)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Two talk buttons (per-direction). "Them" outlined, "you" filled. Capturing →
/// a single Stop button.
class _TalkButtons extends StatelessWidget {
  const _TalkButtons({required this.machine, required this.color});
  final TurnMachine machine;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final bool idle = machine.state == TurnState.idle;
    final bool capturing = machine.state == TurnState.capturing;

    if (capturing) {
      return TakiButton(
        color: T.recDot,
        icon: Icons.stop_rounded,
        label: tr('qc_stopAndTranslate'),
        onTap: machine.endTurn,
      );
    }

    return Row(
      children: [
        Expanded(
          child: TakiButton(
            color: color,
            filled: false,
            icon: Icons.mic_rounded,
            label: languageNativeName(machine.theirLang),
            onTap:
                idle ? () => machine.startTurn(TurnDirection.theirsToMine) : null,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: TakiButton(
            color: color,
            icon: Icons.mic_rounded,
            label: languageNativeName(machine.myLang),
            onTap:
                idle ? () => machine.startTurn(TurnDirection.mineToTheirs) : null,
          ),
        ),
      ],
    );
  }
}

/// Shown during one-time on-device model setup.
class _PreparingView extends StatelessWidget {
  const _PreparingView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: takiFn('quickchat').base),
          const SizedBox(height: 16),
          Text(tr('qc_preparingOfflineLanguages'),
              style: TextStyle(color: T.text, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(tr('qc_oneTimeDownload'),
              style: TextStyle(fontSize: 12, color: T.subtext)),
        ],
      ),
    );
  }
}
