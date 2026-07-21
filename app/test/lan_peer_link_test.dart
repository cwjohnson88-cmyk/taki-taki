// LAN transport: discovery beacon, connect, framed exchange, disconnect.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:translation_app/pipeline/adapters/lan_peer_link.dart';
import 'package:translation_app/pipeline/peer_link.dart';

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

    final Peer p = await found.future.timeout(const Duration(seconds: 10));
    expect(p.name, 'FRONT-DESK');

    final Completer<void> joined = Completer<void>();
    join.events.listen((PeerEvent e) {
      if (e is PeerConnected && !joined.isCompleted) joined.complete();
    });
    await join.connect('customer', p.id);
    await joined.future.timeout(const Duration(seconds: 5));

    // joiner -> host (handshake-shaped payload)
    await join.send(p.id,
        Uint8List.fromList(utf8.encode('{"hs":1,"name":"customer","lang":"th"}')));
    expect(await hostGot.future.timeout(const Duration(seconds: 5)),
        contains('"lang":"th"'));

    // host -> joiner, including a large frame (tests the length-prefix reassembly)
    expect(hostPeerId, isNotNull);
    final String big = '{"t":"${'x' * 20000}"}';
    await host.send(hostPeerId!, Uint8List.fromList(utf8.encode(big)));
    expect((await joinGot.future.timeout(const Duration(seconds: 5))).length,
        big.length);

    await join.stop();
    await host.stop();
  });
}
