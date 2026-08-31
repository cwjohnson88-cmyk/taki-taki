#!/usr/bin/env python3
"""Mint a Taki·Taki Desktop Pro license key (offline-verifiable).

ASYMMETRIC — this is the whole point.

v1 (`TAKI2-`) signed with an HMAC whose secret was compiled into BOTH this script
and the shipped app. `strings` on the binary recovered it, so any buyer could mint
unlimited site-unlimited licenses for free. Fixed by moving to ECDSA P-256:

  * THIS script holds the PRIVATE key and can create licenses.
  * The app holds only the PUBLIC key and can only verify them.

The private key must never be committed or shipped. It lives at the path below
(gitignored). Back it up: losing it means you can't issue keys any more, leaking
it means anyone can.

Setup (once):
    python mint_license.py --init      # writes the keypair and prints the public
                                       # key to paste into
                                       # app/lib/license/license_service.dart

Usage:
    python mint_license.py --company "Bangkok Airways" --seats 0
    python mint_license.py --company "Acme Events Co." --seats 25

--seats 0 = site/unlimited. Prints the key to paste into the app's Activate
License screen.
"""
import argparse
import base64
import datetime
import json
import os
import sys

try:
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec, utils as asy
except ImportError as e:
    # Report WHICH interpreter failed and WHY. A bare "install cryptography"
    # is useless when the package is installed for a different python than the
    # one on PATH — which is the usual cause, and what happened here.
    sys.exit(
        f'Cannot import cryptography.\n'
        f'  reason      : {e}\n'
        f'  interpreter : {sys.executable}\n'
        f'  version     : {sys.version.split()[0]}\n\n'
        f'Install it for THIS interpreter:\n'
        f'  "{sys.executable}" -m pip install cryptography'
    )

HERE = os.path.dirname(os.path.abspath(__file__))
# Gitignored. Override with TAKI_LICENSE_KEY to keep it on a USB stick instead.
KEY_PATH = os.environ.get(
    'TAKI_LICENSE_KEY', os.path.join(HERE, 'taki_license_signing_key.pem'))


def b64url_nopad(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b'=').decode('ascii')


def public_key_b64(priv) -> str:
    """Uncompressed SEC1 point (0x04 || X || Y) — exactly what the app embeds."""
    n = priv.public_key().public_numbers()
    sec1 = b'\x04' + n.x.to_bytes(32, 'big') + n.y.to_bytes(32, 'big')
    return b64url_nopad(sec1)


def load_key():
    if not os.path.exists(KEY_PATH):
        sys.exit(f'No signing key at {KEY_PATH}\n'
                 f'Run:  python mint_license.py --init')
    with open(KEY_PATH, 'rb') as f:
        return serialization.load_pem_private_key(f.read(), password=None)


def init_keypair(force: bool = False) -> None:
    if os.path.exists(KEY_PATH) and not force:
        print(f'Key already exists: {KEY_PATH}')
        print('Public key (embed in license_service.dart as _kLicensePublicKey):')
        print(' ', public_key_b64(load_key()))
        print('\nRe-run with --init --force to REPLACE it. That invalidates every '
              'key already issued.')
        return
    priv = ec.generate_private_key(ec.SECP256R1())
    pem = priv.private_bytes(serialization.Encoding.PEM,
                             serialization.PrivateFormat.PKCS8,
                             serialization.NoEncryption())
    with open(KEY_PATH, 'wb') as f:
        f.write(pem)
    try:
        os.chmod(KEY_PATH, 0o600)
    except Exception:
        pass  # best effort on Windows
    print(f'PRIVATE key written to {KEY_PATH}')
    print('  -> back this up; never commit it, never ship it.')
    print('\nPUBLIC key — paste into app/lib/license/license_service.dart as')
    print('_kLicensePublicKey:')
    print(' ', public_key_b64(priv))


def mint(priv, company: str, issued: str, edition: str, seats: int) -> str:
    payload = json.dumps(
        {'c': company, 'd': issued, 'e': edition, 's': seats},
        separators=(',', ':'), ensure_ascii=False).encode('utf-8')
    der = priv.sign(payload, ec.ECDSA(hashes.SHA256()))
    r, s = asy.decode_dss_signature(der)
    # Ship the raw r||s pair so the app needs no ASN.1 parser.
    rs = r.to_bytes(32, 'big') + s.to_bytes(32, 'big')
    return f'TAKI3-{b64url_nopad(payload)}.{b64url_nopad(rs)}'


def main():
    ap = argparse.ArgumentParser(description='Mint a Taki Desktop Pro license.')
    ap.add_argument('--init', action='store_true',
                    help='create the signing keypair and print the public key')
    ap.add_argument('--force', action='store_true',
                    help='with --init: overwrite the existing key')
    ap.add_argument('--company', help='Licensee / company name')
    ap.add_argument('--issued', default=None,
                    help='Issue date YYYY-MM-DD (default: today)')
    ap.add_argument('--edition', default='pro')
    ap.add_argument('--seats', type=int, default=0, help='0 = site/unlimited')
    a = ap.parse_args()

    if a.init:
        init_keypair(force=a.force)
        return 0
    if not a.company:
        ap.error('--company is required (or use --init)')

    issued = a.issued or datetime.date.today().isoformat()
    key = mint(load_key(), a.company, issued, a.edition, a.seats)
    print()
    print(f'  Company : {a.company}')
    print(f'  Issued  : {issued}')
    print(f'  Edition : {a.edition}')
    print(f'  Seats   : {"site/unlimited" if a.seats <= 0 else a.seats}')
    print()
    print('  LICENSE KEY (send to customer):')
    print(f'  {key}')
    print()
    return 0


if __name__ == '__main__':
    sys.exit(main())
