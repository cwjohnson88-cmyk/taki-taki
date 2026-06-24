/// Live Camera translate — point the phone at a sign/label/package and the
/// translation appears continuously, no photo or cropping. On-device + FREE (ML
/// Kit text recognition + offline translation) for Latin/Chinese/Japanese/Korean.
/// Thai/Cyrillic aren't real-time on-device → use the photo flow (Camera) instead.
library;

import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../brand.dart';
import '../languages.dart';
import '../pipeline/adapters/live_text_recognizer.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/pipeline_events.dart';

class LiveOcrScreen extends StatefulWidget {
  const LiveOcrScreen({
    super.key,
    required this.myLang,
    required this.theirLang,
  });
  final String myLang;
  final String theirLang;

  @override
  State<LiveOcrScreen> createState() => _LiveOcrScreenState();
}

class _LiveOcrScreenState extends State<LiveOcrScreen>
    with WidgetsBindingObserver {
  CameraController? _cam;
  final LiveTextRecognizer _rec = LiveTextRecognizer();
  final OfflineTranslator _translator = OfflineTranslator();

  late String _from = widget.theirLang; // the language ON the package
  late String _into = widget.myLang; // show the translation in my language

  bool _busy = false; // an OCR frame is being processed
  bool _translating = false;
  String? _pending; // newest text awaiting translation
  String _recognized = '';
  String _translated = '';
  String? _error;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  Future<void> _start() async {
    if (!isLiveOcrSupported(_from)) {
      setState(() => _error = 'live-unsupported');
      return;
    }
    final PermissionStatus p = await Permission.camera.request();
    if (!p.isGranted) {
      setState(() => _error = 'no-permission');
      return;
    }
    try {
      final List<CameraDescription> cams = await availableCameras();
      final CameraDescription back = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cams.first,
      );
      final CameraController cam = CameraController(
        back,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.nv21, // single-plane, ML Kit-ready
      );
      await cam.initialize();
      if (_disposed) {
        await cam.dispose();
        return;
      }
      _cam = cam;
      await cam.startImageStream(_onFrame);
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) setState(() => _error = 'camera-failed: $e');
    }
  }

  void _onFrame(CameraImage image) {
    if (_busy || _disposed || _cam == null || !isLiveOcrSupported(_from)) return;
    _busy = true;
    () async {
      try {
        final Plane plane = image.planes.first;
        final String text = await _rec.recognize(
          bytes: plane.bytes,
          width: image.width,
          height: image.height,
          rotationDeg: _cam!.description.sensorOrientation,
          bytesPerRow: plane.bytesPerRow,
          langCode: _from,
        );
        final String trimmed = text.trim();
        if (mounted && trimmed != _recognized) {
          setState(() => _recognized = trimmed);
          if (trimmed.isEmpty) {
            setState(() => _translated = '');
          } else {
            unawaited(_translate(trimmed));
          }
        }
      } catch (e) {
        debugPrint('[liveOcr] $e');
      } finally {
        _busy = false;
      }
    }();
  }

  Future<void> _translate(String text) async {
    if (languageFor(_from).mtCode == languageFor(_into).mtCode) {
      if (mounted) setState(() => _translated = text);
      return;
    }
    if (_translating) {
      _pending = text;
      return;
    }
    _translating = true;
    String out = '';
    try {
      await for (final MtEvent e in _translator.translate(text, _from, _into)) {
        if (e is MtFinal) out = e.text;
      }
    } catch (_) {}
    if (mounted) setState(() => _translated = out);
    _translating = false;
    final String? p = _pending;
    _pending = null;
    if (p != null && p != text) unawaited(_translate(p));
  }

  Future<void> _swap() async {
    if (!isLiveOcrSupported(_into)) {
      // Can't read the new "from" language live.
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Live reading isn\'t available for ${languageName(_into)} — use Camera (photo).')));
      }
      return;
    }
    setState(() {
      final String t = _from;
      _from = _into;
      _into = t;
      _recognized = '';
      _translated = '';
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final CameraController? cam = _cam;
    if (cam == null) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _cam = null;
      cam.dispose();
    } else if (state == AppLifecycleState.resumed) {
      _start();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _cam?.dispose();
    _rec.close();
    _translator.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: _error != null
            ? _errorView(_error!)
            : (_cam == null || !_cam!.value.isInitialized)
                ? const Center(
                    child: CircularProgressIndicator(color: K.gold))
                : Stack(
                    fit: StackFit.expand,
                    children: [
                      Center(child: CameraPreview(_cam!)),
                      _topBar(),
                      _resultPanel(),
                    ],
                  ),
      ),
    );
  }

  Widget _topBar() {
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: const EdgeInsets.fromLTRB(6, 6, 10, 8),
        color: Colors.black54,
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left, color: K.gold, size: 40),
              onPressed: () => Navigator.of(context).pop(),
            ),
            Expanded(
              child: Text('${languageName(_from)}  →  ${languageName(_into)}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      color: K.cream,
                      fontSize: 18,
                      fontWeight: FontWeight.w600)),
            ),
            IconButton(
              icon: const Icon(Icons.swap_horiz, color: K.gold, size: 30),
              onPressed: _swap,
            ),
          ],
        ),
      ),
    );
  }

  Widget _resultPanel() {
    return Positioned(
      left: 10,
      right: 10,
      bottom: 14,
      child: Container(
        constraints: const BoxConstraints(minHeight: 70),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xF2F4EEDF), // cream ~95% opaque
          borderRadius: BorderRadius.circular(K.rBox),
          border: Border.all(color: K.gold, width: K.tileBorder),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_translated.isEmpty && _recognized.isEmpty)
              const Text('Point the camera at the text…',
                  style: TextStyle(color: K.creamMuted, fontSize: 17))
            else ...[
              Text(_translated.isEmpty ? '…' : _translated,
                  style: const TextStyle(
                      color: K.navy,
                      fontSize: 22,
                      height: 1.3,
                      fontWeight: FontWeight.w700)),
              if (_recognized.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(_recognized,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: K.creamMuted, fontSize: 14)),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _errorView(String code) {
    final String msg = switch (code) {
      'live-unsupported' =>
        'Live reading isn\'t available for ${languageName(_from)} yet.\n\nUse Camera (take a photo) for ${languageName(_from)}.',
      'no-permission' =>
        'Camera permission is needed for live translate.\nEnable it in Settings.',
      _ => 'Could not start the camera.',
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.photo_camera, color: K.navyMuted, size: 56),
            const SizedBox(height: 16),
            Text(msg,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: K.cream, fontSize: 17, height: 1.5)),
            const SizedBox(height: 24),
            SizedBox(
              width: 200,
              child: KActionButton(
                icon: Icons.chevron_left,
                label: 'Back',
                onTap: () => Navigator.of(context).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
