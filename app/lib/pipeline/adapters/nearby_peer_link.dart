/// Offline phone-to-phone transport via Google Nearby Connections (Bluetooth +
/// Wi-Fi Direct). Implements [PeerLink]. No internet, no server.
///
/// Strategy is configurable: P2P_POINT_TO_POINT (1:1 paired conversation) or
/// P2P_STAR (1:many — a seminar host broadcasting to listeners). Connections
/// auto-accept (no PIN dialog) for smooth pairing. All `nearby_connections` types
/// stay in this file.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:nearby_connections/nearby_connections.dart';

import '../peer_link.dart';

class NearbyPeerLink implements PeerLink {
  NearbyPeerLink._(this._strategy, this._serviceId,
      {this.keepAdvertising = false});

  /// 1:1 paired conversation (two phones, each hears the other).
  factory NearbyPeerLink.paired() =>
      NearbyPeerLink._(Strategy.P2P_POINT_TO_POINT, 'co.translationapp.paired');

  /// Seminar HOST — one-to-many broadcast; keeps advertising for more listeners.
  factory NearbyPeerLink.seminarHost() => NearbyPeerLink._(
      Strategy.P2P_STAR, 'co.translationapp.seminar',
      keepAdvertising: true);

  /// Seminar LISTENER — discovers + connects to a host.
  factory NearbyPeerLink.seminarListener() =>
      NearbyPeerLink._(Strategy.P2P_STAR, 'co.translationapp.seminar');

  final String _serviceId;
  final Strategy _strategy;
  final bool keepAdvertising;

  final Nearby _nearby = Nearby();
  final StreamController<PeerEvent> _out = StreamController<PeerEvent>.broadcast();
  final Set<String> _connected = {};

  @override
  Stream<PeerEvent> get events => _out.stream;

  void _emit(PeerEvent e) {
    if (!_out.isClosed) _out.add(e);
  }

  @override
  Future<void> advertise(String myName) async {
    try {
      final bool ok = await _nearby.startAdvertising(
        myName,
        _strategy,
        serviceId: _serviceId,
        onConnectionInitiated: _onConnectionInitiated,
        onConnectionResult: _onConnectionResult,
        onDisconnected: _onDisconnected,
      );
      debugPrint('[peer] startAdvertising("$myName") -> $ok');
    } catch (e) {
      debugPrint('[peer] advertise EXCEPTION: $e');
      _emit(PeerError('advertise failed: $e'));
    }
  }

  @override
  Future<void> discover(String myName) async {
    try {
      final bool ok = await _nearby.startDiscovery(
        myName,
        _strategy,
        serviceId: _serviceId,
        onEndpointFound: (String id, String name, String serviceId) {
          debugPrint('[peer] FOUND $name ($id)');
          _emit(PeerFound(Peer(id, name)));
        },
        onEndpointLost: (String? id) {
          if (id != null) _emit(PeerLost(id));
        },
      );
      debugPrint('[peer] startDiscovery("$myName") -> $ok');
    } catch (e) {
      debugPrint('[peer] discover EXCEPTION: $e');
      _emit(PeerError('discover failed: $e'));
    }
  }

  @override
  Future<void> connect(String myName, String endpointId) async {
    try {
      await _nearby.stopDiscovery();
      await _nearby.requestConnection(
        myName,
        endpointId,
        onConnectionInitiated: _onConnectionInitiated,
        onConnectionResult: _onConnectionResult,
        onDisconnected: _onDisconnected,
      );
    } catch (e) {
      _emit(PeerError('connect failed: $e'));
    }
  }

  // Both sides get this when a connection is initiated → auto-accept.
  void _onConnectionInitiated(String id, ConnectionInfo info) {
    _emit(PeerConnecting(Peer(id, info.endpointName)));
    _nearby.acceptConnection(
      id,
      onPayLoadRecieved: (String endpointId, Payload payload) {
        final Uint8List? bytes = payload.bytes;
        if (payload.type == PayloadType.BYTES && bytes != null) {
          _emit(PeerData(endpointId, bytes));
        }
      },
    );
  }

  void _onConnectionResult(String id, Status status) {
    debugPrint('[peer] connection result $id: $status');
    if (status == Status.CONNECTED) {
      _connected.add(id);
      // A star host keeps advertising so more listeners can still join.
      if (!keepAdvertising) _nearby.stopAdvertising();
      _emit(PeerConnected(Peer(id, id)));
    } else {
      _emit(PeerError('connection $status'));
    }
  }

  void _onDisconnected(String id) {
    _connected.remove(id);
    _emit(PeerDisconnected(id));
  }

  @override
  Future<void> send(String endpointId, Uint8List bytes) async {
    if (!_connected.contains(endpointId)) return;
    try {
      await _nearby.sendBytesPayload(endpointId, bytes);
    } catch (e) {
      _emit(PeerError('send failed: $e'));
    }
  }

  @override
  Future<void> stop() async {
    try {
      await _nearby.stopAllEndpoints();
    } catch (_) {}
    try {
      await _nearby.stopAdvertising();
    } catch (_) {}
    try {
      await _nearby.stopDiscovery();
    } catch (_) {}
    _connected.clear();
    if (!_out.isClosed) await _out.close();
  }
}
