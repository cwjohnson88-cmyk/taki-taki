/// Offline license verification for Taki·Taki Desktop Pro.
///
/// The product is a ONE-TIME purchase the buyer OWNS and can license across
/// their company — so licensing must work forever with NO server phone-home.
/// A license key is a signed token the app verifies OFFLINE against an embedded
/// secret; no network, no expiry check against a backend.
///
/// Key format (grouped for readability, case ignored on the prefix):
///   `TAKI3-{base64url(payload)}.{base64url(r||s)}`
/// where payload = compact JSON {"c":company,"d":issueDate,"e":edition,"s":seats}
/// and the signature is ECDSA P-256 over the payload bytes (SHA-256), shipped as
/// the raw 64-byte r||s pair.
///
/// ASYMMETRIC ON PURPOSE. v1 (`TAKI2-`) signed with an HMAC whose secret was
/// compiled into the app AND into the minting script — so `strings` on the
/// shipped binary recovered it and anyone could mint unlimited site licenses.
/// Now the app holds ONLY the PUBLIC key: it can verify a key but cannot create
/// one. The private key lives with the seller (desktop/tools/, gitignored) and
/// never ships.
///
/// Seats/company are informational (shown as "Licensed to …"); the signature is
/// what gates. Mint keys with desktop/tools/mint_license.py.
///
/// Old TAKI2- keys no longer validate — anyone already holding one needs a
/// reissue. That is the point: they were forgeable.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:pointycastle/api.dart';
import 'package:pointycastle/digests/sha256.dart';
import 'package:pointycastle/ecc/api.dart';
import 'package:pointycastle/ecc/curves/secp256r1.dart';
import 'package:pointycastle/signers/ecdsa_signer.dart';

import '../app_prefs.dart';

/// The seller's ECDSA P-256 PUBLIC key (uncompressed SEC1 point, base64url).
///
/// Safe to ship: it can only VERIFY. The matching private key signs licenses and
/// must never leave the seller's machine. Replacing this invalidates every key
/// issued under the old pair, so rotate it only deliberately.
const String _kLicensePublicKey =
    'BC_TQ6UbAZ--4ILYA-C3jqWI_bsUAweewMO4A4IToV7hLYlB-t8JWZVgoAnouknhR8yxBZefYDrU0x6v03EecPg';

class LicenseInfo {
  const LicenseInfo(
      {required this.company,
      required this.issued,
      required this.edition,
      required this.seats});
  final String company;
  final String issued; // ISO date the key was minted
  final String edition; // e.g. "pro"
  final int seats; // 0 = site/unlimited

  bool get unlimited => seats <= 0;
}

class LicenseService {
  LicenseService._();
  static final LicenseService instance = LicenseService._();

  /// True once a valid key is loaded/activated. UI + premium gates listen to it.
  final ValueNotifier<bool> licensed = ValueNotifier<bool>(false);
  LicenseInfo? info;

  /// Load and verify any stored key at startup. Safe to call repeatedly.
  Future<void> load(AppPrefs prefs) async {
    final LicenseInfo? i = verify(prefs.licenseKey);
    info = i;
    licensed.value = i != null;
  }

  /// Activate a pasted key: verify, and if good, persist it. Returns the info on
  /// success, null on failure (caller shows an error).
  Future<LicenseInfo?> activate(AppPrefs prefs, String key) async {
    final LicenseInfo? i = verify(key);
    if (i == null) return null;
    await prefs.setLicenseKey(key.trim());
    info = i;
    licensed.value = true;
    return i;
  }

  Future<void> clear(AppPrefs prefs) async {
    await prefs.setLicenseKey('');
    info = null;
    licensed.value = false;
  }

  /// Verify a key OFFLINE. Returns [LicenseInfo] if the signature checks out,
  /// else null. Tolerant of the grouping the user sees (dashes, spaces, case in
  /// the prefix), but the base64url payload/sig segments are matched exactly.
  LicenseInfo? verify(String raw) {
    try {
      final String cleaned = raw.trim();
      if (cleaned.isEmpty) return null;
      // Split on '-' — prefix + payload + sig. The payload/sig are base64url
      // (no '-' in standard base64url alphabet? '-' IS in base64url!). So we
      // split only the FIRST and LAST segment off by locating the prefix and the
      // final '.' separator instead. Use '.' between payload and sig to be safe.
      // Only v3 (asymmetric) keys are accepted. A TAKI2- key is a v1 HMAC key,
      // which was forgeable — refuse it outright rather than half-honouring it.
      if (!cleaned.toUpperCase().startsWith('TAKI3-')) return null;
      final String body = cleaned.substring('TAKI3-'.length);
      final int dot = body.lastIndexOf('.');
      if (dot <= 0) return null;
      final String payloadB64 = body.substring(0, dot);
      final String sigB64 = body.substring(dot + 1);

      final Uint8List payloadBytes =
          Uint8List.fromList(base64Url.decode(_pad(payloadB64)));
      final Uint8List rs =
          Uint8List.fromList(base64Url.decode(_pad(sigB64)));
      if (rs.length != 64) return null; // r||s, 32 bytes each
      if (!_verifyEcdsa(payloadBytes, rs)) return null;

      final Map<String, dynamic> p =
          jsonDecode(utf8.decode(payloadBytes)) as Map<String, dynamic>;
      return LicenseInfo(
        company: (p['c'] ?? 'Licensed user').toString(),
        issued: (p['d'] ?? '').toString(),
        edition: (p['e'] ?? 'pro').toString(),
        seats: (p['s'] is int) ? p['s'] as int : int.tryParse('${p['s']}') ?? 0,
      );
    } catch (_) {
      return null;
    }
  }

  String _pad(String b64) {
    final int m = b64.length % 4;
    return m == 0 ? b64 : b64 + ('=' * (4 - m));
  }

  /// ECDSA P-256 / SHA-256 verification against the embedded public key.
  /// Returns false on ANY malformed input rather than throwing — a bad key is a
  /// bad key, not a crash.
  bool _verifyEcdsa(Uint8List payload, Uint8List rs) {
    try {
      final ECDomainParameters curve = ECCurve_secp256r1();
      final Uint8List sec1 =
          Uint8List.fromList(base64Url.decode(_pad(_kLicensePublicKey)));
      final ECPoint? point = curve.curve.decodePoint(sec1);
      if (point == null) return false;
      final ECDSASigner verifier = ECDSASigner(SHA256Digest())
        ..init(false, PublicKeyParameter<ECPublicKey>(
            ECPublicKey(point, curve)));
      return verifier.verifySignature(
          payload,
          ECSignature(_bigFrom(Uint8List.sublistView(rs, 0, 32)),
              _bigFrom(Uint8List.sublistView(rs, 32, 64))));
    } catch (_) {
      return false;
    }
  }

  static BigInt _bigFrom(Uint8List b) {
    BigInt r = BigInt.zero;
    for (final int x in b) {
      r = (r << 8) | BigInt.from(x);
    }
    return r;
  }
}
