/// What this user is allowed to do — the whole commercial model in one place.
///
/// THE MODEL (owner's decision, 2026-08-12; see
/// docs/tier-and-pipeline-build-spec.md §3):
///
///   • FREE      — your own language + [freeChoices] you pick = 3 packs.
///                 Fully offline, forever, including while travelling. No payment,
///                 no expiry, not crippled.
///   • PACKS     — buy any number of extra languages, one-time. Still OFFLINE.
///   • SUBSCRIBE — a monthly pass that switches the ONLINE / AI experience on for
///                 the packs you ALREADY OWN. It never grants a language.
///
/// The shape is deliberate: a tourist pays the monthly fee only for the weeks
/// they actually travel, and keeps a genuinely useful free app the rest of the
/// time.
///
/// WHY THIS TYPE EXISTS AT ALL: the spec's hard rule is that offline tiers
/// **never call a cloud engine, even when connected** — that is what makes them
/// cost ~zero to serve. Without a single place to ask "may this language use the
/// cloud?", that rule gets violated by accident: before this existed, declining a
/// language's audio silently fell through to paid cloud synthesis, so an
/// un-owned language billed the operator on every tap.
///
/// Expressed as a flat capability set resolved at runtime — NOT as tier
/// inheritance — exactly as the spec requires, so an à-la-carte pack can attach
/// to any tier.
library;

/// A read-only snapshot of what the user may do.
class Entitlements {
  const Entitlements({
    required this.nativeLang,
    required this.freePicks,
    required this.purchased,
    required this.subscribed,
    this.unlockAll = false,
  });

  /// Everything open. Used for internal/tester builds so QA is never blocked by
  /// the paywall, and as the honest answer for a developer build.
  const Entitlements.everything()
      : nativeLang = null,
        freePicks = const <String>{},
        purchased = const <String>{},
        subscribed = true,
        unlockAll = true;

  /// Always owned — you cannot be locked out of your own language.
  final String? nativeLang;

  /// The free languages the user chose. Capped at [freeChoices] on write.
  final Set<String> freePicks;

  /// One-time purchases. Offline use only unless [subscribed].
  final Set<String> purchased;

  /// Monthly pass: turns ON the online/AI path — for owned languages only.
  final bool subscribed;

  /// Tester/developer override: treat everything as owned and subscribed.
  final bool unlockAll;

  /// How many languages the user picks for free, on top of their own.
  static const int freeChoices = 2;

  /// Languages this user owns, including their own.
  Set<String> get owned => <String>{
        if (nativeLang != null) nativeLang!,
        ...freePicks,
        ...purchased,
      };

  /// May this language be used at all?
  bool owns(String code) => unlockAll || owned.contains(code);

  /// May this language use CLOUD engines (ASR/MT/TTS/LLM)?
  ///
  /// Both conditions are required: a subscriber does not get languages they
  /// never bought, and an owner without a subscription stays fully offline.
  /// Every cloud adapter should gate on this rather than merely on "is a key
  /// present" — otherwise an unsubscribed user silently spends cloud budget.
  bool cloudFor(String code) => unlockAll || (subscribed && owns(code));

  /// Free slots left, for the first-run picker and the store screen.
  int get freeSlotsLeft => (freeChoices - freePicks.length).clamp(0, freeChoices);

  /// True when this language would have to be bought (not owned, no free slot).
  bool mustPurchase(String code) => !owns(code) && freeSlotsLeft == 0;

  /// True when the user could claim this language with a remaining free slot.
  bool canClaimFree(String code) => !owns(code) && freeSlotsLeft > 0;

  @override
  String toString() => unlockAll
      ? 'Entitlements(ALL UNLOCKED)'
      : 'Entitlements(owned: ${owned.length}, subscribed: $subscribed, '
          'freeSlotsLeft: $freeSlotsLeft)';
}
