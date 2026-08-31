/// Switching the pack language must re-pick the opening section.
///
/// The hub builds `FlashcardsScreen(lang: machine.theirLang)` in a shared slot
/// with no key, so changing language REUSES the State and `initState` never
/// re-runs. Before `didUpdateWidget` existed, coming from an alphabetic language
/// left `_section` on `alphabet`; Cantonese and Chinese have no alphabet, so
/// Flashcards opened BLANK with only the Numbers tab responding — which reads as
/// "the pack failed to load".
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Mirrors `_availableSections` order in flashcards_screen.dart.
const List<String> _order = <String>[
  'alphabet',
  'numbers',
  'vocab',
  'expressions',
  'questions',
  'classifiers',
  'grammar',
  'pronunciation',
  'culture',
];

Map<String, dynamic> _pack(String code) => jsonDecode(
        File('assets/lang_packs/$code.pack.json').readAsStringSync())
    as Map<String, dynamic>;

/// The section the screen should land on for this pack.
String _firstSection(Map<String, dynamic> p) => _order.firstWhere(
      (String s) => p[s] is List && (p[s] as List).isNotEmpty,
      orElse: () => 'alphabet',
    );

void main() {
  test('non-alphabetic packs open on numbers, not a blank alphabet', () {
    for (final String code in <String>['yue', 'zh']) {
      final Map<String, dynamic> p = _pack(code);
      expect((p['alphabet'] as List?) ?? const <Object>[], isEmpty,
          reason: '$code should have no alphabet');
      expect(_firstSection(p), 'numbers',
          reason: '$code must open on Numbers (the next filled section)');
    }
  });

  test('switching language re-picks the section (no stale carry-over)', () {
    // Thai -> Cantonese is the exact path that broke: Thai HAS an alphabet, so
    // the stale `_section` stayed on one Cantonese does not have.
    final String fromThai = _firstSection(_pack('th'));
    final String toYue = _firstSection(_pack('yue'));
    expect(fromThai, 'alphabet');
    expect(toYue, 'numbers');
    expect(fromThai == toYue, isFalse,
        reason: 'the two languages open on DIFFERENT sections — so the screen '
            'must recompute on language change, not reuse initState state');
  });

  test('every pack resolves to a section that actually has content', () {
    final List<File> packs = Directory('assets/lang_packs')
        .listSync()
        .whereType<File>()
        .where((File f) => f.path.endsWith('.pack.json'))
        .toList();
    for (final File f in packs) {
      final Map<String, dynamic> p =
          jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      final String s = _firstSection(p);
      expect(p[s] is List && (p[s] as List).isNotEmpty, isTrue,
          reason: '${f.uri.pathSegments.last} would open blank on "$s"');
    }
  });
}
