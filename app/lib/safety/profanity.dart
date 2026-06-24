/// Outgoing content filter.
///
/// Explicit words are allowed in LEARN (so a traveler can understand off-color
/// language they hear) but are masked out of QUICK CHAT and PHONE LINK so you
/// never accidentally say something offensive abroad. Applied to the SOURCE
/// (what you said) before translation, for YOUR-side turns only — incoming
/// speech from the other person is shown unfiltered so you understand it.
///
/// The lists are intentionally small/common and keyed by ML Kit base code; this
/// is a safety net, not a guarantee. Extend per language as needed.
library;

import '../languages.dart';

const Map<String, Set<String>> _profanity = {
  'en': {
    'fuck', 'fucking', 'fucker', 'motherfucker', 'shit', 'bullshit', 'bitch',
    'bastard', 'asshole', 'ass', 'dick', 'cock', 'pussy', 'cunt', 'whore',
    'slut', 'damn', 'goddamn', 'piss', 'prick', 'wanker', 'twat', 'bollocks',
    'faggot', 'nigger', 'retard',
  },
  'es': {
    'mierda', 'puta', 'puto', 'cabrón', 'cabron', 'coño', 'cono', 'joder',
    'pendejo', 'verga', 'chinga', 'chingar', 'culero', 'gilipollas', 'maricón',
    'maricon', 'pinche', 'zorra', 'carajo',
  },
};

/// Words made of letters (incl. accents/apostrophes) — used to test each token.
final RegExp _word = RegExp(r"[A-Za-zÀ-ÿ']+");

/// Any token that contains an asterisk (the device recognizer pre-masks profanity
/// as "f***"/"s***"). Collapsed to an em-dash so Google Translate can't rebuild
/// the slur in the other language.
final RegExp _starMasked = RegExp(r'\S*\*+\S*');

/// Replace any explicit word in [text] with an em-dash, so the slur is never
/// translated or spoken — BOTH the displayed source and the translated output
/// stay clean. Catches list words AND already-asterisked tokens from the
/// recognizer. [code] resolves regional variants through the ML Kit base code.
String maskProfanity(String text, String code) {
  if (text.isEmpty) return text;
  // 1) Recognizer pre-masks (e.g. "f***") → em-dash, BEFORE translation, or
  //    Google rebuilds the profanity in the target language.
  String out = text.replaceAll(_starMasked, '—');
  // 2) Our own word list (when the recognizer gave the raw word).
  final Set<String>? list = _profanity[languageFor(code).mtCode];
  if (list != null) {
    out = out.replaceAllMapped(
        _word, (m) => list.contains(m[0]!.toLowerCase()) ? '—' : m[0]!);
  }
  return out;
}

/// Whether [text] contains an explicit word in [code]'s list.
bool hasProfanity(String text, String code) {
  final Set<String>? list = _profanity[languageFor(code).mtCode];
  if (list == null) return false;
  for (final RegExpMatch m in _word.allMatches(text)) {
    if (list.contains(m[0]!.toLowerCase())) return true;
  }
  return false;
}
