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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => machine.prepareSession());
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: machine,
      builder: (context, _) {
        final bool idle = machine.state == TurnState.idle;
        return KFrame(
          title: 'Talk',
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
                        ),
                      ),
                    ),
                    if (machine.errorMessage != null)
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                        child: Text(machine.errorMessage!,
                            style: const TextStyle(color: K.stop)),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 14),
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
    Widget seg(Gender g, IconData icon) {
      final bool active = machine.partnerGender == g;
      return InkWell(
        onTap: () => machine.setPartnerGender(g),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
          color: active ? K.gold : K.navy,
          child: Icon(icon,
              size: 18, color: active ? K.navy : K.navyMuted),
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Text('GUEST',
            style: TextStyle(color: K.gold, fontSize: 9, letterSpacing: 0.5)),
        const SizedBox(height: 2),
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: K.gold, width: 2),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              seg(Gender.male, Icons.male),
              seg(Gender.female, Icons.female),
            ]),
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
  final String? selected = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: K.navy,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(title,
                style: const TextStyle(color: K.gold, fontSize: 16)),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final AppLanguage lang in kSupportedLanguages)
                  ListTile(
                    title: Text(lang.name, style: const TextStyle(color: K.cream)),
                    trailing: lang.code == current
                        ? const Icon(Icons.check, color: K.gold)
                        : null,
                    onTap: () => Navigator.pop(ctx, lang.code),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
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
  });
  final String sourceLabel;
  final String targetLabel;
  final String sourceText;
  final String targetText;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Expanded(child: _Pane(label: 'Heard · $sourceLabel', text: sourceText, mine: true)),
        const SizedBox(height: 12),
        Expanded(child: _Pane(label: 'Translation · $targetLabel', text: targetText, mine: false)),
      ],
    );
  }
}

class _Pane extends StatelessWidget {
  const _Pane({required this.label, required this.text, required this.mine});
  final String label;
  final String text;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    return Container(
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
          Text(label,
              style: TextStyle(
                  color: mine ? const Color(0xFFD8C79A) : K.creamMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Expanded(
            child: SingleChildScrollView(
              child: Text(text.isEmpty ? '…' : text,
                  style: TextStyle(
                      color: mine ? K.cream : K.navy,
                      fontSize: 19,
                      fontWeight: FontWeight.w600)),
            ),
          ),
        ],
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
            label: languageName(machine.myLang),
            onTap: idle
                ? () => machine.startTurn(TurnDirection.mineToTheirs)
                : null,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: KActionButton(
            icon: Icons.mic,
            label: languageName(machine.theirLang),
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
