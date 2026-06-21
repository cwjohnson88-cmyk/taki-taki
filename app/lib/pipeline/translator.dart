/// Stage 2 of the live pipeline: source text → target text.
///
/// Contract from take-turns spec §3. The return type is a stream so prefix
/// translation (v1.1 optimization) drops in without changing call sites; v1 may
/// emit a single [MtFinal].
///
/// IMPORTANT: the slang / register pass is a SEPARATE engine and is NOT on the
/// live critical path. Do not fold register rewriting into this interface — it
/// wraps the Translator later, off the live loop (CLAUDE.md guardrails).
library;

import 'pipeline_events.dart';

abstract interface class Translator {
  /// Translate [text] from [sourceLang] to [targetLang]. Streams [MtPartial]s
  /// (optional) then one [MtFinal].
  Stream<MtEvent> translate(String text, LangCode sourceLang, LangCode targetLang);
}
