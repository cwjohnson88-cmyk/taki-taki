/// The ONLY place in the app that knows app stores exist.
///
/// Everything else asks [Entitlements] what the user may do. That separation is
/// what lets the app run — and be tested — with no store at all: [FakeBilling]
/// grants instantly, which is how the tester build and every widget test work.
///
/// PRICES ARE NOT SET HERE. The store console is the source of truth for what a
/// product costs, in every currency and region; hardcoding a price in the app
/// means the day someone changes it in the console, the app lies to the user.
/// We ship product IDs and display whatever the store returns.
///
/// See docs/prd/pricing-and-gating.md for the model these products encode.
library;

import 'dart:async';

/// What the user just bought, if anything.
class PurchaseResult {
  const PurchaseResult.ok(this.productId)
      : cancelled = false,
        error = null;
  const PurchaseResult.cancelled()
      : productId = null,
        cancelled = true,
        error = null;
  const PurchaseResult.failed(this.error)
      : productId = null,
        cancelled = false;

  final String? productId;
  final bool cancelled;
  final String? error;

  bool get succeeded => productId != null;
}

/// A thing that can be bought, as the STORE describes it.
class StoreProduct {
  const StoreProduct({
    required this.id,
    required this.title,
    required this.price,
    this.description = '',
  });

  final String id;
  final String title;

  /// Already formatted and localized by the store ("$3.69", "€3,49", "฿129").
  /// Never build this string ourselves — currency, tax and rounding are the
  /// store's job and vary by country.
  final String price;
  final String description;
}

/// Product IDs. These strings must match the store consoles exactly, and can
/// never be changed once published — a renamed ID is a different product, and
/// every existing purchase of the old one stops being recognized.
abstract final class ProductIds {
  /// One-time, per language. Suffix with the language code: `lang.da`.
  static const String languagePrefix = 'lang.';
  static String language(String code) => '$languagePrefix$code';

  /// Auto-renewing monthly: switches the online/AI path on for OWNED languages.
  static const String monthlyPass = 'pass.monthly';

  /// Consumable: one day of unlimited seminar hosting.
  static const String seminarDay = 'seminar.day';

  /// Consumable: more cloud minutes after the soft cap. Priced at our cost plus
  /// the store's commission — see the PRD; the UI must say so plainly rather
  /// than claiming "at cost", which the store's cut makes untrue.
  static const String minutesTopUp = 'minutes.topup';
}

abstract interface class Billing {
  /// What the store says these products are, right now. Returns an empty list
  /// when the store is unreachable — callers show their own offline state
  /// rather than a screen full of blanks.
  Future<List<StoreProduct>> products(Set<String> ids);

  /// Buy one product. Completes when the purchase is finished, cancelled or
  /// failed — never throws for an ordinary decline.
  Future<PurchaseResult> buy(String productId);

  /// Re-grant everything this account already owns. Apple REQUIRES a visible
  /// restore control for non-consumables, and review rejects builds without it.
  Future<List<String>> restore();
}

/// Grants instantly, costs nothing, needs no store.
///
/// Used by the tester build and by tests. Deliberately the DEFAULT — a missing
/// real implementation should fail open in a build nobody has paid for, not
/// crash a traveller's app at a border crossing.
class FakeBilling implements Billing {
  FakeBilling({this.autoApprove = true});

  /// False simulates the user declining, for testing the refusal path.
  final bool autoApprove;
  final List<String> _owned = <String>[];

  @override
  Future<List<StoreProduct>> products(Set<String> ids) async => ids
      .map((String id) => StoreProduct(
          id: id, title: id, price: '—', description: 'test build'))
      .toList();

  @override
  Future<PurchaseResult> buy(String productId) async {
    if (!autoApprove) return const PurchaseResult.cancelled();
    _owned.add(productId);
    return PurchaseResult.ok(productId);
  }

  @override
  Future<List<String>> restore() async => List<String>.from(_owned);
}
