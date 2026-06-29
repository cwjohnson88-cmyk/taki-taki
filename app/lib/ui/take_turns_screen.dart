/// Talk (take-turns) — two people share one phone, tapping turns. Styled to the
/// Kalam look. Wires the [TurnMachine] to: a language switcher, a live dual
/// transcript (heard + translation), a recording indicator (COMPLIANCE — visible
/// whenever the mic captures), a guest-gender toggle, and per-direction talk
/// buttons. Owner gender + other modes live elsewhere (Settings / the hub).
library;

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../brand.dart';
import '../languages.dart';
import '../phrasebook/phrasebook.dart';
import '../phrasebook/thai_gender.dart';
import '../saved/conversation_saver.dart';
import '../saved/saved_store.dart';
import '../turn/turn_machine.dart';
import '../turn/turn_state.dart';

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
  TurnMachine get machine => widget.machine;
  SavedStore? _saved;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => machine.prepareSession());
  }

  /// Offline / no-mic fallback: type a message, pick which language it's in, and
  /// it translates + speaks the same as a spoken turn.
  Future<void> _typeMessage() async {
    final TextEditingController ctl = TextEditingController();
    bool mine = true; // typing in my language → translate to theirs
    final String? text = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => StatefulBuilder(
        builder: (BuildContext ctx, void Function(void Function()) setL) {
          Widget pick(String label, bool active, VoidCallback onTap) => Expanded(
                child: InkWell(
                  onTap: onTap,
                  borderRadius: BorderRadius.circular(K.rPill),
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 3),
                    padding: const EdgeInsets.symmetric(vertical: 9),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: active ? K.gold : Colors.transparent,
                      borderRadius: BorderRadius.circular(K.rPill),
                      border: Border.all(color: K.gold, width: K.boxBorder),
                    ),
                    child: Text(label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: active ? K.navy : K.creamMuted,
                            fontSize: 14,
                            fontWeight: FontWeight.w700)),
                  ),
                ),
              );
          return AlertDialog(
            backgroundColor: K.cream,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(K.rBox),
              side: const BorderSide(color: K.gold, width: K.boxBorder),
            ),
            title: const Text('Type a message',
                style: TextStyle(color: K.navy, fontWeight: FontWeight.w700)),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(children: [
                  pick(languageName(machine.myLang), mine,
                      () => setL(() => mine = true)),
                  pick(languageName(machine.theirLang), !mine,
                      () => setL(() => mine = false)),
                ]),
                const SizedBox(height: 12),
                TextField(
                  controller: ctl,
                  autofocus: true,
                  minLines: 1,
                  maxLines: 4,
                  textCapitalization: TextCapitalization.sentences,
                  style: const TextStyle(color: K.navy),
                  onSubmitted: (String v) => Navigator.pop(ctx, v.trim()),
                  decoration: InputDecoration(
                    hintText: 'Type here…',
                    hintStyle: const TextStyle(color: K.creamMuted),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(K.rBox),
                        borderSide: const BorderSide(color: K.gold)),
                    focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(K.rBox),
                        borderSide: const BorderSide(color: K.blue, width: 2)),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel',
                    style: TextStyle(color: K.navyMuted)),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, ctl.text.trim()),
                child: const Text('Send',
                    style:
                        TextStyle(color: K.blue, fontWeight: FontWeight.w700)),
              ),
            ],
          );
        },
      ),
    );
    if (text == null || text.isEmpty) return;
    await machine.submitTyped(
      mine ? TurnDirection.mineToTheirs : TurnDirection.theirsToMine,
      text,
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
          .showSnackBar(const SnackBar(content: Text('Transcript saved')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: machine,
      builder: (context, _) {
        final bool idle = machine.state == TurnState.idle;
        return KFrame(
          title: 'Quick Chat',
          onBack: () => Navigator.of(context).pop(),
          trailing: _GuestGender(machine: machine),
          body: machine.state == TurnState.preparing
              ? const _PreparingView()
              : Column(
                  children: [
                    KLangBar(
                      left: languageName(machine.myLang),
                      right: languageName(machine.theirLang),
                      onTapLeft: idle
                          ? () => _pickLanguage(context,
                              title: 'Your language',
                              current: machine.myLang,
                              onPick: machine.setMyLang)
                          : null,
                      onTapRight: idle
                          ? () => _pickLanguage(context,
                              title: 'Their language',
                              current: machine.theirLang,
                              onPick: machine.setTheirLang)
                          : null,
                      onSwap: idle ? machine.swapLanguages : null,
                    ),
                    _RecordingIndicator(isRecording: machine.isRecording),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 4, 14, 4),
                        child: _DualTranscript(
                          sourceLabel: languageName(
                              machine.currentTurn?.sourceLang ?? machine.myLang),
                          targetLabel: languageName(
                              machine.currentTurn?.targetLang ?? machine.theirLang),
                          sourceText: machine.sourceText,
                          targetText: machine.targetText,
                          onReplaySource: () => machine.replay(machine.sourceText,
                              machine.currentTurn?.sourceLang ?? machine.myLang),
                          onReplayTarget: () => machine.replay(machine.targetText,
                              machine.currentTurn?.targetLang ??
                                  machine.theirLang),
                        ),
                      ),
                    ),
                    if (machine.errorMessage != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                        child: Text(machine.errorMessage!,
                            style: const TextStyle(color: K.stop)),
                      ),
                    if (idle && machine.history.isNotEmpty)
                      Align(
                        alignment: Alignment.centerRight,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 0, 8, 0),
                          child: TextButton.icon(
                            onPressed: _saveTranscript,
                            icon: const Icon(Icons.bookmark_add_outlined,
                                color: K.gold, size: 24),
                            label: const Text('Save transcript',
                                style: TextStyle(
                                    color: K.gold,
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600)),
                          ),
                        ),
                      ),
                    Center(
                      child: TextButton.icon(
                        onPressed: idle ? _typeMessage : null,
                        icon: const Icon(Icons.keyboard, color: K.gold, size: 22),
                        label: const Text('Type instead',
                            style: TextStyle(
                                color: K.gold,
                                fontSize: 15,
                                fontWeight: FontWeight.w600)),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                      child: _TalkButtons(machine: machine),
                    ),
                  ],
                ),
        );
      },
    );
  }
}

/// Guest (partner) gender toggle for the header corner — man | woman. Owner's
/// gender lives in Settings; this sets who you're talking TO for a quick encounter.
class _GuestGender extends StatelessWidget {
  const _GuestGender({required this.machine});
  final TurnMachine machine;

  @override
  Widget build(BuildContext context) {
    final bool female = machine.partnerGender == Gender.female;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('GUEST',
            style: TextStyle(color: K.gold, fontSize: 9, letterSpacing: 0.5)),
        const SizedBox(height: 2),
        InkWell(
          onTap: () => machine
              .setPartnerGender(female ? Gender.male : Gender.female),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: K.gold,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: K.gold, width: 2),
            ),
            child: Icon(female ? Icons.female : Icons.male,
                size: 34, color: K.blue),
          ),
        ),
      ],
    );
  }
}

/// Bottom-sheet language picker.
Future<void> _pickLanguage(
  BuildContext context, {
  required String title,
  required String current,
  required void Function(String) onPick,
}) async {
  final String? selected =
      await kLanguageSheet(context, current: current, title: title);
  if (selected != null) onPick(selected);
}

/// COMPLIANCE: visible whenever the mic is capturing.
class _RecordingIndicator extends StatelessWidget {
  const _RecordingIndicator({required this.isRecording});
  final bool isRecording;

  @override
  Widget build(BuildContext context) {
    if (!isRecording) return const SizedBox(height: 22);
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.fiber_manual_record, color: K.stop, size: 13),
          SizedBox(width: 6),
          Text('Recording', style: TextStyle(color: K.stop, fontSize: 13)),
        ],
      ),
    );
  }
}

class _DualTranscript extends StatelessWidget {
  const _DualTranscript({
    required this.sourceLabel,
    required this.targetLabel,
    required this.sourceText,
    required this.targetText,
    this.onReplaySource,
    this.onReplayTarget,
  });
  final String sourceLabel;
  final String targetLabel;
  final String sourceText;
  final String targetText;
  final VoidCallback? onReplaySource;
  final VoidCallback? onReplayTarget;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(
            child: _Pane(
                label: 'Heard · $sourceLabel',
                text: sourceText,
                mine: true,
                onReplay: onReplaySource)),
        const SizedBox(height: 12),
        Expanded(
            child: _Pane(
                label: 'Translation · $targetLabel',
                text: targetText,
                mine: false,
                onReplay: onReplayTarget)),
      ],
    );
  }
}

class _Pane extends StatelessWidget {
  const _Pane(
      {required this.label,
      required this.text,
      required this.mine,
      this.onReplay});
  final String label;
  final String text;
  final bool mine;
  final VoidCallback? onReplay;

  @override
  Widget build(BuildContext context) {
    final bool canReplay = onReplay != null && text.isNotEmpty;
    return InkWell(
      onTap: canReplay ? onReplay : null,
      borderRadius: BorderRadius.circular(K.rBox),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: mine ? K.blue : K.cream,
          borderRadius: BorderRadius.circular(K.rBox),
          border: Border.all(color: K.gold, width: K.boxBorder),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(label,
                      style: TextStyle(
                          color:
                              mine ? const Color(0xFFE3D4A6) : K.creamMuted,
                          fontSize: 14,
                          fontWeight: FontWeight.w600)),
                ),
                if (canReplay)
                  Icon(Icons.volume_up,
                      color: mine ? const Color(0xFFE3D4A6) : K.blue, size: 20),
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              child: SingleChildScrollView(
                child: Text(text.isEmpty ? '…' : text,
                    style: TextStyle(
                        color: mine ? K.cream : K.navy,
                        fontSize: 20,
                        fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Two talk buttons (per-direction). Capturing → a single Stop button.
class _TalkButtons extends StatelessWidget {
  const _TalkButtons({required this.machine});
  final TurnMachine machine;

  @override
  Widget build(BuildContext context) {
    final bool idle = machine.state == TurnState.idle;
    final bool capturing = machine.state == TurnState.capturing;

    if (capturing) {
      return KActionButton(
        icon: Icons.stop,
        iconColor: K.stop,
        label: 'Stop & translate',
        onTap: machine.endTurn,
      );
    }

    return Row(
      children: [
        Expanded(
          child: KActionButton(
            icon: Icons.mic,
            label: languageNativeName(machine.myLang),
            onTap: idle
                ? () => machine.startTurn(TurnDirection.mineToTheirs)
                : null,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: KActionButton(
            icon: Icons.mic,
            label: languageNativeName(machine.theirLang),
            onTap: idle
                ? () => machine.startTurn(TurnDirection.theirsToMine)
                : null,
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
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(color: K.gold),
          SizedBox(height: 16),
          Text('Preparing offline languages…', style: TextStyle(color: K.cream)),
          SizedBox(height: 4),
          Text('One-time download. Works offline afterward.',
              style: TextStyle(fontSize: 12, color: K.navyMuted)),
        ],
      ),
    );
  }
}
