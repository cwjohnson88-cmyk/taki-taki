/// Take-turns UI shell (take-turns spec §5). Wires the [TurnMachine] to:
///   - a tap-to-talk control tied to the current direction
///   - a dual live transcript (recognized source + translated target)
///   - a direction indicator ("who's speaking which language")
///   - a recording indicator (COMPLIANCE — visible whenever the mic captures)
///
/// Shell only: no styling polish, no real audio. Stubs throw if invoked — that is
/// expected until a vendor is wired (ask first).
library;

import 'package:flutter/material.dart';

import '../app_prefs.dart';
import '../languages.dart';
import '../phrasebook/phrasebook.dart';
import '../phrasebook/thai_gender.dart';
import '../turn/turn_machine.dart';
import '../turn/turn_state.dart';
import 'ambient_screen.dart';
import 'ocr_screen.dart';
import 'paired_screen.dart';
import 'settings_screen.dart';
import 'teaching_screen.dart';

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

  Future<void> _toggleGender() async {
    final String next =
        widget.prefs.ownerGender == 'male' ? 'female' : 'male';
    await widget.prefs.setOwnerGender(next);
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    // Warm up on-device models before the first turn (shows "preparing").
    WidgetsBinding.instance.addPostFrameCallback((_) => machine.prepareSession());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Take Turns'),
        actions: [
          TextButton.icon(
            onPressed: _toggleGender,
            icon: Icon(widget.prefs.ownerGender == 'female'
                ? Icons.female
                : Icons.male),
            label: Text(widget.prefs.ownerGender == 'female' ? 'ค่ะ' : 'ครับ'),
            style: TextButton.styleFrom(foregroundColor: Colors.white),
          ),
          IconButton(
            tooltip: 'Listen / overhear',
            icon: const Icon(Icons.hearing),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => AmbientScreen(
                  prefs: widget.prefs,
                  sourceLang: machine.theirLang,
                  targetLang: machine.myLang,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Paired (two phones)',
            icon: const Icon(Icons.devices),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => PairedScreen(
                  prefs: widget.prefs,
                  myLang: machine.myLang,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Learn / practice',
            icon: const Icon(Icons.school),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => TeachingScreen(
                  prefs: widget.prefs,
                  phrasebook: widget.phrasebook,
                  myLang: machine.myLang,
                  theirLang: machine.theirLang,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Camera translate',
            icon: const Icon(Icons.camera_alt),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => OcrScreen(
                  myLang: machine.myLang,
                  theirLang: machine.theirLang,
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Settings',
            icon: const Icon(Icons.settings),
            onPressed: () async {
              await Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => SettingsScreen(prefs: widget.prefs),
              ));
              if (mounted) setState(() {}); // reflect gender/key changes
            },
          ),
        ],
      ),
      body: ListenableBuilder(
        listenable: machine,
        builder: (context, _) {
          if (machine.state == TurnState.preparing) {
            return const _PreparingView();
          }
          return Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _DirectionBar(machine: machine),
                const SizedBox(height: 4),
                _PartnerGenderChip(machine: machine),
                const SizedBox(height: 8),
                _RecordingIndicator(isRecording: machine.isRecording),
                const SizedBox(height: 16),
                Expanded(
                  child: _DualTranscript(
                    sourceLabel: languageName(
                        machine.currentTurn?.sourceLang ?? machine.myLang),
                    targetLabel: languageName(
                        machine.currentTurn?.targetLang ?? machine.theirLang),
                    sourceText: machine.sourceText,
                    targetText: machine.targetText,
                  ),
                ),
                if (machine.errorMessage != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      machine.errorMessage!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
                _StatePill(state: machine.state),
                const SizedBox(height: 12),
                _TalkButtons(machine: machine),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Live "who am I talking with" indicator. Auto-detected from the other person's
/// Thai gender markers; tap to override (unknown → male → female → unknown).
class _PartnerGenderChip extends StatelessWidget {
  const _PartnerGenderChip({required this.machine});
  final TurnMachine machine;

  @override
  Widget build(BuildContext context) {
    final Gender? g = machine.partnerGender;
    final IconData icon = g == Gender.female
        ? Icons.female
        : g == Gender.male
            ? Icons.male
            : Icons.person_outline;
    final String who = g == Gender.female
        ? 'a woman'
        : g == Gender.male
            ? 'a man'
            : 'unknown';
    final String tag = g == null
        ? ' — tap to set'
        : machine.partnerGenderAuto
            ? ' (detected)'
            : ' (manual)';
    return Center(
      child: ActionChip(
        avatar: Icon(icon, size: 18),
        label: Text('Talking with: $who$tag'),
        onPressed: machine.cyclePartnerGender,
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

/// Shown during one-time on-device model setup (first launch).
class _PreparingView extends StatelessWidget {
  const _PreparingView();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text('Preparing offline languages…'),
          SizedBox(height: 4),
          Text(
            'One-time download. Works offline afterward.',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
        ],
      ),
    );
  }
}

/// Direction indicator with tappable language pickers + one-tap swap (spec §4, §5).
class _DirectionBar extends StatelessWidget {
  const _DirectionBar({required this.machine});
  final TurnMachine machine;

  @override
  Widget build(BuildContext context) {
    final bool idle = machine.state == TurnState.idle;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        _LangChip(
          label: 'You',
          code: machine.myLang,
          onTap: idle
              ? () => _pickLanguage(context,
                  title: 'Your language',
                  current: machine.myLang,
                  onPick: machine.setMyLang)
              : null,
        ),
        IconButton(
          tooltip: 'Swap languages',
          icon: const Icon(Icons.swap_horiz),
          onPressed: idle ? machine.swapLanguages : null,
        ),
        _LangChip(
          label: 'Them',
          code: machine.theirLang,
          onTap: idle
              ? () => _pickLanguage(context,
                  title: 'Their language',
                  current: machine.theirLang,
                  onPick: machine.setTheirLang)
              : null,
        ),
      ],
    );
  }
}

class _LangChip extends StatelessWidget {
  const _LangChip({required this.label, required this.code, this.onTap});
  final String label;
  final String code;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Column(
            children: [
              Text(label, style: Theme.of(context).textTheme.labelSmall),
              const SizedBox(height: 2),
              Text(
                languageName(code),
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ],
          ),
        ),
      ),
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
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(title, style: Theme.of(ctx).textTheme.titleMedium),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final AppLanguage lang in kSupportedLanguages)
                  ListTile(
                    title: Text(lang.name),
                    trailing: lang.code == current
                        ? const Icon(Icons.check)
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

/// COMPLIANCE: must be visible whenever the mic is capturing (spec §5/§7).
class _RecordingIndicator extends StatelessWidget {
  const _RecordingIndicator({required this.isRecording});
  final bool isRecording;

  @override
  Widget build(BuildContext context) {
    if (!isRecording) return const SizedBox(height: 20);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: const [
        Icon(Icons.fiber_manual_record, color: Colors.red, size: 14),
        SizedBox(width: 6),
        Text('Recording', style: TextStyle(color: Colors.red)),
      ],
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
        Expanded(child: _Pane(label: 'Heard ($sourceLabel)', text: sourceText)),
        const SizedBox(height: 12),
        Expanded(child: _Pane(label: 'Translation ($targetLabel)', text: targetText)),
      ],
    );
  }
}

class _Pane extends StatelessWidget {
  const _Pane({required this.label, required this.text});
  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 6),
          Text(text.isEmpty ? '…' : text),
        ],
      ),
    );
  }
}

class _StatePill extends StatelessWidget {
  const _StatePill({required this.state});
  final TurnState state;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Chip(label: Text(state.name.toUpperCase())),
    );
  }
}

/// Two talk buttons (explicit per-turn direction — spec §4 default).
/// Hold-to-talk would call startTurn on press-down and endTurn on release; this
/// shell uses tap to start / tap to end for simplicity.
class _TalkButtons extends StatelessWidget {
  const _TalkButtons({required this.machine});
  final TurnMachine machine;

  @override
  Widget build(BuildContext context) {
    final bool idle = machine.state == TurnState.idle;
    final bool capturing = machine.state == TurnState.capturing;

    if (capturing) {
      return FilledButton.icon(
        onPressed: machine.endTurn,
        icon: const Icon(Icons.stop),
        label: const Text('Stop & translate'),
      );
    }

    return Row(
      children: [
        Expanded(
          child: FilledButton(
            onPressed: idle
                ? () => machine.startTurn(TurnDirection.mineToTheirs)
                : null,
            child: Text('Talk (${languageName(machine.myLang)})'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton(
            onPressed: idle
                ? () => machine.startTurn(TurnDirection.theirsToMine)
                : null,
            child: Text('Talk (${languageName(machine.theirLang)})'),
          ),
        ),
      ],
    );
  }
}
