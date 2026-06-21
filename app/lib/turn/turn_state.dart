/// Turn model + states for the half-duplex take-turns loop (take-turns spec §2).
library;

import '../pipeline/pipeline_events.dart';

/// States of the turn state machine. The four turn states are
/// [capturing]→[translating]→[speaking]→[idle] (take-turns spec §2, §6);
/// [preparing] is a one-time warm-up (on-device model downloads) before the
/// first turn is possible. Any state may transition to [idle] on error/cancel.
enum TurnState { preparing, idle, capturing, translating, speaking }

/// Which way this turn flows. Direction is set per turn (take-turns spec §2, §4).
enum TurnDirection {
  /// Speaker uses the user's own language → render the other party's language.
  mineToTheirs,

  /// The other party speaks → render the user's language.
  theirsToMine,
}

/// An in-flight turn. Carries direction + the resolved language pair so the
/// pipeline stages don't have to re-derive it (take-turns spec §2).
class Turn {
  const Turn({
    required this.direction,
    required this.sourceLang,
    required this.targetLang,
  });

  final TurnDirection direction;
  final LangCode sourceLang;
  final LangCode targetLang;
}
