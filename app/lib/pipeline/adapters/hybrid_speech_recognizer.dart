/// Hybrid ASR for Quick Chat: cloud speech (all 15 languages, server-side) when
/// the cloud is UNLOCKED (key set) AND there's a connection; otherwise the
/// on-device recognizer — so Quick Chat stays usable with no signal / no paid
/// unlock, robust enough to get needs met offline. Mirrors the translation/TTS
/// hybrids.
///
/// Belt-and-suspenders: even when it picks cloud, if the cloud errors BEFORE any
/// result (signal dropped mid-attempt), it falls back to the device recognizer
/// for that turn.
library;

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../pipeline_events.dart';
import '../speech_recognizer.dart';
import 'platform_speech_recognizer.dart';

class HybridSpeechRecognizer implements SpeechRecognizer {
  HybridSpeechRecognizer(this._cloud, this._device, this._cloudUnlocked);

  final SpeechRecognizer _cloud;
  final SpeechRecognizer _device;
  final bool Function() _cloudUnlocked; // key present / paid tier unlocked

  SpeechRecognizer? _active;

  Future<bool> _online() async {
    // Fast negative: no radio at all → definitely offline.
    try {
      final List<ConnectivityResult> r =
          await Connectivity().checkConnectivity();
      if (r.isEmpty ||
          r.every((ConnectivityResult e) => e == ConnectivityResult.none)) {
        return false;
      }
    } catch (_) {/* unknown → fall through to the reachability probe */}
    // "Connected" isn't enough — a phone can hold a Wi-Fi association with no
    // actual internet (airplane mode + Wi-Fi, captive portal). Verify Google is
    // really reachable so we don't pick cloud and silently fail offline.
    try {
      final http.Response resp = await http
          .get(Uri.parse('https://www.gstatic.com/generate_204'))
          .timeout(const Duration(milliseconds: 1500));
      return resp.statusCode < 400;
    } catch (_) {
      return false; // can't reach Google → treat as offline → on-device
    }
  }

  @override
  Stream<AsrEvent> start(LangCode sourceLang) {
    final StreamController<AsrEvent> out = StreamController<AsrEvent>();
    () async {
      final bool online = await _online();
      final bool useCloud = _cloudUnlocked() && online;
      if (out.isClosed) return;
      // Offline → use the phone's on-device speech model (no network); online but
      // free-tier → device network recognizer (broad coverage).
      final SpeechRecognizer dev = _device;
      if (dev is PlatformSpeechRecognizer) dev.onDevice = !online;
      if (!useCloud) {
        debugPrint('[asr] device (unlocked=${_cloudUnlocked()} online=$online)');
        _active = _device;
        _pipe(_device.start(sourceLang), out);
        return;
      }
      debugPrint('[asr] cloud');
      _active = _cloud;
      bool produced = false;
      _cloud.start(sourceLang).listen(
        (AsrEvent e) {
          produced = true;
          if (!out.isClosed) {
            out.add(e);
            if (e is AsrFinal) out.close();
          }
        },
        onError: (Object err) async {
          if (!produced) {
            // Lost the connection before any words → use the device for this turn.
            debugPrint('[asr] cloud failed early → device: $err');
            try {
              await _cloud.cancel();
            } catch (_) {}
            if (out.isClosed) return;
            _active = _device;
            _pipe(_device.start(sourceLang), out);
          } else if (!out.isClosed) {
            out.addError(err);
          }
        },
        onDone: () {
          if (!out.isClosed) out.close();
        },
      );
    }();
    return out.stream;
  }

  void _pipe(Stream<AsrEvent> src, StreamController<AsrEvent> out) {
    src.listen(
      (AsrEvent e) {
        if (!out.isClosed) {
          out.add(e);
          if (e is AsrFinal) out.close();
        }
      },
      onError: (Object e) {
        if (!out.isClosed) out.addError(e);
      },
      onDone: () {
        if (!out.isClosed) out.close();
      },
    );
  }

  @override
  Future<void> finish() => _active?.finish() ?? Future<void>.value();

  @override
  Future<void> cancel() => _active?.cancel() ?? Future<void>.value();
}
