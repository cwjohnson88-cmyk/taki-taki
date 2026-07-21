/// LAN transport for paired/seminar sessions — pure dart:io (TCP + UDP beacon),
/// so it runs on EVERY platform with no plugins. This is what lets a DESKTOP
/// host a session (Counter Mode / Classroom Hub): Google Nearby doesn't exist
/// on Windows, but every counter/classroom has Wi-Fi.
///
/// Discovery: the host broadcasts a tiny UDP beacon (service, name, TCP port)
/// once a second; joiners listen and surface each host as a [PeerFound] — same
/// UX as Nearby's discovery list. Connection: plain TCP with 4-byte
/// length-prefixed frames (the payloads themselves are the same JSON the
/// paired protocol already speaks — the transport is invisible above
/// [PeerLink], per the provider-abstraction principle).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../peer_link.dart';

class LanPeerLink implements PeerLink {
  LanPeerLink._(this._service, {this.keepAdvertising = false, int? beaconPort})
      : beaconPort = beaconPort ?? defaultBeaconPort;

  /// 1:1 paired conversation (Counter Mode when the host is a desktop).
  /// [beaconPort] override exists only so parallel tests can use a unique port.
  factory LanPeerLink.paired({int? beaconPort}) =>
      LanPeerLink._('paired', beaconPort: beaconPort);

  /// Seminar/classroom HOST — one-to-many; keeps listening for more joiners.
  factory LanPeerLink.seminarHost() =>
      LanPeerLink._('seminar', keepAdvertising: true);

  /// Seminar/classroom LISTENER.
  factory LanPeerLink.seminarListener() => LanPeerLink._('seminar');

  /// One well-known beacon port per install; the service string in the beacon
  /// payload separates paired from seminar sessions.
  static const int defaultBeaconPort = 47810;

  /// The actual beacon port for this instance (default in production).
  final int beaconPort;

  final String _service;
  final bool keepAdvertising;

  final StreamController<PeerEvent> _out =
      StreamController<PeerEvent>.broadcast();
  ServerSocket? _server;
  RawDatagramSocket? _beaconTx;
  RawDatagramSocket? _beaconRx;
  Timer? _beaconTimer;
  void Function()? _beaconSend; // kept so beaconing can RESUME after a drop
  final Map<String, Socket> _peers = <String, Socket>{};
  final Map<String, _FrameReader> _readers = <String, _FrameReader>{};

  @override
  Stream<PeerEvent> get events => _out.stream;

  void _emit(PeerEvent e) {
    if (!_out.isClosed) _out.add(e);
  }

  // ---------------------------------------------------------------- host side

  @override
  Future<void> advertise(String myName) async {
    try {
      _server = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
      _server!.listen(_onAccept, onError: (Object e) {
        _emit(PeerError('listen failed: $e'));
      });
      _beaconTx = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      _beaconTx!.broadcastEnabled = true;
      final Uint8List beacon = utf8.encode(jsonEncode(<String, Object>{
        'taki': 1,
        'svc': _service,
        'name': myName,
        'port': _server!.port,
      }));
      // The global broadcast alone is unreliable (Windows picks one interface
      // and won't loop it back to the same machine) — also hit loopback and
      // every interface's /24 subnet broadcast. The interface list is refreshed
      // in the background so a slow enumeration can never delay the beacon.
      final List<InternetAddress> extraDests = <InternetAddress>[];
      void refreshInterfaces() {
        NetworkInterface.list(type: InternetAddressType.IPv4)
            .then((List<NetworkInterface> nis) {
          extraDests.clear();
          for (final NetworkInterface ni in nis) {
            for (final InternetAddress a in ni.addresses) {
              final List<String> o = a.address.split('.');
              if (o.length == 4) {
                extraDests.add(InternetAddress('${o[0]}.${o[1]}.${o[2]}.255'));
              }
            }
          }
        }).catchError((Object _) {});
      }

      refreshInterfaces();
      void sendBeacon() {
        final List<InternetAddress> dests = <InternetAddress>[
          InternetAddress('255.255.255.255'),
          InternetAddress.loopbackIPv4,
          ...extraDests,
        ];
        for (final InternetAddress d in dests) {
          try {
            _beaconTx?.send(beacon, d, beaconPort);
          } catch (_) {}
        }
      }

      _beaconSend = sendBeacon;
      sendBeacon();
      // 400ms cadence: fast discovery at a counter, and resilient to individual
      // UDP-broadcast drops (a lost beacon is re-sent within half a second).
      _beaconTimer = Timer.periodic(
          const Duration(milliseconds: 400), (_) => sendBeacon());
      debugPrint('[lan] hosting "$myName" ($_service) on tcp ${_server!.port}');
    } catch (e) {
      _emit(PeerError('advertise failed: $e'));
    }
  }

  void _onAccept(Socket s) {
    s.setOption(SocketOption.tcpNoDelay, true);
    final String id = '${s.remoteAddress.address}:${s.remotePort}';
    _peers[id] = s;
    _attachReader(id, s);
    _emit(PeerConnected(Peer(id, id))); // display name arrives via handshake
    if (!keepAdvertising) {
      // 1:1 session filled — stop inviting more.
      _beaconTimer?.cancel();
      _beaconTimer = null;
    }
  }

  // -------------------------------------------------------------- joiner side

  @override
  Future<void> discover(String myName) async {
    try {
      _beaconRx = await RawDatagramSocket.bind(
          InternetAddress.anyIPv4, beaconPort,
          reuseAddress: true, reusePort: false);
      _beaconRx!.broadcastEnabled = true;
      final Set<String> seen = <String>{};
      _beaconRx!.listen((RawSocketEvent e) {
        if (e != RawSocketEvent.read) return;
        final Datagram? d = _beaconRx?.receive();
        if (d == null) return;
        try {
          final Map<String, dynamic> m =
              jsonDecode(utf8.decode(d.data)) as Map<String, dynamic>;
          if (m['taki'] != 1 || m['svc'] != _service) return;
          final String id = '${d.address.address}:${m['port']}';
          if (seen.add(id)) {
            _emit(PeerFound(Peer(id, (m['name'] as String?) ?? id)));
          }
        } catch (_) {}
      });
      debugPrint('[lan] discovering "$_service" on udp $beaconPort');
    } catch (e) {
      _emit(PeerError('discover failed: $e'));
    }
  }

  @override
  Future<void> connect(String myName, String endpointId) async {
    try {
      final int i = endpointId.lastIndexOf(':');
      final String host = endpointId.substring(0, i);
      final int port = int.parse(endpointId.substring(i + 1));
      _emit(PeerConnecting(Peer(endpointId, endpointId)));
      final Socket s = await Socket.connect(host, port,
          timeout: const Duration(seconds: 6));
      s.setOption(SocketOption.tcpNoDelay, true);
      _peers[endpointId] = s;
      _attachReader(endpointId, s);
      _emit(PeerConnected(Peer(endpointId, endpointId)));
    } catch (e) {
      _emit(PeerError('connect failed: $e'));
    }
  }

  // ------------------------------------------------------------------ shared

  void _attachReader(String id, Socket s) {
    final _FrameReader r = _FrameReader((Uint8List frame) {
      _emit(PeerData(id, frame));
    });
    _readers[id] = r;
    s.listen(r.add, onDone: () => _drop(id), onError: (Object _) => _drop(id));
  }

  void _drop(String id) {
    _peers.remove(id)?.destroy();
    _readers.remove(id);
    _emit(PeerDisconnected(id));
    // 1:1 host whose peer left: the server is still listening but the beacon
    // stopped on connect — RESUME it so the next customer can find the desk.
    final void Function()? send = _beaconSend;
    if (_peers.isEmpty && _server != null && send != null &&
        _beaconTimer == null) {
      send();
      _beaconTimer = Timer.periodic(
          const Duration(milliseconds: 400), (_) => send());
    }
  }

  @override
  Future<void> send(String endpointId, Uint8List bytes) async {
    final Socket? s = _peers[endpointId];
    if (s == null) return;
    try {
      final ByteData len = ByteData(4)..setUint32(0, bytes.length);
      s.add(len.buffer.asUint8List());
      s.add(bytes);
    } catch (e) {
      _emit(PeerError('send failed: $e'));
    }
  }

  @override
  Future<void> stop() async {
    _beaconTimer?.cancel();
    _beaconTimer = null;
    _beaconSend = null;
    _beaconTx?.close();
    _beaconTx = null;
    _beaconRx?.close();
    _beaconRx = null;
    await _server?.close();
    _server = null;
    // destroy() fires each socket's onDone -> _drop(), which mutates _peers —
    // so detach the map BEFORE destroying.
    final List<Socket> socks = _peers.values.toList();
    _peers.clear();
    _readers.clear();
    for (final Socket s in socks) {
      s.destroy();
    }
    if (!_out.isClosed) await _out.close();
  }
}

/// Reassembles 4-byte-length-prefixed frames from a TCP byte stream.
class _FrameReader {
  _FrameReader(this.onFrame);
  final void Function(Uint8List) onFrame;
  final BytesBuilder _buf = BytesBuilder();

  void add(Uint8List chunk) {
    _buf.add(chunk);
    while (true) {
      final Uint8List all = _buf.toBytes();
      if (all.length < 4) return;
      final int len = ByteData.sublistView(all, 0, 4).getUint32(0);
      if (all.length < 4 + len) return;
      onFrame(Uint8List.sublistView(all, 4, 4 + len));
      _buf
        ..clear()
        ..add(Uint8List.sublistView(all, 4 + len));
    }
  }
}
