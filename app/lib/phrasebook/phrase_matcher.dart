/// Fuzzy matching of recognized input against phrasebook entries.
///
/// Works for both English (word-based) and Thai (character-based) by taking the
/// stronger of a token-overlap score and a character-edit-ratio score. All pure
/// functions — unit-testable, no Flutter deps.
library;

/// Normalize for comparison: lowercase, strip punctuation/symbols, collapse
/// whitespace. Keeps letters (any script) and digits.
String normalizePhrase(String s) {
  final String lowered = s.toLowerCase().trim();
  final String noPunct =
      lowered.replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ');
  return noPunct.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// Similarity in [0,1]. 1.0 == identical after normalization.
double phraseSimilarity(String a, String b) {
  final String na = normalizePhrase(a);
  final String nb = normalizePhrase(b);
  if (na.isEmpty || nb.isEmpty) return 0;
  if (na == nb) return 1;
  final double tokens = _tokenJaccard(na, nb);
  final double chars = _charRatio(na, nb);
  return tokens > chars ? tokens : chars;
}

double _tokenJaccard(String a, String b) {
  final Set<String> sa = a.split(' ').toSet();
  final Set<String> sb = b.split(' ').toSet();
  if (sa.isEmpty || sb.isEmpty) return 0;
  final int inter = sa.intersection(sb).length;
  final int uni = sa.union(sb).length;
  return uni == 0 ? 0 : inter / uni;
}

double _charRatio(String a, String b) {
  final int dist = _levenshtein(a, b);
  final int maxLen = a.length > b.length ? a.length : b.length;
  return maxLen == 0 ? 0 : 1 - dist / maxLen;
}

int _levenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  final List<int> prev = List<int>.generate(b.length + 1, (i) => i);
  final List<int> cur = List<int>.filled(b.length + 1, 0);
  for (int i = 0; i < a.length; i++) {
    cur[0] = i + 1;
    for (int j = 0; j < b.length; j++) {
      final int cost = a.codeUnitAt(i) == b.codeUnitAt(j) ? 0 : 1;
      final int del = prev[j + 1] + 1;
      final int ins = cur[j] + 1;
      final int sub = prev[j] + cost;
      int m = del < ins ? del : ins;
      if (sub < m) m = sub;
      cur[j + 1] = m;
    }
    for (int k = 0; k <= b.length; k++) {
      prev[k] = cur[k];
    }
  }
  return prev[b.length];
}
