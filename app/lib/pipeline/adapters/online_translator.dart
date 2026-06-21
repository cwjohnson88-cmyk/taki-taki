/// ONLINE MT adapter — STUB. No vendor wired yet.
///
/// Candidate vendors (tier spec §2) — UNVALIDATED defaults:
///   - Google Cloud Translation (LLM mode)
///   - DeepL (strong on EU pairs; native formal/informal toggle)
///
/// GUARDRAIL: no vendor SDK / model string / pricing assumption outside this file.
/// ASK before selecting (CLAUDE.md). The slang/register pass is NOT done here.
library;

import '../pipeline_events.dart';
import '../translator.dart';

class OnlineTranslator implements Translator {
  @override
  Stream<MtEvent> translate(String text, LangCode sourceLang, LangCode targetLang) {
    // TODO(vendor): call the chosen MT vendor; emit MtFinal (v1). Leave room to
    // emit MtPartial once prefix-translation lands (v1.1).
    throw UnimplementedError('OnlineTranslator: vendor not selected yet.');
  }
}
