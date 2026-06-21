/// Optional capability: an engine that needs a one-time setup before it can run
/// (e.g. downloading on-device models) implements this so the app can warm up —
/// and show progress — BEFORE the first turn, instead of blocking mid-turn.
///
/// It is deliberately separate from the stage interfaces: engines that need no
/// setup (most cloud adapters) simply don't implement it, and the TurnMachine
/// checks `is Preparable` at runtime.
library;

import 'pipeline_events.dart';

abstract interface class Preparable {
  /// Ensure everything needed to serve [languages] is ready (models downloaded,
  /// caches warm). Safe to call repeatedly; should be a fast no-op once ready.
  Future<void> prepare(Iterable<LangCode> languages);
}
