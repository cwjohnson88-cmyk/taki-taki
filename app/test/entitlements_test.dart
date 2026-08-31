/// The commercial model, pinned.
///
/// These assertions ARE the business rules. If one fails, either the model
/// changed on purpose (update the test and the doc comment in
/// entitlements.dart together) or someone is about to give away the product /
/// bill the operator for a language nobody bought.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/entitlements/entitlements.dart';

Entitlements _e({
  String? native = 'en',
  Set<String> free = const <String>{},
  Set<String> bought = const <String>{},
  bool subscribed = false,
}) =>
    Entitlements(
      nativeLang: native,
      freePicks: free,
      purchased: bought,
      subscribed: subscribed,
    );

void main() {
  group('free tier', () {
    test('your own language is always owned', () {
      expect(_e().owns('en'), isTrue);
    });

    test('own language + exactly 2 free choices', () {
      expect(Entitlements.freeChoices, 2);
      final Entitlements e = _e(free: <String>{'th', 'es'});
      expect(e.owned, <String>{'en', 'th', 'es'});
      expect(e.freeSlotsLeft, 0);
    });

    test('a 4th language must be bought once the free slots are gone', () {
      final Entitlements e = _e(free: <String>{'th', 'es'});
      expect(e.owns('da'), isFalse);
      expect(e.mustPurchase('da'), isTrue);
      expect(e.canClaimFree('da'), isFalse);
    });

    test('free languages work fully OFFLINE and forever — no expiry concept', () {
      final Entitlements e = _e(free: <String>{'th'});
      expect(e.owns('th'), isTrue); // nothing here can revoke it
    });
  });

  group('subscription switches on the cloud, never grants languages', () {
    test('subscribing does NOT unlock a language you never bought', () {
      final Entitlements e = _e(free: <String>{'th'}, subscribed: true);
      expect(e.owns('da'), isFalse,
          reason: 'the monthly pass enhances owned packs only');
      expect(e.cloudFor('da'), isFalse,
          reason: 'CRITICAL: cloud for an unowned language bills the operator '
              'for something nobody paid for');
    });

    test('subscribing turns the cloud on for languages you DO own', () {
      final Entitlements e =
          _e(free: <String>{'th'}, bought: <String>{'da'}, subscribed: true);
      expect(e.cloudFor('th'), isTrue);
      expect(e.cloudFor('da'), isTrue);
      expect(e.cloudFor('en'), isTrue);
    });

    test('owning without subscribing stays strictly offline', () {
      final Entitlements e = _e(bought: <String>{'da'});
      expect(e.owns('da'), isTrue);
      expect(e.cloudFor('da'), isFalse,
          reason: 'spec: offline tiers never call a cloud engine, even online');
    });
  });

  group('purchased packs', () {
    test('are unlimited and independent of the free slots', () {
      final Entitlements e = _e(
          free: <String>{'th', 'es'},
          bought: <String>{'da', 'fr', 'ja', 'ko', 'ar'});
      expect(e.owned.length, 8); // en + 2 free + 5 bought
      expect(e.freeSlotsLeft, 0);
    });
  });

  group('tester override', () {
    test('unlocks every language and the cloud', () {
      const Entitlements e = Entitlements.everything();
      expect(e.owns('anything'), isTrue);
      expect(e.cloudFor('anything'), isTrue);
      expect(e.mustPurchase('anything'), isFalse);
    });
  });
}
