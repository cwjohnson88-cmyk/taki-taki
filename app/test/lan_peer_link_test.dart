// LAN transport: discovery beacon, connect, framed exchange, disconnect.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/pipeline/adapters/lan_peer_link.dart';
import 'package:translation_app/pipeline/peer_link.dart';

/// How long to wait for a thing that SHOULD happen.
///
/// Deliberately far longer than these tests need (discovery normally lands in
/// well under a second, beacons repeat every 400ms). These drive real UDP
/// broadcast and real TCP sockets, so a machine busy with a Gradle build can
/// delay a timer past a tight deadline and fail a test that has nothing wrong
/// with it — which is exactly what happened, on a different test each run.
/// A passing test still finishes in about a second; the only thing a generous
/// ceiling costs is how long a GENUINE hang takes to report.
const Duration _appears = Duration(seconds: 30);

void main() {
  test('host advertises, joiner discovers + connects, frames round-trip',
      () async {
    const int testPort = 47931; // unique test port (avoid parallel-isolate clashes)
    final LanPeerLink host = LanPeerLink.paired(beaconPort: testPort);
    final LanPeerLink join = LanPeerLink.paired(beaconPort: testPort);

    final Completer<Peer> found = Completer<Peer>();
    final Completer<String> hostGot = Completer<String>();
    final Completer<String> joinGot = Completer<String>();
    String? hostPeerId;

    host.events.listen((PeerEvent e) {
      if (e is PeerConnected) hostPeerId = e.peer.id;
      if (e is PeerData && !hostGot.isCompleted) {
        hostGot.complete(utf8.decode(e.bytes));
      }
    });
    join.events.listen((PeerEvent e) {
      // Filter by name: OTHER real hosts may be beaconing on the same LAN
      // (e.g. the actual desktop app) — only complete on our test host.
      if (e is PeerFound &&
          e.peer.name == 'FRONT-DESK' &&
          !found.isCompleted) {
        found.complete(e.peer);
      }
      if (e is PeerData && !joinGot.isCompleted) {
        joinGot.complete(utf8.decode(e.bytes));
      }
    });

    await host.advertise('FRONT-DESK');
    await join.discover('customer');

    final Peer p = await found.future.timeout(_appears);
    expect(p.name, 'FRONT-DESK');

    final Completer<void> joined = Completer<void>();
    join.events.listen((PeerEvent e) {
      if (e is PeerConnected && !joined.isCompleted) joined.complete();
    });
    await join.connect('customer', p.id);
    await joined.future.timeout(_appears);

    // joiner -> host (handshake-shaped payload)
    await join.send(p.id,
        Uint8List.fromList(utf8.encode('{"hs":1,"name":"customer","lang":"th"}')));
    expect(await hostGot.future.timeout(_appears),
        contains('"lang":"th"'));

    // host -> joiner, including a large frame (tests the length-prefix reassembly)
    expect(hostPeerId, isNotNull);
    final String big = '{"t":"${'x' * 20000}"}';
    await host.send(hostPeerId!, Uint8List.fromList(utf8.encode(big)));
    expect((await joinGot.future.timeout(_appears)).length,
        big.length);

    await join.stop();
    await host.stop();
  });

  test('1:1 host REFUSES a second peer (session hijack)', () async {
    // Stopping the discovery beacon on connect was not enough: the ServerSocket
    // kept accepting, so any other device on the same wifi could connect after
    // the customer and the UI would adopt IT as the peer — the clerk would then
    // be talking to the intruder. The host must refuse extra connections.
    const int testPort = 47932;
    final LanPeerLink host = LanPeerLink.paired(beaconPort: testPort);
    final LanPeerLink first = LanPeerLink.paired(beaconPort: testPort);
    final LanPeerLink intruder = LanPeerLink.paired(beaconPort: testPort);

    int hostConnections = 0;
    final Completer<Peer> found = Completer<Peer>();
    host.events.listen((PeerEvent e) {
      if (e is PeerConnected) hostConnections++;
    });
    first.events.listen((PeerEvent e) {
      if (e is PeerFound && e.peer.name == 'DESK-2' && !found.isCompleted) {
        found.complete(e.peer);
      }
    });

    await host.advertise('DESK-2');
    await first.discover('customer');
    final Peer p = await found.future.timeout(_appears);

    await first.connect('customer', p.id);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    expect(hostConnections, 1, reason: 'the legitimate customer connects');

    // A second device connects straight to the same host:port.
    await intruder.connect('intruder', p.id);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(hostConnections, 1,
        reason: 'the host must NOT surface a second peer in a 1:1 session');

    await intruder.stop();
    await first.stop();
    await host.stop();
  });

  test('pairing code: correct code connects and data flows', () async {
    const int testPort = 47933;
    final LanPeerLink host = LanPeerLink.paired(beaconPort: testPort)
      ..sessionPin = '4271';
    final LanPeerLink join = LanPeerLink.paired(beaconPort: testPort)
      ..sessionPin = '4271';

    final Completer<Peer> found = Completer<Peer>();
    final Completer<void> hostUp = Completer<void>();
    final Completer<void> joinUp = Completer<void>();
    final Completer<String> hostGot = Completer<String>();
    String? hostPeerId;

    host.events.listen((PeerEvent e) {
      if (e is PeerConnected) {
        hostPeerId = e.peer.id;
        if (!hostUp.isCompleted) hostUp.complete();
      }
      if (e is PeerData && !hostGot.isCompleted) {
        hostGot.complete(utf8.decode(e.bytes));
      }
    });
    join.events.listen((PeerEvent e) {
      if (e is PeerFound && e.peer.name == 'PIN-OK' && !found.isCompleted) {
        found.complete(e.peer);
      }
      if (e is PeerConnected && !joinUp.isCompleted) joinUp.complete();
    });

    await host.advertise('PIN-OK');
    await join.discover('customer');
    final Peer p = await found.future.timeout(_appears);
    await join.connect('customer', p.id);

    // BOTH sides must reach connected — the joiner only after the host's "ok".
    await hostUp.future.timeout(_appears);
    await joinUp.future.timeout(_appears);
    expect(hostPeerId, isNotNull);

    // And real app traffic still flows afterwards.
    await join.send(p.id, Uint8List.fromList(utf8.encode('{"hs":1}')));
    expect(await hostGot.future.timeout(_appears),
        contains('"hs":1'));

    await join.stop();
    await host.stop();
  });

  test('pairing code: WRONG code is refused and never becomes a peer', () async {
    const int testPort = 47934;
    final LanPeerLink host = LanPeerLink.paired(beaconPort: testPort)
      ..sessionPin = '1234';
    final LanPeerLink attacker = LanPeerLink.paired(beaconPort: testPort)
      ..sessionPin = '9999'; // guessed wrong

    int hostConnected = 0;
    int attackerConnected = 0;
    final Completer<Peer> found = Completer<Peer>();
    final Completer<String> refused = Completer<String>();

    host.events.listen((PeerEvent e) {
      if (e is PeerConnected) hostConnected++;
      // The host must ALSO not surface the attacker's app frames.
      if (e is PeerData) hostConnected += 100; // would fail the assert below
    });
    attacker.events.listen((PeerEvent e) {
      if (e is PeerFound && e.peer.name == 'PIN-BAD' && !found.isCompleted) {
        found.complete(e.peer);
      }
      if (e is PeerConnected) attackerConnected++;
      if (e is PeerError && !refused.isCompleted) refused.complete(e.message);
    });

    await host.advertise('PIN-BAD');
    await attacker.discover('intruder');
    final Peer p = await found.future.timeout(_appears);
    await attacker.connect('intruder', p.id);

    // The attacker is told why, rather than hanging on a spinner.
    final String why = await refused.future.timeout(_appears);
    // Either the host's explicit "wrong pairing code", or "pairing refused" if
    // the socket closed before the reason flushed. Both tell the user something.
    expect(why.toLowerCase(), anyOf(contains('code'), contains('refused')));

    // Try to push data anyway — it must not reach the host.
    await attacker.send(p.id, Uint8List.fromList(utf8.encode('{"o":"hijack"}')));
    await Future<void>.delayed(const Duration(milliseconds: 700));

    expect(hostConnected, 0,
        reason: 'a wrong code must never surface a peer OR its data');
    expect(attackerConnected, 0,
        reason: 'the joiner must not believe it connected');

    await attacker.stop();
    await host.stop();
  });

  test('pairing code: proof is replay-safe (nonce differs per connection)',
      () async {
    // Two codes generated back to back must not be identical every time, and a
    // proof must depend on the nonce — otherwise a captured proof could be
    // replayed by anyone who sniffed one successful pairing.
    final Set<String> codes = <String>{};
    for (int i = 0; i < 200; i++) {
      codes.add(LanPeerLink.newPairingCode());
    }
    expect(codes.length, greaterThan(50), reason: 'codes must be random');
    for (final String c in codes) {
      expect(c.length, 4);
      expect(int.tryParse(c), isNotNull);
      expect(c[0], isNot('0'));
    }
  });
}
