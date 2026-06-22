/// PeerLink — transport abstraction for paired conversation mode (two phones,
/// each user hears the other in their own language).
///
/// Kept behind an interface (provider-abstraction principle) so the transport is
/// swappable: the default is offline Nearby Connections (Bluetooth/Wi-Fi Direct);
/// an online session-code transport could drop in later with no call-site change.
/// Payloads are short JSON text messages — the privacy firewall holds (no audio
/// crosses the link).
library;

import 'dart:typed_data';

/// A device found nearby (discovery) or connected.
class Peer {
  const Peer(this.id, this.name);
  final String id;
  final String name;
}

/// Events surfaced to the UI/controller.
sealed class PeerEvent {
  const PeerEvent();
}

/// Discovery found an advertiser (only the joiner sees this).
class PeerFound extends PeerEvent {
  const PeerFound(this.peer);
  final Peer peer;
}

class PeerLost extends PeerEvent {
  const PeerLost(this.id);
  final String id;
}

/// A connection has been initiated and auto-accepted; not yet confirmed.
class PeerConnecting extends PeerEvent {
  const PeerConnecting(this.peer);
  final Peer peer;
}

class PeerConnected extends PeerEvent {
  const PeerConnected(this.peer);
  final Peer peer;
}

class PeerDisconnected extends PeerEvent {
  const PeerDisconnected(this.id);
  final String id;
}

/// A data payload arrived from the peer.
class PeerData extends PeerEvent {
  const PeerData(this.id, this.bytes);
  final String id;
  final Uint8List bytes;
}

/// An error from the transport (permission denied, radio off, etc.).
class PeerError extends PeerEvent {
  const PeerError(this.message);
  final String message;
}

abstract interface class PeerLink {
  /// Stream of transport events.
  Stream<PeerEvent> get events;

  /// Become discoverable so a joiner can find and connect to us (host role).
  Future<void> advertise(String myName);

  /// Look for an advertiser to connect to (join role). Found devices arrive as
  /// [PeerFound]; call [connect] to link up.
  Future<void> discover(String myName);

  /// Request a connection to a discovered peer (joiner). Auto-accepted on both
  /// sides; resolves to [PeerConnected] (or [PeerDisconnected]) via [events].
  Future<void> connect(String myName, String endpointId);

  /// Send bytes to a connected peer.
  Future<void> send(String endpointId, Uint8List bytes);

  /// Tear everything down (advertising, discovery, connections).
  Future<void> stop();
}
