/// Hybrid ASR for Quick Chat: cloud speech (all 15 languages, server-side) when
/// the cloud is UNLOCKED (key set) AND really reachable; otherwise the on-device
/// recognizer — so Quick Chat stays usable with no signal / no paid unlock.
/// Mirrors the translation/TTS hybrids.
///
/// CRITICAL: connectivity is detected in the BACKGROUND (cached), so [start] is
/// synchronous and the mic begins instantly — a per-turn network probe delayed
/// the recognizer and clipped the first word. Reachability is verified (not just
/// "connected") because a phone can hold Wi-Fi with no internet (airplane mode +
/// Wi-Fi). Belt-and-suspenders: if cloud errors before any result, fall back to
/// the on-device recognizer for that turn.
library;

import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'http_shared.dart';

import '../pipeline_events.dart';
import '../speech_recognizer.dart';
import 'platform_speech_recognizer.dart';

class HybridSpeechRecognizer implements SpeechRecognizer {
  HybridSpeechRecognizer(
    this._cloud,
    this._device,
    this._cloudUnlocked, {
    this.offline,
    this.offlineReady,
  }) {
    // Update the cached online flag on connectivity changes + an initial check.
    try {
      Connectivity().onConnectivityChanged.listen((List<ConnectivityResult> r) {
        if (r.isEmpty || r.every((e) => e == ConnectivityResult.none)) {
          _online = false; // no radio → definitely offline (instant)
        } else {
          unawaited(_probe()); // connected → verify real internet
        }
      });
    } catch (_) {}
    unawaited(_refresh());
  }

  final SpeechRecognizer _cloud;
  final SpeechRecognizer _device;
  final bool Function() _cloudUnlocked;
  // Bundled offline engine (sherpa-onnx). Preferred over the phone recognizer when
  // its model pack is installed — works with no signal + no phone speech pack.
  final SpeechRecognizer? offline;
  final Future<bool> Function()? offlineReady;

  bool _online = true; // cached; refreshed in the background, never blocks start()
  bool _offlineInstalled = false; // cached: is the bundled model downloaded?
  SpeechRecognizer? _active;

  Future<void> _refresh() async {
    final Future<bool> Function()? ready = offlineReady;
    if (ready != null) {
      try {
        _offlineInstalled = await ready();
      } catch (_) {}
    }
    try {
      final List<ConnectivityResult> r = await Connectivity().checkConnectivity();
      if (r.isEmpty || r.every((e) => e == ConnectivityResult.none)) {
        _online = false;
        return;
      }
    } catch (_) {/* fall through to the probe */}
    await _probe();
  }

  // Real reachability — "connected" isn't enough (Wi-Fi with no WAN).
  Future<void> _probe() async {
    try {
      final http.Response resp = await sharedHttp
          .get(Uri.parse('https://www.gstatic.com/generate_204'))
          .timeout(const Duration(milliseconds: 1500));
      _online = resp.statusCode < 400;
    } catch (_) {
      _online = false;
    }
  }

  @override
  Stream<AsrEvent> start(LangCode sourceLang) {
    unawaited(_refresh()); // keep the cache fresh for upcoming turns (non-blocking)
    final bool online = _online;
    final SpeechRecognizer dev = _device;
    if (dev is PlatformSpeechRecognizer) dev.onDevice = !online;
    final bool useCloud = _cloudUnlocked() && online;

    if (!useCloud) {
      // Prefer the bundled offline engine (all languages, incl. Thai/Spanish) when
      // its pack is installed; else the phone's recognizer.
      final SpeechRecognizer? off = offline;
      if (off != null && _offlineInstalled) {
        debugPrint('[asr] bundled-offline (sherpa)');
        _active = off;
        return off.start(sourceLang);
      }
      debugPrint('[asr] device (unlocked=${_cloudUnlocked()} online=$online)');
      _active = _device;
      return _device.start(sourceLang);
    }

    debugPrint('[asr] cloud');
    final StreamController<AsrEvent> out = StreamController<AsrEvent>();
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
        if (!produced && !out.isClosed) {
          // Lost the connection before any words → on-device for this turn.
          debugPrint('[asr] cloud failed early → device offline: $err');
          _online = false;
          try {
            await _cloud.cancel();
          } catch (_) {}
          if (out.isClosed) return;
          if (dev is PlatformSpeechRecognizer) dev.onDevice = true;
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
