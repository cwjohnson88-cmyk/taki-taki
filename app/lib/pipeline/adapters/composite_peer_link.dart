/// Runs several [PeerLink] transports as one — a phone's Phone Link list can
/// then show BOTH nearby phones (Google Nearby) and computers hosting Counter
/// Mode (LAN) at the same time. Endpoint ids are namespaced with the transport
/// index ("0|abc") so connect/send route back to the transport that found them.
library;

import 'dart:async';
import 'dart:typed_data';

import '../peer_link.dart';

class CompositePeerLink implements PeerLink {
  CompositePeerLink(this._links) {
    for (int i = 0; i < _links.length; i++) {
      _subs.add(_links[i].events.listen((PeerEvent e) => _forward(i, e)));
    }
  }

  final List<PeerLink> _links;
  final List<StreamSubscription<PeerEvent>> _subs =
      <StreamSubscription<PeerEvent>>[];
  final StreamController<PeerEvent> _out =
      StreamController<PeerEvent>.broadcast();

  @override
  Stream<PeerEvent> get events => _out.stream;

  String _tag(int i, String id) => '$i|$id';

  (int, String) _untag(String id) {
    final int bar = id.indexOf('|');
    return (int.parse(id.substring(0, bar)), id.substring(bar + 1));
  }

  void _forward(int i, PeerEvent e) {
    if (_out.isClosed) return;
    _out.add(switch (e) {
      PeerFound(:final peer) =>
        PeerFound(Peer(_tag(i, peer.id), peer.name)),
      PeerLost(:final id) => PeerLost(_tag(i, id)),
      PeerConnecting(:final peer) =>
        PeerConnecting(Peer(_tag(i, peer.id), peer.name)),
      PeerConnected(:final peer) =>
        PeerConnected(Peer(_tag(i, peer.id), peer.name)),
      PeerDisconnected(:final id) => PeerDisconnected(_tag(i, id)),
      PeerData(:final id, :final bytes) => PeerData(_tag(i, id), bytes),
      PeerError() => e,
    });
  }

  @override
  Future<void> advertise(String myName) async {
    for (final PeerLink l in _links) {
      await l.advertise(myName);
    }
  }

  @override
  Future<void> discover(String myName) async {
    for (final PeerLink l in _links) {
      await l.discover(myName);
    }
  }

  @override
  Future<void> connect(String myName, String endpointId) {
    final (int i, String id) = _untag(endpointId);
    return _links[i].connect(myName, id);
  }

  @override
  Future<void> send(String endpointId, Uint8List bytes) {
    final (int i, String id) = _untag(endpointId);
    return _links[i].send(id, bytes);
  }

  @override
  Future<void> stop() async {
    for (final StreamSubscription<PeerEvent> s in _subs) {
      await s.cancel();
    }
    for (final PeerLink l in _links) {
      await l.stop();
    }
    if (!_out.isClosed) await _out.close();
  }
}
