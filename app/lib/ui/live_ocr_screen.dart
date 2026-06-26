/// Live Camera translate — point the phone at a sign/label/package and the
/// translation appears **over the words themselves** (no photo, no box), so you
/// see it in place. On-device + FREE (ML Kit text recognition + offline
/// translation) for Latin/Chinese/Japanese/Korean. Thai/Cyrillic aren't real-time
/// on-device → use the photo flow (Camera) instead.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../brand.dart';
import '../languages.dart';
import '../pipeline/adapters/cloud_vision_ocr.dart';
import '../pipeline/adapters/frame_to_jpeg.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
import '../pipeline/adapters/hybrid_translator.dart';
import '../pipeline/adapters/live_text_recognizer.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/translator.dart';
import 'ocr_screen.dart';

/// Temporary: log the OCR reading + where each label lands, for live tuning.
const bool _kDbgOverlay = true;

class LiveOcrScreen extends StatefulWidget {
  const LiveOcrScreen({
    super.key,
    required this.myLang,
    required this.theirLang,
    required this.apiKey,
  });
  final String myLang;
  final String theirLang;
  final String apiKey;

  @override
  State<LiveOcrScreen> createState() => _LiveOcrScreenState();
}

class _LiveOcrScreenState extends State<LiveOcrScreen>
    with WidgetsBindingObserver {
  CameraController? _cam;
  final LiveTextRecognizer _rec = LiveTextRecognizer();
  late final CloudVisionOcr _vision = CloudVisionOcr(() => widget.apiKey);
  final OfflineTranslator _offline = OfflineTranslator();
  late final Translator _translator = HybridTranslator(
    GoogleCloudTranslator(() => widget.apiKey),
    _offline,
    (_) => widget.apiKey.isNotEmpty,
  );

  late String _from = widget.theirLang; // the language ON the sign
  late String _into = widget.myLang; // show the translation in my language

  bool _busy = false;
  bool _disposed = false;
  String? _error;
  List<OcrBlock> _blocks = const <OcrBlock>[];
  int _rotation = 90;
  // Fixed preview size (upright), set once from the camera at init — the preview
  // is rendered from THIS, never from a per-frame OCR result, so it stays full
  // screen and steady. OCR boxes share this same upright space.
  double _puw = 0, _puh = 0;
  DateTime _lastOcr = DateTime.fromMillisecondsSinceEpoch(0);
  String _shownSig = ''; // signature of the reading currently on screen
  String _loggedSig = ''; // last reading we logged (diagnostics)
  bool _frozen = false; // snapped — preview + overlay held still
  final Map<String, String> _tr = <String, String>{}; // block text → translation

  /// Can we read this language live? ML Kit scripts on-device (free), or anything
  /// when a cloud key is set (Vision — paid).
  bool _canRead(String lang) =>
      isLiveOcrSupported(lang) || widget.apiKey.isNotEmpty;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  Future<void> _start() async {
    if (!_canRead(_from)) {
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
        imageFormatGroup: ImageFormatGroup.nv21,
      );
      await cam.initialize();
      if (_disposed) {
        await cam.dispose();
        return;
      }
      _cam = cam;
      _rotation = back.sensorOrientation;
      // Lock the preview size from the camera right away (upright). Everything
      // renders from this fixed size, so the preview never resizes.
      final Size? ps = cam.value.previewSize;
      if (ps != null) {
        final bool swap = _rotation == 90 || _rotation == 270;
        _puw = swap ? ps.height : ps.width;
        _puh = swap ? ps.width : ps.height;
      }
      await cam.startImageStream(_onFrame);
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) setState(() => _error = 'camera-failed: $e');
    }
  }

  void _onFrame(CameraImage image) {
    if (_busy || _disposed || _frozen || _cam == null || !_canRead(_from)) {
      return;
    }
    final bool cloud = !isLiveOcrSupported(_from); // Thai/Cyrillic/Arabic → Vision
    if (cloud && widget.apiKey.isEmpty) return;
    // Throttle so the overlay holds still instead of re-reading every frame
    // (cloud is also a per-call cost). This is what stops the rapid flicker.
    final int gap = cloud ? 1300 : 650;
    if (DateTime.now().difference(_lastOcr).inMilliseconds < gap) return;
    _busy = true;
    _lastOcr = DateTime.now();
    () async {
      try {
        final Plane plane = image.planes.first;
        OcrFrame frame;
        if (cloud) {
          // NV21 → upright JPEG (in an isolate so the preview stays smooth).
          final FrameJpeg jpeg = await compute(
              nv21ToUprightJpeg,
              FrameArgs(plane.bytes, image.width, image.height, _rotation));
          frame = await _vision.recognize(jpeg.bytes, _from);
        } else {
          frame = await _rec.recognizeBlocks(
            bytes: plane.bytes,
            width: image.width,
            height: image.height,
            rotationDeg: _rotation,
            bytesPerRow: plane.bytesPerRow,
            langCode: _from,
          );
        }
        if (!mounted) return;
        // Keep only blocks actually in the language you're reading — drop text
        // that's already in your own language (e.g. English signage while reading
        // Thai) instead of pointlessly translating it onto itself.
        final List<OcrBlock> blocks = _onlySourceLanguage(frame.blocks);
        // Hold the current reading if the new one is essentially the same text —
        // this keeps the translation from changing while you hover over a sign.
        // (An empty cloud result = no text/timeout; ignore it so a transient miss
        // doesn't blank the overlay.)
        if (blocks.isEmpty && _blocks.isNotEmpty && cloud) return;
        final String sig = blocks.map((OcrBlock b) => b.text).join('|');
        if (_blocks.isNotEmpty && _similar(sig, _shownSig)) return;
        _shownSig = sig;
        setState(() => _blocks = blocks);
        for (final OcrBlock b in blocks) {
          if (!_tr.containsKey(b.text)) unawaited(_translateBlock(b.text));
        }
        if (_tr.length > 300) _tr.clear(); // keep the cache bounded
      } catch (e) {
        debugPrint('[liveOcr] $e');
      } finally {
        _busy = false;
      }
    }();
  }

  /// In a mixed-language view, keep only the blocks written in the language being
  /// read, so text already in your own language isn't translated onto itself. If
  /// the two languages share a script (e.g. Spanish → English) we can't tell them
  /// apart, so keep everything.
  List<OcrBlock> _onlySourceLanguage(List<OcrBlock> blocks) {
    final OcrScript src = languageFor(_from).ocrScript;
    final OcrScript tgt = languageFor(_into).ocrScript;
    if (src == tgt) return blocks;
    return blocks
        .where((OcrBlock b) => textInScript(b.text, src))
        .toList(growable: false);
  }

  /// Two readings are "the same scene" when their characters mostly overlap, so
  /// OCR noise frame-to-frame doesn't redraw (and re-translate) the overlay.
  static bool _similar(String a, String b) {
    final String na = a.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    final String nb = b.toLowerCase().replaceAll(RegExp(r'\s+'), '');
    if (na == nb) return true;
    if (na.isEmpty || nb.isEmpty) return false;
    final Map<int, int> fa = <int, int>{};
    for (final int c in na.codeUnits) {
      fa[c] = (fa[c] ?? 0) + 1;
    }
    int common = 0;
    final Map<int, int> fb = <int, int>{};
    for (final int c in nb.codeUnits) {
      fb[c] = (fb[c] ?? 0) + 1;
      if (fb[c]! <= (fa[c] ?? 0)) common++;
    }
    return 2 * common / (na.length + nb.length) > 0.85;
  }

  Future<void> _translateBlock(String text) async {
    _tr[text] = ''; // in-progress (don't re-fire)
    if (languageFor(_from).mtCode == languageFor(_into).mtCode) {
      _tr[text] = text;
      if (mounted) setState(() {});
      return;
    }
    // Reading a non-Latin language: strip any Latin run (romanization / other-
    // language text lumped into the same block) so the translator gets clean
    // source text. Digits and punctuation are kept.
    String input = text;
    if (languageFor(_from).ocrScript != OcrScript.latin) {
      final String stripped = text
          .replaceAll(RegExp(r'[A-Za-z]+'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (stripped.isNotEmpty) input = stripped;
    }
    String out = '';
    try {
      await for (final MtEvent e in _translator.translate(input, _from, _into)) {
        if (e is MtFinal) out = e.text;
      }
    } catch (_) {}
    _tr[text] = out;
    if (mounted) setState(() {});
  }

  Future<void> _swap() async {
    if (!_canRead(_into)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Live reading isn\'t available for ${languageName(_into)} — use Camera (photo).')));
      }
      return;
    }
    await _resumeIfFrozen();
    setState(() {
      final String t = _from;
      _from = _into;
      _into = t;
      _blocks = const <OcrBlock>[];
      _tr.clear();
      _shownSig = '';
    });
  }

  /// Snap: freeze the picture + translation so you can read it without it
  /// changing. Tap again to go back to live scanning.
  Future<void> _toggleFreeze() async {
    final CameraController? cam = _cam;
    if (cam == null) return;
    try {
      if (_frozen) {
        await cam.resumePreview();
      } else {
        await cam.pausePreview();
      }
    } catch (_) {}
    if (mounted) setState(() => _frozen = !_frozen);
  }

  Future<void> _resumeIfFrozen() async {
    if (!_frozen) return;
    try {
      await _cam?.resumePreview();
    } catch (_) {}
    if (mounted) setState(() => _frozen = false);
  }

  Future<void> _pickFrom() async {
    await _resumeIfFrozen();
    if (!mounted) return;
    final String? code = await kLanguageSheet(context,
        current: _from, title: 'Language to read');
    if (code == null || code == _from) return;
    if (!_canRead(code)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(
                'Live reading isn\'t available for ${languageName(code)} — add a Google key in Settings, or use a photo.')));
      }
      return;
    }
    setState(() {
      _from = code;
      _blocks = const <OcrBlock>[];
      _tr.clear();
      _shownSig = '';
    });
  }

  Future<void> _pickInto() async {
    await _resumeIfFrozen();
    if (!mounted) return;
    final String? code = await kLanguageSheet(context,
        current: _into, title: 'Show translation in');
    if (code == null || code == _into) return;
    setState(() {
      _into = code;
      _tr.clear();
      _shownSig = '';
    });
    for (final OcrBlock b in _blocks) {
      unawaited(_translateBlock(b.text));
    }
  }

  Future<void> _openPhoto() async {
    await _resumeIfFrozen();
    if (!mounted) return;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) =>
          OcrScreen(myLang: _into, theirLang: _from, apiKey: widget.apiKey),
    ));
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
    _offline.dispose();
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
                      ClipRect(
                        child: LayoutBuilder(
                          builder: (BuildContext ctx, BoxConstraints c) {
                            return _previewWithOverlay(
                                Size(c.maxWidth, c.maxHeight));
                          },
                        ),
                      ),
                      _topBar(),
                      if (_blocks.isEmpty && !_frozen) _hint(),
                      _bottomBar(),
                    ],
                  ),
      ),
    );
  }

  /// Camera preview filling the view (cover) with the translations positioned on
  /// top of each detected block of text.
  Widget _previewWithOverlay(Size view) {
    final double uw = _puw; // fixed upright width (from the camera, set at init)
    final double uh = _puh; // fixed upright height
    final bool haveImg = uw > 0 && uh > 0;
    final double scale =
        haveImg ? math.max(view.width / uw, view.height / uh) : 1;
    final double dispW = uw * scale;
    final double dispH = uh * scale;
    final double dx = (dispW - view.width) / 2;
    final double dy = (dispH - view.height) / 2;

    Rect mapBox(Rect b) => Rect.fromLTRB(
          b.left * scale - dx,
          b.top * scale - dy,
          b.right * scale - dx,
          b.bottom * scale - dy,
        );

    if (_kDbgOverlay && _shownSig != _loggedSig) {
      _loggedSig = _shownSig;
      debugPrint('[ocrdbg] view=${view.width.toInt()}x${view.height.toInt()} '
          'up=${uw.toInt()}x${uh.toInt()} scale=${scale.toStringAsFixed(3)} '
          'dx=${dx.toInt()} dy=${dy.toInt()} blocks=${_blocks.length}');
      for (final OcrBlock blk in _blocks) {
        final Rect r = mapBox(blk.box);
        debugPrint('[ocrdbg]  "${blk.text}" -> "${_tr[blk.text] ?? '…'}" '
            'box=${blk.box.left.toInt()},${blk.box.top.toInt()},'
            '${blk.box.right.toInt()},${blk.box.bottom.toInt()} '
            'screen=${r.left.toInt()},${r.top.toInt()},${r.right.toInt()},${r.bottom.toInt()}');
      }
    }

    return Stack(
      children: <Widget>[
        // Preview, scaled to cover the view (excess cropped by the ClipRect).
        Positioned(
          left: -dx,
          top: -dy,
          width: haveImg ? dispW : view.width,
          height: haveImg ? dispH : view.height,
          child: haveImg
              ? FittedBox(
                  fit: BoxFit.fill,
                  child: SizedBox(
                      width: uw, height: uh, child: CameraPreview(_cam!)),
                )
              : CameraPreview(_cam!),
        ),
        if (haveImg)
          for (final OcrBlock blk in _blocks)
            _overlayLabel(mapBox(blk.box), _tr[blk.text] ?? ''),
      ],
    );
  }

  Widget _overlayLabel(Rect r, String text) {
    if (text.isEmpty) return const SizedBox.shrink();
    return Positioned(
      left: r.left,
      top: r.top,
      width: r.width.clamp(40, 2000),
      height: r.height.clamp(16, 2000),
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 3),
        decoration: BoxDecoration(
          color: const Color(0xE6101A2E), // near-opaque navy
          borderRadius: BorderRadius.circular(4),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(text,
              style: const TextStyle(
                  color: Color(0xFFF7F2E2),
                  fontWeight: FontWeight.w700,
                  height: 1.05)),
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
        padding: const EdgeInsets.fromLTRB(2, 4, 6, 8),
        color: Colors.black54,
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.chevron_left, color: K.gold, size: 38),
              onPressed: () => Navigator.of(context).pop(),
            ),
            // Same left/right order as the home language bar (your language on
            // the left, the language you're reading on the right).
            Expanded(child: _langTab('Show in', _into, _pickInto)),
            IconButton(
              icon: const Icon(Icons.swap_horiz, color: K.gold, size: 28),
              onPressed: _swap,
            ),
            Expanded(child: _langTab('Reading', _from, _pickFrom)),
            const SizedBox(width: 6),
          ],
        ),
      ),
    );
  }

  Widget _langTab(String label, String code, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: const TextStyle(color: K.gold, fontSize: 11)),
          const SizedBox(height: 1),
          Text(languageName(code),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: K.cream, fontSize: 17, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  Widget _bottomBar() {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Container(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
        color: Colors.black54,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Crop & read a still photo — the careful read for hard text.
            _smallAction(Icons.crop, 'Photo', _openPhoto),
            // Shutter — freeze the picture + translation so you can read it.
            GestureDetector(
              onTap: _toggleFreeze,
              child: Container(
                width: 70,
                height: 70,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _frozen ? K.gold : Colors.transparent,
                  border: Border.all(color: K.cream, width: 4),
                ),
                child: Icon(_frozen ? Icons.play_arrow : Icons.camera,
                    color: _frozen ? K.navy : K.cream, size: 34),
              ),
            ),
            // Balance the row (and label what the shutter does).
            SizedBox(
              width: 56,
              child: Text(_frozen ? 'Resume' : 'Snap',
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: K.cream, fontSize: 13)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _smallAction(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: K.cream, size: 30),
            const SizedBox(height: 2),
            Text(label, style: const TextStyle(color: K.cream, fontSize: 13)),
          ],
        ),
      ),
    );
  }

  Widget _hint() {
    return const Positioned(
      left: 0,
      right: 0,
      bottom: 130,
      child: Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 30),
          child: Text('Point the camera at the text…',
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  backgroundColor: Colors.black54)),
        ),
      ),
    );
  }

  Widget _errorView(String code) {
    final String msg = switch (code) {
      'live-unsupported' =>
        'Live reading for ${languageName(_from)} needs the cloud (paid) version.\n\nAdd a Google key in Settings, or use Camera (photo).',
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
