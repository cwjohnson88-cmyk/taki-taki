/// Shared "save this conversation" flow used by every mode that records a
/// person-to-person conversation (Interpreter, Phone Link, Quick Chat, Listen,
/// Seminar). One dialog so the experience is identical everywhere: it shows the
/// date, takes an OPTIONAL name (with recent names as one-tap chips), and a
/// collapsible OPTIONAL notes field (where you met, city, context, something to
/// remember). Writes to [SavedStore]; nothing leaves the device.
library;

import 'package:flutter/material.dart';

import '../brand.dart';
import 'saved_store.dart';

const List<String> _kMonths = <String>[
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
];

/// Human date+time, e.g. "Jun 28, 2026 · 3:45 PM".
String formatSavedDate(int ms) {
  final DateTime d = DateTime.fromMillisecondsSinceEpoch(ms);
  final int h = d.hour % 12 == 0 ? 12 : d.hour % 12;
  final String ap = d.hour < 12 ? 'AM' : 'PM';
  final String min = d.minute.toString().padLeft(2, '0');
  return '${_kMonths[d.month - 1]} ${d.day}, ${d.year} · $h:$min $ap';
}

List<String> _recentNames(SavedStore store) {
  final List<String> out = <String>[];
  for (final Map<String, dynamic> c in store.conversations) {
    final String n = (c['name'] ?? '') as String;
    if (n.isNotEmpty && !out.contains(n)) out.add(n);
    if (out.length >= 5) break;
  }
  return out;
}

/// Show the save dialog and, if confirmed, persist the conversation.
/// [kind] = mode label for the default title (e.g. 'Quick Chat').
/// [langs] = e.g. 'English ⇄ Spanish'. [lines] = [{mine, primary, secondary}].
/// Returns true if saved, false if cancelled.
Future<bool> saveConversationWithDetails(
  BuildContext context,
  SavedStore store, {
  required String kind,
  required String langs,
  required List<Map<String, dynamic>> lines,
}) async {
  if (lines.isEmpty) return false;
  final DateTime now = DateTime.now();
  final (String, String)? res =
      await _askDetails(context, now, _recentNames(store));
  if (res == null) return false;
  final String name = res.$1;
  final String notes = res.$2;
  await store.addConversation(<String, dynamic>{
    'title': name.isEmpty ? '$kind · $langs' : '$name · $langs',
    'kind': kind,
    'name': name,
    'notes': notes,
    'at': now.millisecondsSinceEpoch,
    'lines': lines,
  });
  return true;
}

Future<(String, String)?> _askDetails(
    BuildContext context, DateTime now, List<String> recent) {
  final TextEditingController nameCtl = TextEditingController();
  final TextEditingController notesCtl = TextEditingController();
  return showDialog<(String, String)>(
    context: context,
    builder: (BuildContext ctx) => StatefulBuilder(
      builder: (BuildContext ctx, void Function(void Function()) setLocal) {
        OutlineInputBorder border(Color c, double w) => OutlineInputBorder(
              borderRadius: BorderRadius.circular(K.rBox),
              borderSide: BorderSide(color: c, width: w),
            );
        return AlertDialog(
          backgroundColor: K.cream,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(K.rBox),
            side: const BorderSide(color: K.gold, width: K.boxBorder),
          ),
          title: const Text('Save conversation',
              style: TextStyle(color: K.navy, fontWeight: FontWeight.w700)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(formatSavedDate(now.millisecondsSinceEpoch),
                    style: const TextStyle(color: K.navyMuted, fontSize: 13)),
                const SizedBox(height: 14),
                TextField(
                  controller: nameCtl,
                  autofocus: true,
                  textCapitalization: TextCapitalization.words,
                  style: const TextStyle(color: K.navy),
                  decoration: const InputDecoration(
                    labelText: 'Who you talked with (optional)',
                    labelStyle: TextStyle(color: K.navyMuted),
                    enabledBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: K.gold)),
                    focusedBorder: UnderlineInputBorder(
                        borderSide: BorderSide(color: K.blue, width: 2)),
                  ),
                ),
                if (recent.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: recent
                        .map((String n) => ActionChip(
                              label: Text(n,
                                  style: const TextStyle(
                                      color: K.navy, fontSize: 13)),
                              backgroundColor: Colors.transparent,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(K.rPill),
                                side: const BorderSide(color: K.gold),
                              ),
                              onPressed: () =>
                                  setLocal(() => nameCtl.text = n),
                            ))
                        .toList(),
                  ),
                ],
                const SizedBox(height: 6),
                // Collapsible notes — discreet, only opens if you want it.
                Theme(
                  data: Theme.of(ctx).copyWith(
                      dividerColor: Colors.transparent,
                      unselectedWidgetColor: K.navyMuted,
                      colorScheme: Theme.of(ctx)
                          .colorScheme
                          .copyWith(primary: K.navy)),
                  child: ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    childrenPadding: const EdgeInsets.only(bottom: 8),
                    iconColor: K.navy,
                    collapsedIconColor: K.navyMuted,
                    title: const Text('Add notes (where, context, about them)',
                        style: TextStyle(color: K.navyMuted, fontSize: 14)),
                    children: [
                      TextField(
                        controller: notesCtl,
                        maxLines: 3,
                        textCapitalization: TextCapitalization.sentences,
                        style: const TextStyle(color: K.navy),
                        decoration: InputDecoration(
                          hintText: 'e.g. Met at the market in Chiang Mai…',
                          hintStyle:
                              const TextStyle(color: K.creamMuted, fontSize: 13),
                          enabledBorder: border(K.gold, 1),
                          focusedBorder: border(K.blue, 2),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child:
                  const Text('Cancel', style: TextStyle(color: K.navyMuted)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(
                  ctx, (nameCtl.text.trim(), notesCtl.text.trim())),
              child: const Text('Save',
                  style: TextStyle(color: K.blue, fontWeight: FontWeight.w700)),
            ),
          ],
        );
      },
    ),
  );
}
