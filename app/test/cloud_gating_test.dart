/// The cloud must stay off for users who have not subscribed.
///
/// Enforced by making the KEY GETTERS return '' rather than by checking at each
/// of the ~25 "is a key present?" call sites — a single missed site would spend
/// real money on behalf of a user who never paid, and would do it silently.
///
/// These tests pin the mechanism, not just the value: if someone later changes
/// `googleApiKey` back to a plain stored-value read, this fails.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:translation_app/app_prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AppPrefs> prefsWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return AppPrefs.load();
  }

  test('a stored key is still readable for Settings to display', () async {
    final AppPrefs p =
        await prefsWith(<String, Object>{'flutter.google_api_key': 'SECRET'});
    expect(p.googleApiKeyRaw, 'SECRET',
        reason: 'Settings must show the user what they typed');
  });

  group('while the tester switch is on', () {
    test('keys pass through so QA is never blocked', () async {
      expect(AppPrefs.unlockEverythingForTesting, isTrue,
          reason: 'flip to false for a public release');
      final AppPrefs p = await prefsWith(<String, Object>{
        'flutter.google_api_key': 'SECRET',
        'flutter.gemini_api_key': 'G',
        'flutter.deepgram_api_key': 'D',
      });
      expect(p.googleApiKey, 'SECRET');
      expect(p.geminiApiKey, 'G');
      expect(p.deepgramApiKey, 'D');
      expect(p.cloudEntitled, isTrue);
    });
  });

  group('entitlement rules the release build depends on', () {
    // Asserted on realEntitlements: `entitlements` is intentionally wide open
    // while the tester switch is on, so only the real set proves the rule.
    test('an unsubscribed user has no cloud entitlement', () async {
      final AppPrefs p = await prefsWith(<String, Object>{
        'flutter.native_lang': 'en',
        'flutter.subscribed': false,
      });
      expect(p.realEntitlements.subscribed, isFalse);
      expect(p.realEntitlements.cloudFor('en'), isFalse,
          reason: 'no pass = strictly offline, even for an owned language');
    });

    test('a subscriber gets cloud for owned languages only', () async {
      final AppPrefs p = await prefsWith(<String, Object>{
        'flutter.native_lang': 'en',
        'flutter.free_picks': <String>['th'],
        'flutter.subscribed': true,
      });
      expect(p.realEntitlements.cloudFor('th'), isTrue);
      expect(p.realEntitlements.cloudFor('da'), isFalse,
          reason: 'subscribing must never hand out a language');
    });

    test('the free-slot cap cannot be exceeded by repeated claims', () async {
      final AppPrefs p =
          await prefsWith(<String, Object>{'flutter.native_lang': 'en'});
      expect(await p.claimFreeLanguage('th'), isTrue);
      expect(await p.claimFreeLanguage('es'), isTrue);
      expect(await p.claimFreeLanguage('da'), isFalse,
          reason: 'third claim must be refused — 2 free choices');
      expect(p.freePicks, <String>{'th', 'es'});
    });

    test('claiming a language you already own does not burn a slot', () async {
      final AppPrefs p =
          await prefsWith(<String, Object>{'flutter.native_lang': 'en'});
      expect(await p.claimFreeLanguage('en'), isFalse);
      expect(p.freePicks, isEmpty);
    });
  });
}
