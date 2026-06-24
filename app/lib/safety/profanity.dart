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
  'ru': {
    'блять', 'блядь', 'бля', 'хуй', 'хуя', 'хую', 'пизда', 'пизду', 'пизде',
    'пиздец', 'ебать', 'ебал', 'еби', 'ёбаный', 'ебаный', 'гребаный',
    'грёбаный', 'сука', 'суки', 'мудак', 'гондон', 'залупа', 'нахуй', 'похуй',
    'дерьмо', 'говно', 'мразь', 'ублюдок', 'хер',
  },
  // Thai has no spaces, so these are matched as substrings — only distinctive,
  // multi-character swears (short ones like หี would hit innocent words like
  // หีบ "box"). Ambiguous สัตว์ ("animal") is intentionally NOT here.
  'th': {
    'เหี้ย', 'เชี่ย', 'ควย', 'เย็ด', 'ดอกทอง', 'กระหรี่', 'ชาติหมา', 'ระยำ',
    'สัส', 'แตด',
  },
};

/// Languages written without spaces between words — matched by substring instead
/// of by whole-word token (Thai/Chinese/Japanese).
bool _substringLang(String mt) => mt == 'th' || mt == 'zh' || mt == 'ja';

/// Words made of letters (Latin incl. accents, or Cyrillic) — to test each token
/// in space-delimited languages.
final RegExp _word = RegExp(r"[A-Za-zÀ-ÿА-Яа-яЁё']+");

/// Any token that contains an asterisk (the device recognizer pre-masks profanity
/// as "f***"/"s***"). Collapsed to an em-dash so Google Translate can't rebuild
/// the slur in the other language.
final RegExp _starMasked = RegExp(r'\S*\*+\S*');

/// MY-SIDE display: show an explicit word as first-letter + asterisks (e.g.
/// "fuck" → "f***") so YOU notice you said it. Recognizer pre-masks already look
/// like "f***", so they're left as-is. No-op for languages with no list.
String maskProfanityDisplay(String text, String code) {
  if (text.isEmpty) return text;
  final String mt = languageFor(code).mtCode;
  final Set<String>? list = _profanity[mt];
  if (list == null) return text;
  if (_substringLang(mt)) {
    String out = text;
    for (final String w in list) {
      if (w.isNotEmpty) out = out.replaceAll(w, w[0] + '*' * (w.length - 1));
    }
    return out;
  }
  return text.replaceAllMapped(_word, (m) {
    final String w = m[0]!;
    if (!list.contains(w.toLowerCase())) return w;
    return w[0] + '*' * (w.length - 1);
  });
}

/// THEIR-SIDE: REMOVE the explicit word entirely (recognizer pre-masks like
/// "f***" AND list words) so NOTHING — not even a masked hint — reaches the other
/// person, then tidy the spacing/punctuation. Run this BEFORE translation, or
/// Google rebuilds the slur in the target language.
String stripProfanity(String text, String code) {
  if (text.isEmpty) return text;
  String out = text.replaceAll(_starMasked, ' ');
  final String mt = languageFor(code).mtCode;
  final Set<String>? list = _profanity[mt];
  if (list != null) {
    if (_substringLang(mt)) {
      for (final String w in list) {
        out = out.replaceAll(w, ' ');
      }
    } else {
      out = out.replaceAllMapped(
          _word, (m) => list.contains(m[0]!.toLowerCase()) ? ' ' : m[0]!);
    }
  }
  return out
      .replaceAllMapped(RegExp(r'\s+([,.!?;:])'), (m) => m[1]!)
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();
}

/// Generic em-dash masker (kept for tests / non-conversation callers).
String maskProfanity(String text, String code) {
  if (text.isEmpty) return text;
  String out = text.replaceAll(_starMasked, '—');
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
