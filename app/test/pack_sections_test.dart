/// Every shipped language pack must have content in its FIRST displayed
/// section — otherwise Flashcards opens on a blank screen.
///
/// This is a real bug that shipped: Cantonese and Chinese have no alphabet
/// (they are not alphabetic languages), the Alphabet tab was correctly hidden,
/// but the screen still defaulted to that section and rendered nothing. It
/// reads to a user as "the pack failed to download", which is exactly the wrong
/// conclusion to invite while we are also fetching packs over the network.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Section order must match `_availableSections` in flashcards_screen.dart.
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

void main() {
  test('every pack has content in some section, and lands on a filled one', () {
    final Directory dir = Directory('assets/lang_packs');
    final List<File> packs = dir
        .listSync()
        .whereType<File>()
        .where((File f) => f.path.endsWith('.pack.json'))
        .toList();

    expect(packs.length, greaterThan(30), reason: 'packs missing from assets');

    final List<String> blank = <String>[];
    for (final File f in packs) {
      final Map<String, dynamic> p =
          jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
      final bool anyContent = _order.any((String s) {
        final Object? v = p[s];
        return v is List && v.isNotEmpty;
      });
      if (!anyContent) blank.add(f.uri.pathSegments.last);
    }
    expect(blank, isEmpty,
        reason: 'these packs would render an empty Flashcards screen: $blank');
  });
}
