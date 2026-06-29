/// One shared, cached "are we really online?" signal for the whole app.
///
/// Why: the hybrid MT/TTS/ASR engines choose cloud-vs-offline. Gating only on "is
/// a key set" means that offline (with a key) they try the cloud and wait out long
/// timeouts (~8s MT, ~10s TTS) before falling back — making offline painfully slow.
/// Gating ALSO on this flag sends offline turns straight to the on-device engines.
///
/// "Connected" isn't enough (a phone can hold Wi-Fi with no internet), so we verify
/// real reachability. Cached + refreshed in the background so callers read it
/// synchronously without ever blocking a turn.
library;

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:http/http.dart' as http;

class NetStatus {
  NetStatus._() {
    try {
      Connectivity().onConnectivityChanged.listen((List<ConnectivityResult> r) {
        if (r.isEmpty || r.every((e) => e == ConnectivityResult.none)) {
          _online = false; // no radio → instantly offline
        } else {
          unawaited(refresh()); // connected → verify real internet
        }
      });
    } catch (_) {}
    unawaited(refresh());
    // Keep the reachability check fresh (catches Wi-Fi-with-no-internet drifting).
    Timer.periodic(const Duration(seconds: 20), (_) => unawaited(refresh()));
  }

  static final NetStatus instance = NetStatus._();

  bool _online = true;
  bool get isOnline => _online;

  Future<void> refresh() async {
    try {
      final List<ConnectivityResult> r = await Connectivity().checkConnectivity();
      if (r.isEmpty || r.every((e) => e == ConnectivityResult.none)) {
        _online = false;
        return;
      }
    } catch (_) {/* fall through to the probe */}
    try {
      final http.Response resp = await http
          .get(Uri.parse('https://www.gstatic.com/generate_204'))
          .timeout(const Duration(milliseconds: 1500));
      _online = resp.statusCode < 400;
    } catch (_) {
      _online = false;
    }
  }
}
