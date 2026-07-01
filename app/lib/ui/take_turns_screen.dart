/// Quick Chat (take-turns) — two people share one phone, tapping turns. Wears the
/// indigo function color. Wires the [TurnMachine] to: a mini language switcher, a
/// live dual transcript (heard + translation), the RECORDING pill (COMPLIANCE —
/// visible whenever the mic captures), a guest-gender chip, and per-direction talk
/// buttons ("them" outlined, "you" filled). Tap a card to replay it.
library;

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => machine.prepareSession());
  }

  @override
  void dispose() {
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
    _typeCtl.clear();
    setState(() => _typingLang = lang);
  }

  Future<void> _submitTyped(String lang, String text) async {
    setState(() => _typingLang = null);
    final String t = text.trim();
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
        return TakiFrame(
          color: _c,
          title: tr('fn_quickchat'),
          trailing: _GuestGender(machine: machine),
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
                          children: [
                            Expanded(
                              child: TakiMetaCard(
                                color: _c,
                                meta: trv('qc_heard',
                                    {'lang': languageName(srcLang)}),
                                text: machine.sourceText,
                                expand: true,
                                onReplay: () =>
                                    machine.replay(machine.sourceText, srcLang),
                                editController:
                                    idle && _typingLang == srcLang
                                        ? _typeCtl
                                        : null,
                                onEditSubmitted: (String v) =>
                                    _submitTyped(srcLang, v),
                                emptyHint: idle ? tr('qc_tapToType') : null,
                                onTapEmpty:
                                    idle ? () => _startTyping(srcLang) : null,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Expanded(
                              child: TakiMetaCard(
                                color: _c,
                                tint: true,
                                meta: trv('qc_translation',
                                    {'lang': languageName(tgtLang)}),
                                text: machine.targetText,
                                expand: true,
                                onReplay: () =>
                                    machine.replay(machine.targetText, tgtLang),
                                editController:
                                    idle && _typingLang == tgtLang
                                        ? _typeCtl
                                        : null,
                                onEditSubmitted: (String v) =>
                                    _submitTyped(tgtLang, v),
                                emptyHint: idle ? tr('qc_tapToType') : null,
                                onTapEmpty:
                                    idle ? () => _startTyping(tgtLang) : null,
                              ),
                            ),
                          ],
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
