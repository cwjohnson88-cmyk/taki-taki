/// Practice/Teaching: turn "how do I say X?" into a lesson — the translation, a
/// pronunciation guide (with tone marks for tonal languages), and a short tip.
///
/// Verified phrasebook phrases come with their own romanization; everything else
/// asks Gemini for translation + pronunciation + tip in one shot. Falls back to
/// Google translation (no pronunciation) if there's no Gemini key.
library;

import 'dart:convert';

import '../pipeline/adapters/gemini_models.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../pipeline/adapters/http_shared.dart';

import '../i18n/i18n.dart';
import '../languages.dart';
import '../phrasebook/phrasebook.dart';
import '../phrasebook/thai_gender.dart';
import '../pipeline/pipeline_events.dart';

class TeachingResult {
  const TeachingResult({
    required this.translation,
    required this.pronunciation,
    required this.tip,
    required this.source,
  });
  final String translation;
  final String pronunciation; // romanization, tone marks where relevant
  final String tip;
  final String source; // 'phrasebook' | 'gemini' | 'google'
}

class Teacher {
  Teacher(this._geminiKey, this._googleKey, this._phrasebook);

  final String Function() _geminiKey;
  final String Function() _googleKey;
  final Phrasebook _phrasebook;

  Future<TeachingResult> teach(
      String text, LangCode src, LangCode tgt, Gender gender) async {
    final bool isQ = text.trim().endsWith('?');
    final bool toThai = languageFor(tgt).mtCode == 'th';

    /// Force the learner's gender onto Thai output (the phrasebook is already
    /// correct; the LLM sometimes isn't).
    TeachingResult fix(TeachingResult r) {
      if (!toThai) return r;
      return TeachingResult(
        translation: genderizeThai(r.translation, gender, isQuestion: isQ),
        pronunciation: r.pronunciation.isEmpty
            ? ''
            : genderizeRoman(r.pronunciation, gender, isQuestion: isQ),
        tip: r.tip,
        source: r.source,
      );
    }

    // 1) Verified phrasebook — guaranteed correct, with stored romanization.
    final PhraseMatch? m = _phrasebook.lookup(text, src, tgt, gender);
    if (m != null) {
      return fix(TeachingResult(
        translation: m.target,
        pronunciation: m.phrase.roman.isEmpty
            ? ''
            : genderizeRoman(m.phrase.roman, gender,
                isQuestion: m.phrase.question),
        tip: m.phrase.notes,
        source: 'phrasebook',
      ));
    }
    // 2) Gemini — translation + pronunciation + tip in one call.
    if (_geminiKey().isNotEmpty) {
      final TeachingResult? g = await _gemini(text, src, tgt, gender);
      if (g != null) return fix(g);
    }
    // 3) Google translation only (no pronunciation guide).
    final String t = await _googleTranslate(text, src, tgt);
    return fix(TeachingResult(
      translation: t,
      pronunciation: '',
      tip: tr('lrn_tipNeedsGeminiKey'), // localized; shown only with no key set
      source: 'google',
    ));
  }

  Future<TeachingResult?> _gemini(
      String text, LangCode src, LangCode tgt, Gender gender) async {
    final String g = gender == Gender.female ? 'female' : 'male';
    final bool toThai = languageFor(tgt).mtCode == 'th';
    // Only inject the Thai particle rule when the TARGET is Thai — otherwise it
    // pollutes the prompt and the model can output Thai for, say, Russian.
    final String genderRule = toThai
        ? (gender == Gender.female
            ? 'Use ฉัน (chán) for "I/me" and end with ค่ะ (kâ) for statements / '
                'คะ (ká) for questions. Never use ผม or ครับ.'
            : 'Use ผม (pǒm) for "I/me" and end with ครับ (kráp). Never use ฉัน, '
                'ค่ะ or คะ.')
        : 'Where the language marks gender, use forms correct for a $g speaker.';
    final String tgtName = languageName(tgt);
    final String prompt =
        'Translate the text below from ${languageName(src)} into $tgtName. '
        'The "translation" field MUST be written in $tgtName and no other '
        'language. The learner is $g. $genderRule Also give a '
        'romanization/pronunciation guide (include tone marks if the language '
        'is tonal) and one short pronunciation tip. Respond ONLY as compact '
        'JSON with keys "translation", "pronunciation", "tip".\n\nText: $text';
    try {
      // The FULL flash model via GeminiModels, never a `-lite` one: lite
      // frequently returns 429/503 (quota/overload) on the free tier, which
      // silently dropped the pronunciation guide and fell back to plain Google
      // translation. Going through GeminiModels also means a model retirement
      // moves this call to the next one instead of breaking Learn.
      final http.Response resp = await sharedHttp
          .post(
            Uri.parse(
                'https://generativelanguage.googleapis.com/v1beta/models/${GeminiModels.current}:generateContent?key=${_geminiKey()}'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {
                  'parts': [
                    {'text': prompt}
                  ]
                }
              ],
              'generationConfig': {
                'temperature': 0.2,
                'responseMimeType': 'application/json',
              },
              // Learning is uncensored: translate ANY word accurately, including
              // profanity/explicit terms. (Live conversation stays masked, but
              // that's done elsewhere — Quick Chat / Phone Link — not here.)
              'safetySettings': [
                {'category': 'HARM_CATEGORY_HARASSMENT', 'threshold': 'BLOCK_NONE'},
                {'category': 'HARM_CATEGORY_HATE_SPEECH', 'threshold': 'BLOCK_NONE'},
                {
                  'category': 'HARM_CATEGORY_SEXUALLY_EXPLICIT',
                  'threshold': 'BLOCK_NONE'
                },
                {
                  'category': 'HARM_CATEGORY_DANGEROUS_CONTENT',
                  'threshold': 'BLOCK_NONE'
                },
              ],
            }),
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) {
        debugPrint('[teacher] Gemini ${resp.statusCode}: '
            '${resp.body.length > 200 ? resp.body.substring(0, 200) : resp.body}');
        return null;
      }
      final Map<String, dynamic> body =
          jsonDecode(resp.body) as Map<String, dynamic>;
      final String raw = (((body['candidates'] as List).first
              as Map<String, dynamic>)['content'] as Map<String, dynamic>)['parts']
          .first['text'] as String;
      final Map<String, dynamic> j = jsonDecode(raw) as Map<String, dynamic>;
      return TeachingResult(
        translation: (j['translation'] ?? '').toString(),
        pronunciation: (j['pronunciation'] ?? '').toString(),
        tip: (j['tip'] ?? '').toString(),
        source: 'gemini',
      );
    } catch (e) {
      debugPrint('[teacher] Gemini call failed: $e');
      return null;
    }
  }

  Future<String> _googleTranslate(String text, LangCode src, LangCode tgt) async {
    final String key = _googleKey();
    if (key.isEmpty) return '';
    try {
      final http.Response resp = await sharedHttp.post(
        Uri.parse(
            'https://translation.googleapis.com/language/translate/v2?key=$key'),
        body: {
          'q': text,
          'source': languageFor(src).mtCode,
          'target': languageFor(tgt).mtCode == 'zh'
              ? 'zh-CN'
              : languageFor(tgt).mtCode,
          'format': 'text',
        },
      ).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return '';
      final Map<String, dynamic> body =
          jsonDecode(resp.body) as Map<String, dynamic>;
      return ((body['data'] as Map)['translations'] as List).first['translatedText']
          as String;
    } catch (_) {
      return '';
    }
  }
}
