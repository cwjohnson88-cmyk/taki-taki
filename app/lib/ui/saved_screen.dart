/// Saved — transcripts, things to remember, and study phrases. Placeholder for
/// now (the full feature: persisted conversation transcripts, practice mode, a
/// study list, and personalized recognition — is a later build). Styled to the
/// Kalam look so the hub navigation is complete.
library;

import 'package:flutter/material.dart';

import '../brand.dart';

class SavedScreen extends StatefulWidget {
  const SavedScreen({super.key});

  @override
  State<SavedScreen> createState() => _SavedScreenState();
}

class _SavedScreenState extends State<SavedScreen> {
  int _tab = 0; // 0 = conversations, 1 = phrases

  @override
  Widget build(BuildContext context) {
    return KFrame(
      title: 'Saved',
      onBack: () => Navigator.of(context).pop(),
      trailing: const Icon(Icons.search, color: K.gold, size: 24),
      body: Column(
        children: [
          Container(
            margin: const EdgeInsets.fromLTRB(14, 14, 14, 6),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: K.cream,
              borderRadius: BorderRadius.circular(K.rPill),
              border: Border.all(color: K.gold, width: K.pillBorder),
            ),
            child: Row(
              children: [
                _segment('Conversations', 0),
                _segment('Phrases', 1),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_tab == 0 ? Icons.menu_book : Icons.bookmark_border,
                        color: K.gold, size: 56),
                    const SizedBox(height: 14),
                    Text(
                      _tab == 0
                          ? 'Your saved conversations will appear here.'
                          : 'Phrases you save to study will appear here.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: K.navyMuted, fontSize: 15),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _segment(String label, int index) {
    final bool active = _tab == index;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _tab = index),
        borderRadius: BorderRadius.circular(9),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          decoration: BoxDecoration(
            color: active ? K.navy : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Text(label,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: active ? K.cream : K.creamMuted,
                  fontSize: 14,
                  fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}
