/// Quick Chat (take-turns) — two people share one phone, tapping turns. Wears the
/// indigo function color. Wires the [TurnMachine] to: a mini language switcher, a
/// live dual transcript (heard + translation), the RECORDING pill (COMPLIANCE —
/// visible whenever the mic captures), a guest-gender chip, and two filled
/// per-direction talk buttons. Tap a card to type into it.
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

  /// The text that was loaded into [_typeCtl] when editing began — used to tell
  /// whether the user actually changed anything, so switching away from an
  /// untouched box doesn't needlessly re-commit/re-speak it.
  String _loadedText = '';

  /// Live translation preview shown in the OTHER card while typing — updated
  /// on a short debounce. The actual turn (history + auto-speak) only commits
  /// when the box is CLOSED (keyboard dismissed / send / switching boxes) —
  /// never on a timer, so the box can't collapse out from under you mid-word.
  String _livePreview = '';
  Timer? _previewTimer;
  static const Duration _previewDebounce = Duration(milliseconds: 350);

  /// Focus for the active box's field. When it loses focus (keyboard dismissed
  /// / tapped away), that's the "closed the box" signal → commit + exit.
  final FocusNode _typeFocus = FocusNode();

  /// True during a programmatic box switch so the transient focus drop between
  /// the old field and the new (autofocused) field doesn't fire a spurious
  /// commit/exit through the focus listener.
  bool _switching = false;

  @override
  void initState() {
    super.initState();
    _typeFocus.addListener(_onFocusChange);
    // The TurnMachine is app-scoped and outlives this screen, so its transcript
    // carries over from previous visits (and previous LANGUAGE PAIRS). "Save
    // transcript" then silently saved an unrelated older conversation — start
    // each visit clean.
    machine.clearHistory();
    WidgetsBinding.instance.addPostFrameCallback((_) => machine.prepareSession());
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    // CANCEL THE LIVE TURN. The machine is app-scoped, so without this a turn
    // that was capturing when the user pressed Back kept the mic open on the
    // home hub — with no recording indicator visible (a compliance violation)
    // — and then spoke the translation aloud on whatever screen they'd moved to.
    machine.cancel();
    _typeFocus.removeListener(_onFocusChange);
    _typeFocus.dispose();
    _typeCtl.dispose();
    super.dispose();
  }

  /// Keyboard dismissed / focus left the field while a box was being edited →
  /// treat that as "closed the box": commit whatever's there and exit editing.
  void _onFocusChange() {
    if (_switching || _typeFocus.hasFocus || _typingLang == null) return;
    _finishTyping(_typingLang!, _typeCtl.text);
  }

  Future<void> _pickLanguage(
      {required String title,
      required String current,
      required void Function(String) onPick}) async {
    final String? selected = await takiLanguageSheet(context,
        current: current, title: title, accent: _c);
    if (selected != null) onPick(selected);
  }

  /// Tap a box to type directly into it (in that box's language). [current] is
  /// the box's existing text, loaded into the field so it can be edited or
  /// deleted. Switching to the OTHER box commits any *changed* text from the
  /// box being left (fire and forget) — it never blocks or discards the switch,
  /// and the boxes themselves never move.
  void _startTyping(String lang, String current) {
    if (_typingLang == lang) return; // already the active box
    _previewTimer?.cancel();
    final String pending = _typeCtl.text.trim();
    final String? leaving = _typingLang;
    // Only push the box we're leaving if the user actually edited it.
    if (leaving != null &&
        pending.isNotEmpty &&
        pending != _loadedText.trim()) {
      _commitText(leaving, pending); // doesn't touch _typingLang — set below.
    }
    _loadedText = current;
    _typeCtl.text = current;
    _typeCtl.selection =
        TextSelection.collapsed(offset: current.length); // cursor at end
    // Suppress the focus listener during the field swap between the two cards.
    _switching = true;
    setState(() {
      _typingLang = lang;
      _livePreview = '';
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _switching = false);
  }

  /// Translate-as-you-type: a short debounce refreshes the live preview in the
  /// other card. It does NOT commit — committing happens only when the box is
  /// closed (see [_onFocusChange] / [_finishTyping]).
  void _onTypingChanged(String srcLang, String otherLang, String value) {
    _previewTimer?.cancel();
    final String text = value.trim();
    if (text.isEmpty) {
      setState(() => _livePreview = '');
    } else {
      _previewTimer = Timer(_previewDebounce, () async {
        final String out = await machine.previewTranslate(text, srcLang, otherLang);
        if (mounted && _typingLang == srcLang) setState(() => _livePreview = out);
      });
    }
  }

  /// The box was closed (keyboard dismissed, or the send action fired) — exit
  /// its editing UI and commit whatever was typed.
  void _finishTyping(String lang, String text) {
    _previewTimer?.cancel();
    if (_typingLang == lang) {
      setState(() {
        _typingLang = null;
        _livePreview = '';
      });
    }
    // Only commit (which re-translates AND speaks the turn) if the user actually
    // CHANGED the text. Opening a box and closing it again — e.g. clicking the
    // card, then clicking off it — must not re-submit and re-speak the existing
    // line. That was the "click the field again and it plays" bug.
    if (text.trim() != _loadedText.trim()) {
      _commitText(lang, text);
    }
  }

  Future<void> _commitText(String lang, String text) async {
    final String t = text.trim();
    if (t.isEmpty) return;
    // The machine may still be finishing a PREVIOUS commit (e.g. the box the
    // user just switched away from) — wait for idle instead of letting
    // submitTyped's own idle guard silently drop this one.
    if (machine.state != TurnState.idle) {
      final Completer<void> idle = Completer<void>();
      void onChange() {
        if (machine.state == TurnState.idle && !idle.isCompleted) {
          idle.complete();
        }
      }

      machine.addListener(onChange);
      await idle.future
          .timeout(const Duration(seconds: 6), onTimeout: () {})
          .whenComplete(() => machine.removeListener(onChange));
    }
    if (!mounted) return;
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
          '${languageLabel(machine.myLang)} ⇄ ${languageLabel(machine.theirLang)}',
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
        // Gates the language bar / swap / save-transcript actions below — a
        // real live-turn state check (unrelated to the typing-session gating
        // just below, which intentionally does NOT require full idle).
        final bool idle = machine.state == TurnState.idle;
        final String srcLang = machine.currentTurn?.sourceLang ?? machine.myLang;
        final String tgtLang = machine.currentTurn?.targetLang ?? machine.theirLang;
        // Editing UI tracks the LOCAL typing session, not machine.state — a
        // previous box's commit may still be finishing (translating/speaking)
        // in the background while the user has already switched to type into
        // the other box, and that switch must never be blocked or reverted.
        final bool editingSrc = _typingLang == srcLang;
        final bool editingTgt = _typingLang == tgtLang;
        // Only an actual live voice capture blocks starting to type — typing
        // is fine to start while a PREVIOUS text turn is still translating/
        // speaking in the background (that commit finishes independently).
        final bool canStartTyping = machine.state != TurnState.capturing;
        // While one card is being typed into, the OTHER shows the live,
        // debounced preview instead of the last committed turn's text.
        final String srcDisplay =
            editingTgt && _livePreview.isNotEmpty ? _livePreview : machine.sourceText;
        final String tgtDisplay =
            editingSrc && _livePreview.isNotEmpty ? _livePreview : machine.targetText;

        final Widget srcCard = Expanded(
          child: TakiMetaCard(
            color: _c,
            meta: trv('qc_heard', {'lang': languageLabel(srcLang)}),
            text: srcDisplay,
            expand: true,
            onReplay: () => machine.replay(srcDisplay, srcLang),
            editController: editingSrc ? _typeCtl : null,
            editFocusNode: editingSrc ? _typeFocus : null,
            onEditChanged: (String v) => _onTypingChanged(srcLang, tgtLang, v),
            onEditSubmitted: (String v) => _finishTyping(srcLang, v),
            // Phrased in THIS card's own language, not the owner's UI
            // language — the guest's box should read "Tap to type" in Thai.
            emptyHint: I18n.trIn('qc_tapToType', srcLang),
            // Tap loads whatever's shown so it can be edited/deleted.
            onEdit: canStartTyping && !editingSrc
                ? () => _startTyping(srcLang, srcDisplay)
                : null,
            hintLocale: localeFor(srcLang),
          ),
        );
        final Widget tgtCard = Expanded(
          child: TakiMetaCard(
            color: _c,
            tint: true,
            meta: trv('qc_translation', {'lang': languageLabel(tgtLang)}),
            text: tgtDisplay,
            expand: true,
            onReplay: () => machine.replay(tgtDisplay, tgtLang),
            editController: editingTgt ? _typeCtl : null,
            editFocusNode: editingTgt ? _typeFocus : null,
            onEditChanged: (String v) => _onTypingChanged(tgtLang, srcLang, v),
            onEditSubmitted: (String v) => _finishTyping(tgtLang, v),
            emptyHint: I18n.trIn('qc_tapToType', tgtLang),
            onEdit: canStartTyping && !editingTgt
                ? () => _startTyping(tgtLang, tgtDisplay)
                : null,
            hintLocale: localeFor(tgtLang),
          ),
        );
        // Fixed order — the boxes NEVER move. "Heard" (your side) always on
        // top, "Translation" always on the bottom, whichever one is being
        // typed into.
        final List<Widget> cardOrder = [
          srcCard,
          const SizedBox(height: 12),
          tgtCard,
        ];

        return TakiFrame(
          color: _c,
          wide: true,
          title: tr('fn_quickchat'),
          trailing: _GuestGender(machine: machine),
          // Don't shrink the boxes when the keyboard opens — they keep their
          // size and the keyboard simply overlays the lower area.
          resizeToAvoidBottomInset: _typingLang == null,
          body: machine.state == TurnState.preparing
              ? const _PreparingView()
              : Column(
                  children: [
                    TakiLangBar(
                      left: languageLabel(machine.theirLang),
                      right: languageLabel(machine.myLang),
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
                            color: T.text, size: 22),
                        label: Text(tr('save'),
                            style: TextStyle(
                                color: T.text,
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
