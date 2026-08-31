/// License verification: the app must accept keys the seller minted and reject
/// everything else — crucially including keys forged with the OLD, extractable
/// HMAC secret.
///
/// v1 (`TAKI2-`) signed with a shared secret that was compiled into both the
/// minting script AND the shipped binary, so `strings` recovered it and anyone
/// could mint unlimited site licenses. v3 is ECDSA P-256: the app holds only the
/// public key, so it can verify but not create.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/license/license_service.dart';

/// Minted with desktop/tools/mint_license.py against the OWNER'S signing key
/// (regenerated 2026-08-11 so no secret an assistant produced is in the chain).
/// Company "Acme Events Co.", 25 seats, issued 2026-07-29.
const String kGenuineKey =
    'TAKI3-eyJjIjoiQWNtZSBFdmVudHMgQ28uIiwiZCI6IjIwMjYtMDctMjkiLCJlIjoicHJvIiwicyI6MjV9'
    '.vAiVHFC4EAny5ocsFtCZQ4TlvZNi0CZ61Z7zC156Gctyf5vyIUwJUUZq1BU6bu79BVjdhMv7cJPHuECDoHPbXQ';

void main() {
  final LicenseService svc = LicenseService.instance;

  test('accepts a genuinely minted key and reads its payload', () {
    final LicenseInfo? info = svc.verify(kGenuineKey);
    expect(info, isNotNull, reason: 'a real key must validate');
    expect(info!.company, 'Acme Events Co.');
    expect(info.seats, 25);
    expect(info.unlimited, isFalse);
    expect(info.edition, 'pro');
  });

  test('rejects a key whose PAYLOAD was edited (seat/company escalation)', () {
    // The attack that matters commercially: take a real 25-seat key and try to
    // turn it into a site-unlimited one. The signature must no longer match.
    final LicenseInfo? real = svc.verify(kGenuineKey);
    expect(real!.seats, 25);

    final int dot = kGenuineKey.lastIndexOf('.');
    final String sig = kGenuineKey.substring(dot); // keep the real signature
    // A payload claiming unlimited seats for the same company.
    const String forgedPayload =
        'eyJjIjoiQWNtZSBFdmVudHMgQ28uIiwiZCI6IjIwMjYtMDctMjkiLCJlIjoicHJvIiwicyI6MH0';
    expect(svc.verify('TAKI3-$forgedPayload$sig'), isNull,
        reason: 'an edited payload must not validate');
  });

  test('rejects a tampered signature', () {
    final int dot = kGenuineKey.lastIndexOf('.');
    final String payload = kGenuineKey.substring(0, dot);
    // Flip a character in the signature.
    final String sig = kGenuineKey.substring(dot + 1);
    final String flipped =
        (sig[0] == 'A' ? 'B' : 'A') + sig.substring(1);
    expect(svc.verify('$payload.$flipped'), isNull);
  });

  test('rejects legacy TAKI2 keys outright (they were forgeable)', () {
    // A well-formed v1 key signed with the leaked secret. Honouring these would
    // defeat the whole migration, so the prefix itself is refused.
    const String legacy =
        'TAKI2-eyJjIjoiRnJlZWxvYWRlciIsImQiOiIyMDI2LTAxLTAxIiwiZSI6InBybyIsInMiOjB9'
        '.AAAAAAAAAAAAAAAAAAAAAA';
    expect(svc.verify(legacy), isNull);
  });

  test('rejects junk without throwing', () {
    for (final String bad in <String>[
      '',
      '   ',
      'nonsense',
      'TAKI3-',
      'TAKI3-notbase64!!!.alsonot',
      'TAKI3-eyJjIjoiWCJ9', // no signature segment at all
      'TAKI3-eyJjIjoiWCJ9.', // empty signature
      'TAKI3-eyJjIjoiWCJ9.AAAA', // signature too short (needs 64 raw bytes)
    ]) {
      expect(svc.verify(bad), isNull, reason: 'must reject: "$bad"');
    }
  });
}
