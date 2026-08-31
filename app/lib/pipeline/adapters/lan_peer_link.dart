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
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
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

  // ------------------------------------------------------------ pairing code
  //
  // The LAN transport is reachable by ANYTHING on the same wifi, and before this
  // it admitted any TCP connection: a stranger in a café could join a Counter
  // Mode session, read the customer's whole conversation, and inject text that
  // the host spoke aloud. A short pairing code fixes that.
  //
  // The code itself NEVER crosses the wire. The host sends a fresh random nonce
  // per connection; the joiner answers with HMAC-SHA256(code, nonce). So the
  // exchange is replay-proof and a passive listener learns nothing about the
  // code. Verification is constant-time.
  //
  // When [sessionPin] is null the link behaves exactly as before (no auth) —
  // that keeps Nearby-only phone↔phone pairing and the existing tests unchanged.

  /// The pairing code for this session: set on the HOST before [advertise] (it
  /// is displayed to the operator), and on the JOINER before [connect] (typed by
  /// the user). Null = no authentication, legacy behaviour.
  String? sessionPin;

  /// A joiner has this long to answer the challenge before being hung up on.
  static const Duration authTimeout = Duration(seconds: 30);

  /// Peers that have not yet proved they know the code. Their app frames are
  /// NOT forwarded, and they are never surfaced as a connected peer.
  final Map<String, _PendingAuth> _pendingAuth = <String, _PendingAuth>{};

  static final Random _rng = Random.secure();

  static String _newNonce() {
    final List<int> b = List<int>.generate(18, (_) => _rng.nextInt(256));
    return base64Url.encode(b);
  }

  static String _proof(String pin, String nonce) =>
      Hmac(sha256, utf8.encode(pin.trim()))
          .convert(utf8.encode(nonce))
          .toString();

  /// Length-independent, early-exit-free comparison so a wrong code can't be
  /// recovered one character at a time by timing the reply.
  static bool _constantTimeEquals(String a, String b) {
    final List<int> x = utf8.encode(a);
    final List<int> y = utf8.encode(b);
    int diff = x.length ^ y.length;
    for (int i = 0; i < x.length; i++) {
      diff |= x[i] ^ y[i % (y.isEmpty ? 1 : y.length)];
    }
    return diff == 0;
  }

  /// A fresh 4-digit code for the host to show. Uniform over 1000–9999 (no
  /// leading zero, so the operator never has to read one out).
  static String newPairingCode() => (1000 + _rng.nextInt(9000)).toString();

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

  /// Hard ceiling on simultaneous peers.
  ///
  /// 1:1 (Counter Mode) means exactly ONE. Stopping the beacon was not enough —
  /// the ServerSocket kept accepting, so a second device on the same wifi could
  /// connect after the customer and take over the session: the UI adopts the
  /// newest [PeerConnected] as its peer, so the clerk would have been talking to
  /// the intruder. A seminar is one-to-many but still bounded, or one machine
  /// could open thousands of sockets and exhaust memory.
  int get _maxPeers => keepAdvertising ? 64 : 1;

  void _onAccept(Socket s) {
    final String id = '${s.remoteAddress.address}:${s.remotePort}';
    if (_peers.length >= _maxPeers) {
      debugPrint('[lan] refusing $id — session full (${_peers.length}/$_maxPeers)');
      try {
        s.destroy();
      } catch (_) {}
      return;
    }
    s.setOption(SocketOption.tcpNoDelay, true);
    _peers[id] = s;
    _attachReader(id, s);
    // With a pairing code set, the peer is NOT a peer yet — challenge it first
    // and only surface it once it answers correctly (see _onFrame/_authPass).
    if ((sessionPin ?? '').isNotEmpty) {
      _beginAuth(id, asHost: true);
      return;
    }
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
      // A code means the host will challenge us; stay "connecting" until it
      // says ok, so the UI never shows a session that was actually refused.
      if ((sessionPin ?? '').isNotEmpty) {
        _beginAuth(endpointId, asHost: false);
        return;
      }
      _emit(PeerConnected(Peer(endpointId, endpointId)));
    } catch (e) {
      _emit(PeerError('connect failed: $e'));
    }
  }

  // ------------------------------------------------------------------ shared

  void _attachReader(String id, Socket s) {
    final _FrameReader r = _FrameReader(
      (Uint8List frame) => _onFrame(id, frame),
      // A peer that declares an absurd frame is broken or hostile — hang up
      // rather than keep a poisoned connection open.
      onProtocolError: (String reason) {
        debugPrint('[lan] dropping $id: $reason');
        _drop(id);
      },
    );
    _readers[id] = r;
    s.listen(r.add, onDone: () => _drop(id), onError: (Object _) => _drop(id));
  }

  /// Every inbound frame passes through here. While a peer is unauthenticated,
  /// ONLY auth frames are honoured — app payloads are dropped, never surfaced.
  void _onFrame(String id, Uint8List frame) {
    final _PendingAuth? pending = _pendingAuth[id];
    if (pending == null) {
      _emit(PeerData(id, frame)); // authenticated (or auth not in use)
      return;
    }
    Map<String, dynamic>? m;
    try {
      final Object? j = jsonDecode(utf8.decode(frame));
      if (j is Map<String, dynamic>) m = j;
    } catch (_) {/* not JSON — ignore while unauthenticated */}
    final String kind = (m?[_kAuthKey] as String?) ?? '';

    switch (kind) {
      case 'c': // JOINER received the host's challenge → answer it
        final String nonce = (m?['n'] as String?) ?? '';
        final String? pin = sessionPin;
        if (nonce.isEmpty || pin == null || pin.isEmpty) {
          _authFail(id, 'no pairing code to answer with');
          return;
        }
        _sendRaw(id, <String, Object>{_kAuthKey: 'r', 'm': _proof(pin, nonce)});
      case 'r': // HOST received the joiner's proof → verify
        final String got = (m?['m'] as String?) ?? '';
        final String want = _proof(sessionPin ?? '', pending.nonce);
        if (!_constantTimeEquals(got, want)) {
          _authFail(id, 'wrong pairing code');
          return;
        }
        _sendRaw(id, <String, Object>{_kAuthKey: 'ok'});
        _authPass(id);
      case 'ok': // JOINER: the host accepted us
        _authPass(id);
      case 'no':
        _authFail(id, (m?['why'] as String?) ?? 'rejected');
      default:
        // An app frame before auth completed — a well-behaved peer never does
        // this. Drop it silently rather than leaking it to the UI.
        debugPrint('[lan] $id sent data before auth — ignored');
    }
  }

  /// Reserved frame key for the pairing handshake. Deliberately underscored so it
  /// cannot collide with the app protocol's keys (o/t/raw/sl/g/hs/q/...).
  static const String _kAuthKey = '_a';

  void _sendRaw(String id, Map<String, Object> msg) {
    final Socket? s = _peers[id];
    if (s == null) return;
    final Uint8List body = Uint8List.fromList(utf8.encode(jsonEncode(msg)));
    final ByteData len = ByteData(4)..setUint32(0, body.length);
    try {
      s.add(len.buffer.asUint8List());
      s.add(body);
    } catch (_) {/* socket died mid-handshake; _drop will follow */}
  }

  void _authPass(String id) {
    final _PendingAuth? p = _pendingAuth.remove(id);
    p?.timer.cancel();
    if (p == null) return;
    debugPrint('[lan] $id authenticated');
    _emit(PeerConnected(Peer(id, id)));
    if (!keepAdvertising) {
      _beaconTimer?.cancel();
      _beaconTimer = null;
    }
  }

  void _authFail(String id, String why) {
    debugPrint('[lan] auth failed for $id: $why');
    final _PendingAuth? p = _pendingAuth.remove(id);
    p?.timer.cancel();
    // Tell the other side WHY (so the joiner can say "wrong code" rather than
    // sitting on a spinner), then hang up without ever emitting PeerConnected.
    _sendRaw(id, <String, Object>{_kAuthKey: 'no', 'why': why});
    _emit(PeerError(why));
    final Socket? s = _peers.remove(id);
    _readers.remove(id);
    // Let the refusal reach the wire BEFORE tearing the socket down; destroy()
    // discards anything still buffered, which left the other side hanging.
    if (s != null) {
      s.flush().timeout(const Duration(seconds: 2)).catchError((Object _) {})
          .whenComplete(() {
        try {
          s.destroy();
        } catch (_) {}
      });
    }
  }

  /// Begin the handshake for a peer that must prove it knows the code.
  /// [asHost] sends the challenge; a joiner just waits for it.
  void _beginAuth(String id, {required bool asHost}) {
    final String nonce = asHost ? _newNonce() : '';
    _pendingAuth[id] = _PendingAuth(
      nonce,
      Timer(authTimeout, () => _authFail(id, 'pairing timed out')),
    );
    if (asHost) {
      _sendRaw(id, <String, Object>{_kAuthKey: 'c', 'n': nonce});
    }
  }

  void _drop(String id) {
    final _PendingAuth? wasPending = _pendingAuth.remove(id);
    wasPending?.timer.cancel();
    if (wasPending != null) {
      // Closed mid-handshake — almost always the host refusing our code. Say so
      // now rather than leaving the joiner on a spinner until its own timeout.
      _emit(PeerError('pairing refused'));
    }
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

/// A connection that has not yet proved it knows the pairing code.
class _PendingAuth {
  _PendingAuth(this.nonce, this.timer);

  /// The challenge we issued (host side); empty on the joiner side.
  final String nonce;

  /// Hangs up if the other side never answers.
  final Timer timer;
}

/// Reassembles 4-byte-length-prefixed frames from a TCP byte stream.
///
/// The length prefix arrives from an UNTRUSTED peer (anything on the same wifi
/// can connect), so it is bounds-checked before a single byte is buffered: a
/// declared 4 GB frame used to be accepted and accumulated until the app died.
/// Frames are also read with an offset instead of `toBytes()` per chunk — that
/// re-copied the whole pending buffer on every packet, which a slow drip of a
/// large frame turned into quadratic work that froze the UI.
class _FrameReader {
  _FrameReader(this.onFrame, {this.onProtocolError});

  final void Function(Uint8List) onFrame;

  /// Called when a peer declares a frame larger than [maxFrameBytes]; the caller
  /// drops the connection (a well-behaved peer never sends one).
  final void Function(String reason)? onProtocolError;

  /// Generous for a line of speech + metadata, far below anything harmful.
  static const int maxFrameBytes = 1 << 20; // 1 MiB

  final BytesBuilder _buf = BytesBuilder(copy: false);
  Uint8List _pending = Uint8List(0);
  int _start = 0;
  bool _broken = false;

  void add(Uint8List chunk) {
    if (_broken) return;
    if (_start > 0) {
      _pending = Uint8List.sublistView(_pending, _start);
      _start = 0;
    }
    if (_pending.isEmpty) {
      _pending = chunk;
    } else {
      _buf
        ..add(_pending)
        ..add(chunk);
      _pending = _buf.takeBytes();
    }
    while (true) {
      final int avail = _pending.length - _start;
      if (avail < 4) return;
      final int len =
          ByteData.sublistView(_pending, _start, _start + 4).getUint32(0);
      if (len < 0 || len > maxFrameBytes) {
        _broken = true;
        _pending = Uint8List(0);
        _start = 0;
        onProtocolError?.call('frame too large ($len bytes)');
        return;
      }
      if (avail < 4 + len) return;
      onFrame(Uint8List.sublistView(_pending, _start + 4, _start + 4 + len));
      _start += 4 + len;
    }
  }
}
