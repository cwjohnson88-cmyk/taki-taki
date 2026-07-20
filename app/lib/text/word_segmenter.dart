/// Word segmentation for the Learn/Practice karaoke highlighter.
///
/// Thai, Japanese and Chinese are written with no spaces between words, so the
/// naïve "split on whitespace" leaves the whole phrase as one blob and the old
/// grapheme split lit up one CHARACTER at a time — wrong. This asks Android's
/// ICU dictionary-based word BreakIterator (bundled with Thai/CJK dictionaries)
/// to break continuous text into real words, so the highlight and the
/// break-it-down playback move word-by-word. Space-delimited languages (Korean
/// and every Latin/Cyrillic/etc. language) just split on their own spaces.
library;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const MethodChannel _channel = MethodChannel('taki/segment');

/// Cache: the same phrase is segmented on display AND on each playback.
final Map<String, List<String>> _cache = <String, List<String>>{};

/// A unit that is ONLY punctuation/symbols (no letters or digits) — e.g. the
/// bare "?" French spacing produces ("Ça va ?"), or a "。" grapheme.
final RegExp _punctOnly = RegExp(r'^[^\p{L}\p{N}]+$', unicode: true);

/// Merge punctuation-only units into their neighbor so no unit is ever bare
/// punctuation: TTS would read it aloud ("point d'interrogation") and the
/// highlight would dwell on a silent "word". Display stays faithful — the
/// punctuation still renders, attached to the word it belongs to.
List<String> mergePunctUnits(List<String> units, {required String joiner}) {
  final List<String> out = <String>[];
  String pendingLead = ''; // leading punctuation (¿ ¡ «) → next real unit
  for (final String u in units) {
    if (_punctOnly.hasMatch(u)) {
      if (out.isEmpty) {
        pendingLead = pendingLead.isEmpty ? u : '$pendingLead$joiner$u';
      } else {
        out[out.length - 1] = '${out.last}$joiner$u';
      }
    } else {
      out.add(pendingLead.isEmpty ? u : '$pendingLead$joiner$u');
      pendingLead = '';
    }
  }
  if (out.isEmpty && pendingLead.isNotEmpty) out.add(pendingLead);
  return out;
}

/// What to actually SEND TO TTS for one unit: the unit without its surrounding
/// punctuation. Empty means "nothing speakable — skip the TTS call".
String sayableUnit(String unit) => unit
    .replaceAll(RegExp(r'^[^\p{L}\p{N}]+', unicode: true), '')
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+$', unicode: true), '')
    .trim();

/// The space-less script actually present in [t] → the ICU locale that best
/// segments it ('th'/'ja'/'zh'), or null when the text is space-delimited.
/// Detecting from the TEXT (not the language code) makes it robust when a saved
/// phrase's stored target language doesn't match the script that's shown.
String? _spacelessScript(String t) {
  bool thai = false, kana = false, han = false;
  for (final int r in t.runes) {
    if (r >= 0x0E00 && r <= 0x0E7F) {
      thai = true;
    } else if (r >= 0x3040 && r <= 0x30FF) {
      kana = true; // hiragana or katakana → unmistakably Japanese
    } else if ((r >= 0x4E00 && r <= 0x9FFF) || (r >= 0x3400 && r <= 0x4DBF)) {
      han = true;
    }
  }
  if (thai) return 'th';
  if (kana) return 'ja';
  if (han) return 'zh'; // Han with no kana → treat as Chinese
  return null;
}

/// Break [text] (shown in [lang]) into words. Never throws — on any failure it
/// falls back to whitespace split, then to single graphemes.
Future<List<String>> segmentWords(String text, String lang) async {
  final String t = text.trim();
  if (t.isEmpty) return const <String>[];

  // Route by the SCRIPT that's actually in the text. Space-delimited text
  // (Korean, Latin, Cyrillic…) just splits on its own whitespace; only the
  // space-less scripts go through ICU (which handles any incidental spaces).
  final String? script = _spacelessScript(t);
  if (script == null) {
    return mergePunctUnits(
        t.split(RegExp(r'\s+')).where((String w) => w.isNotEmpty).toList(),
        joiner: ' ');
  }

  final String key = '$script $t';
  final List<String>? cached = _cache[key];
  if (cached != null) return cached;

  try {
    final List<dynamic>? res = await _channel.invokeMethod<List<dynamic>>(
      'words',
      <String, String>{'text': t, 'lang': script},
    );
    if (res != null && res.isNotEmpty) {
      final List<String> words = mergePunctUnits(
          res
              .map((dynamic e) => e.toString())
              .where((String w) => w.trim().isNotEmpty)
              .toList(),
          joiner: '');
      if (words.isNotEmpty) {
        _cache[key] = words;
        return words;
      }
    }
  } catch (_) {
    // channel missing (iOS/desktop) or error → grapheme fallback below
  }

  final List<String> graphemes = mergePunctUnits(
      t.characters.where((String c) => c.trim().isNotEmpty).toList(),
      joiner: '');
  _cache[key] = graphemes;
  return graphemes;
}
