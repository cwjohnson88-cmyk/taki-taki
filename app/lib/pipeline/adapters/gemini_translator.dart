/// ONLINE gender-aware MT — Google Gemini (Generative Language API, API-key auth).
///
/// The one translator we can actually TELL the genders to: the prompt states the
/// speaker's gender and the addressee's gender, so the model produces correct
/// gendered forms (pronouns, particles, adjective agreement) for ANY sentence in
/// ANY gendered language — the gap plain MT can't close. Used when a Gemini key
/// is set. Throws on missing key / network / API error so the hybrid wrapper can
/// fall back. All Gemini specifics stay in this file.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'http_shared.dart';

import '../../languages.dart';
import '../../phrasebook/thai_gender.dart';
import '../pipeline_events.dart';
import '../translator.dart';
import 'gemini_models.dart';

class GeminiTranslator implements Translator {
  GeminiTranslator(
    this._apiKey,
    this._ownerGender,
    this._partnerGender, {
    // -flash, not -flash-lite: the lite model frequently 429/503s on the free
    // tier, dropping the gender-aware translation back to plain Google/offline.
    this.model,
    // Bounds the worst case on latency-sensitive live loops (Listen subtitles
    // use a short one so a slow LLM can't stall the feed — it falls back fast).
    this.timeout = const Duration(seconds: 12),
  });

  final String Function() _apiKey;
  final Gender Function() _ownerGender;
  final Gender? Function() _partnerGender;
  /// Pin a specific model, or null (the default) to follow [GeminiModels] —
  /// which is what lets a retirement be survived automatically. A pinned model
  /// is never swapped: if a caller asked for one specifically, silently using a
  /// different one would be worse than failing.
  final String? model;

  /// The id this call actually uses.
  String get _modelId => model ?? GeminiModels.current;
  final Duration timeout;

  @override
  Stream<MtEvent> translate(
      String text, LangCode sourceLang, LangCode targetLang) async* {
    final String key = _apiKey();
    if (key.isEmpty) throw StateError('Gemini API key not set');

    final String speaker =
        _ownerGender() == Gender.female ? 'female' : 'male';
    final Gender? pg = _partnerGender();
    final String listener = pg == null
        ? 'a person whose gender is unknown'
        : (pg == Gender.female ? 'a woman' : 'a man');

    final String prompt =
        'Translate the text from ${languageName(sourceLang)} to '
        '${languageName(targetLang)}. The speaker is $speaker, speaking to '
        '$listener. Use the correct gendered forms (pronouns, politeness '
        'particles, adjective agreement) for both the speaker and the person '
        'addressed. Reply with ONLY the translation — no quotes, no notes.\n\n'
        'Text: $text';

    final Uri uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$_modelId:generateContent?key=$key');
    final http.Response resp = await sharedHttp
        .post(uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'contents': [
                {
                  'parts': [
                    {'text': prompt}
                  ]
                }
              ],
              // A translator must render EXACTLY what was said — never refuse or
              // soften. Disable Gemini's content blocks so controversial words
              // (drugs, slurs, medical/legal terms) translate faithfully instead
              // of coming back empty and forcing a fallback.
              'safetySettings': const <Map<String, String>>[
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
              // Disable 2.5-Flash's "thinking" phase — it's the bulk of the
              // latency and a short translation doesn't need reasoning. Keeps the
              // gender-aware accuracy while cutting response time sharply.
              'generationConfig': {
                'temperature': 0.2,
                'thinkingConfig': {'thinkingBudget': 0},
              },
            }))
        .timeout(timeout);

    if (resp.statusCode != 200) {
      // A RETIRED model must not take the feature down. Advance the cascade and
      // retry once — the switch is remembered, so this costs one round-trip on
      // the day Google pulls a model, not on every call afterwards.
      // Deliberately NOT done for 429/5xx: those mean "try me again", and
      // treating them as death would shunt everyone onto the pricier fallback
      // over a momentary blip.
      if (model == null && GeminiModels.isModelGone(resp.statusCode, resp.body)) {
        if (GeminiModels.advance()) {
          yield* translate(text, sourceLang, targetLang);
          return;
        }
      }
      throw http.ClientException('Gemini ${resp.statusCode}: ${resp.body}');
    }
    final Map<String, dynamic> body =
        jsonDecode(resp.body) as Map<String, dynamic>;
    final List<dynamic> candidates = body['candidates'] as List<dynamic>;
    if (candidates.isEmpty) {
      throw const FormatException('Gemini returned no candidates');
    }
    final List<dynamic> parts = ((candidates.first
        as Map<String, dynamic>)['content'] as Map<String, dynamic>)['parts']
        as List<dynamic>;
    final String out =
        (parts.first as Map<String, dynamic>)['text'] as String;
    yield MtFinal(out.trim());
  }
}
