/// Live Camera translate — point the phone at a sign/label/package and the
/// translation appears **over the words themselves** (no photo, no box), so you
/// see it in place. On-device + FREE (ML Kit text recognition + offline
/// translation) for Latin/Chinese/Japanese/Korean. Thai/Cyrillic aren't real-time
/// on-device → use the photo flow (Camera) instead.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:gal/gal.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../i18n/i18n.dart';
import '../app_prefs.dart';
import '../languages.dart';
import '../taki.dart';
import 'taki_ui.dart';
import '../pipeline/adapters/cloud_vision_ocr.dart';
import '../pipeline/adapters/frame_to_jpeg.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
import '../pipeline/adapters/hybrid_translator.dart';
import '../pipeline/adapters/slang_gloss_translator.dart';
import '../pipeline/adapters/language_id.dart';
import '../pipeline/adapters/live_text_recognizer.dart';
import '../pipeline/adapters/mlkit_text_recognizer.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/adapters/routing_text_recognizer.dart';
import '../pipeline/adapters/tesseract_text_recognizer.dart';
import '../pipeline/image_text_recognizer.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/translator.dart';
import '../saved/saved_store.dart';

/// Master switch for camera diagnostic logging ([ocrdbg] overlay placement +
/// [capture] raw/cleaned/translated dumps). Flip to `true` when tuning the camera
/// again, then `flutter logcat`/`adb logcat -s flutter:V` to watch what it reads.
/// Keep `false` for release-clean builds.
const bool _kDbgOverlay = false;

class LiveOcrScreen extends StatefulWidget {
  const LiveOcrScreen({
    super.key,
    required this.myLang,
    required this.theirLang,
    required this.apiKey,
    required this.prefs,
  });
  final String myLang;
  final String theirLang;
  final String apiKey;

  /// Read for the "save captures to the device gallery" opt-out.
  final AppPrefs prefs;

  @override
  State<LiveOcrScreen> createState() => _LiveOcrScreenState();
}

class _LiveOcrScreenState extends State<LiveOcrScreen>
    with WidgetsBindingObserver {
  static final Color _c = takiFn('camera').base; // pink
  CameraController? _cam;
  final LiveTextRecognizer _rec = LiveTextRecognizer();
  // On-device recognizer for a captured still (works offline): ML Kit for
  // Latin/CJK, Tesseract for Thai.
  final ImageTextRecognizer _stillRec =
      RoutingTextRecognizer(MlKitTextRecognizer(), TesseractTextRecognizer());
  final LanguageId _langId = LanguageId();
  late final CloudVisionOcr _vision = CloudVisionOcr(() => widget.apiKey);
  final OfflineTranslator _offline = OfflineTranslator();
  // SlangGlossTranslator wrap: reading a foreign sign, menu, or a social-media
  // screenshot full of slang comes back as what it MEANS, not a literal reading.
  late final Translator _translator = SlangGlossTranslator(HybridTranslator(
    GoogleCloudTranslator(() => widget.apiKey),
    _offline,
    (_) => widget.apiKey.isNotEmpty,
  ));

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
  String _candidateSig = ''; // a different reading awaiting confirmation
  String _loggedSig = ''; // last reading we logged (diagnostics)
  final Map<String, String> _tr = <String, String>{}; // block text → translation
  // Captured-still state: when _photoPath != null we show the frozen photo +
  // its translation instead of the live view.
  String? _photoPath;
  String _photoText = '';
  String _photoTrans = '';
  String _saveStatus = '';
  String _detectedName = ''; // auto-detect: the language Vision identified
  bool _capturing = false;
  Offset? _focusRing; // where the user tapped to focus (brief indicator)

  /// Can we read this language live? ML Kit scripts on-device (free), or anything
  /// when a cloud key is set (Vision — paid). Auto-detect needs the cloud.
  bool _canRead(String lang) => lang == 'auto'
      ? widget.apiKey.isNotEmpty
      : (isLiveOcrSupported(lang) || widget.apiKey.isNotEmpty);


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
    // The permission sheet is modal and slow — the rest of _start() already
    // checks _disposed after its awaits; this branch was the one that missed it.
    if (_disposed || !mounted) return;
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
      await _enableAutoFocus(cam);
      if (mounted) setState(() => _error = null);
    } catch (e) {
      if (mounted) setState(() => _error = 'camera-failed: $e');
    }
  }

  void _onFrame(CameraImage image) {
    if (_busy ||
        _disposed ||
        _from == 'auto' || // auto-detect runs on the shutter, not live
        _photoPath != null ||
        _capturing ||
        _cam == null ||
        !_canRead(_from)) {
      return;
    }
    final bool isMlKit = isLiveOcrSupported(_from);
    final bool isLatin = languageFor(_from).ocrScript == OcrScript.latin;
    // Every NON-Latin script reads through cloud Vision (accurate script
    // detection). ML Kit's per-script models garble other scripts (e.g. Korean
    // read as nonsense Chinese, Russian as Latin look-alikes). Latin languages
    // stay on free, fast ML Kit + language ID (proven with Spanish). Vision needs
    // a key; without one, fall back to ML Kit where it exists.
    final bool cloud = !isLatin && widget.apiKey.isNotEmpty;
    if (!isMlKit && !cloud) return; // can't read this language without a key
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
        final List<OcrBlock> blocks = await _onlySourceLanguage(frame.blocks);
        if (!mounted) return;
        // Never drop a good reading on an empty/weak frame — hold it so the
        // translation stays still and readable (esp. small print). Only the very
        // first reading can be empty (→ nothing shown yet).
        if (blocks.isEmpty) return;
        // Signature from the real-text blocks only (ignore numbers, which blink
        // in and out and would otherwise look like a new reading).
        final String sig = blocks
            .where((OcrBlock b) => _letterCount(b.text) >= 2)
            .map((OcrBlock b) => b.text)
            .join('|');
        // Already showing this scene → hold it perfectly still.
        if (_blocks.isNotEmpty && _similar(sig, _shownSig)) {
          _candidateSig = '';
          return;
        }
        // A different reading must appear in two consecutive frames before we
        // swap — kills the flashing caused by one-off OCR noise.
        if (_blocks.isNotEmpty &&
            !(_candidateSig.isNotEmpty && _similar(sig, _candidateSig))) {
          _candidateSig = sig;
          return;
        }
        _candidateSig = '';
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

  /// Whether language-ID result [id] is the language we want (base codes, so
  /// e.g. 'zh-Hant' matches 'zh').
  static bool _langMatches(String? id, String want) {
    if (id == null) return false;
    return id.toLowerCase().split('-').first ==
        want.toLowerCase().split('-').first;
  }

  /// Keep only the words in [src]'s script + genuine numbers (strips other
  /// languages that Vision lumped into the same block/line).
  String _sourceWordsOnly(String line, OcrScript src) => line
      .split(RegExp(r'\s+'))
      .where(
          (String w) => w.isNotEmpty && (textInScript(w, src) || _isNumber(w)))
      .join(' ');

  /// Does the non-number part of [cleaned] confidently read as [want]?
  Future<bool> _confidentLang(String cleaned, String want) async {
    final String textPart = cleaned
        .split(RegExp(r'\s+'))
        .where((String w) => !_isNumber(w))
        .join(' ')
        .trim();
    if (textPart.isEmpty) return true; // numbers-only → keep
    return _langMatches(await _langId.of(textPart), want);
  }

  // Letters (any script) left after removing spaces, digits and punctuation.
  static final RegExp _nonLetter = RegExp(r'[\s0-9!-/:-@\[-`{-~–—•·।]');
  int _letterCount(String s) => s.replaceAll(_nonLetter, '').length;

  /// Keep only the language you picked, cleaned down to that language's words;
  /// drop single-char junk; keep real numbers for display.
  Future<List<OcrBlock>> _onlySourceLanguage(List<OcrBlock> blocks) async {
    final OcrScript src = languageFor(_from).ocrScript;
    final String want = languageFor(_from).mtCode;
    final List<OcrBlock> kept = <OcrBlock>[];
    for (final OcrBlock b in blocks) {
      final String cleaned = _sourceWordsOnly(b.text, src).trim();
      if (cleaned.isEmpty) continue;
      // Live overlay: skip number-only blocks (redundant — you can read the
      // digits off the sign — and the source of the gibberish-number noise).
      if (_letterCount(cleaned) < 2) continue;
      // Identify the RAW line (keeps the Hangul/other-script chars that reveal a
      // wrong language, e.g. Korean caught while you're reading Chinese).
      if (await _confidentLang(b.text, want)) {
        kept.add(OcrBlock(cleaned, b.box));
      }
    }
    return kept;
  }

  // A real number (phone/price/etc): digits + number punctuation, ≥4 digits.
  static final RegExp _numberWord = RegExp(r'^[0-9][0-9\-+().,/:]*$');
  static bool _isNumber(String w) =>
      _numberWord.hasMatch(w) && RegExp(r'\d').allMatches(w).length >= 4;

  /// Keep only the text in [srcCode]'s language: source-script words + genuine
  /// numbers, and for Latin languages, drop lines that language ID says are a
  /// different language (Spanish vs English).
  Future<String> _onlySourceText(String text, String srcCode) async {
    final OcrScript src = languageFor(srcCode).ocrScript;
    final String want = languageFor(srcCode).mtCode;
    final List<String> lines = <String>[];
    for (final String line in text.split('\n')) {
      final String kept = _sourceWordsOnly(line, src).trim();
      if (kept.isEmpty) continue;
      final int letters = _letterCount(kept);
      if (letters == 0) {
        if (RegExp(r'\d').allMatches(kept).length >= 4) lines.add(kept);
        continue;
      }
      if (letters < 2) continue;
      if (await _confidentLang(line, want)) lines.add(kept); // identify RAW line
    }
    final String out = lines.join('\n').trim();
    return out.isEmpty ? text : out;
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
    // 0.6: hold through minor OCR wobble (truncation, punctuation, a garbled
    // word). Different languages/signs share almost no characters, so a real
    // scene change still falls well below this.
    return 2 * common / (na.length + nb.length) > 0.6;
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
    if (_from == 'auto') return; // nothing to swap in auto-detect
    if (!_canRead(_into)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(trv('cam_liveUnavailablePhoto',
                {'lang': languageLabel(_into)}))));
      }
      return;
    }
    await _resumeLive();
    setState(() {
      final String t = _from;
      _from = _into;
      _into = t;
      _blocks = const <OcrBlock>[];
      _tr.clear();
      _shownSig = '';
    });
  }

  /// Take a real photo: capture, save to the gallery, recognize + translate it
  /// (cloud Vision when online, on-device when offline), all on this page.
  Future<void> _capture() async {
    final CameraController? cam = _cam;
    if (cam == null || _capturing || _photoPath != null) return;
    setState(() {
      _capturing = true;
      _saveStatus = '';
    });
    try {
      try {
        await cam.stopImageStream();
      } catch (_) {}
      final XFile shot = await cam.takePicture();

      // Recognize: prefer cloud Vision online for EVERY language — it's one shot,
      // highest quality, and gives clean per-language blocks for the filter.
      // On-device is only the offline fallback.
      final bool auto = _from == 'auto';
      String recognized = '';
      String effSource = auto ? '' : _from; // the actual language being read
      bool usedVision = false;
      if (widget.apiKey.isNotEmpty) {
        try {
          final Uint8List bytes = await File(shot.path).readAsBytes();
          final OcrFrame frame = await _vision.recognize(bytes, _from);
          if (auto) {
            effSource = appCodeForMt(frame.detectedLang ?? '') ?? '';
            if (_kDbgOverlay) {
              debugPrint('[capture] detected=${frame.detectedLang} -> '
                  '${effSource.isEmpty ? "(unsupported)" : effSource}');
            }
          }
          // Drop low-confidence blocks (misread logos/graphics).
          recognized = frame.blocks
              .where((OcrBlock b) => b.confidence >= 0.5)
              .map((OcrBlock b) => b.text)
              .join('\n');
          usedVision = recognized.trim().isNotEmpty;
        } catch (e) {
          debugPrint('[capture] vision failed: $e');
        }
      }
      if (recognized.trim().isEmpty && !auto) {
        try {
          recognized = (await _stillRec.recognize(shot.path, _from)).trim();
        } catch (e) {
          debugPrint('[capture] on-device failed: $e');
        }
      }
      // Keep only the language being read (skip if auto-detect found nothing
      // supported — we can't know its script).
      if (_kDbgOverlay) {
        debugPrint('[capture] vision=$usedVision eff=$effSource '
            'raw="${recognized.replaceAll('\n', ' / ')}"');
      }
      final String cleaned = effSource.isEmpty
          ? recognized
          : await _onlySourceText(recognized, effSource);
      if (_kDbgOverlay) {
        debugPrint('[capture] cleaned="${cleaned.replaceAll('\n', ' / ')}"');
      }
      if (!mounted) return;
      setState(() {
        _photoPath = shot.path;
        _photoText = cleaned;
        _photoTrans = '';
        _detectedName = !auto
            ? ''
            : effSource.isEmpty
                ? tr('cam_unknownLanguage')
                : languageLabel(effSource);
      });
      // Save to the DEVICE gallery — opt-out (Settings → Save photos to gallery).
      // Writing a photographed sign/menu/document to the camera roll is a side
      // effect the user can now decline; Saved → Photos inside the app is
      // unaffected either way.
      if (widget.prefs.savePhotosToGallery.value) {
        unawaited(_trySave(shot.path));
      }
      String translation = '';
      if (cleaned.isNotEmpty && effSource.isNotEmpty) {
        translation = await _translateStill(cleaned, effSource);
        if (_kDbgOverlay) {
          debugPrint(
              '[capture] translated="${translation.replaceAll('\n', ' / ')}"');
        }
        if (mounted && _photoPath == shot.path) {
          setState(() => _photoTrans = translation);
        }
      }
      // Keep it in the app's Saved → Photos too, with the translation on it.
      unawaited(
          _saveToApp(shot.path, cleaned, translation, effSource.isEmpty ? _from : effSource));
    } catch (e) {
      debugPrint('[capture] $e');
      await _resumeLive(); // capture failed → back to live
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _trySave(String path) async {
    bool ok = false;
    try {
      await Gal.putImage(path, album: 'Kalam');
      ok = true;
    } catch (e1) {
      debugPrint('[save] first attempt: $e1');
      try {
        await Gal.requestAccess();
        await Gal.putImage(path, album: 'Kalam');
        ok = true;
      } catch (e2) {
        debugPrint('[save] retry: $e2');
      }
    }
    if (mounted) {
      setState(() =>
          _saveStatus = ok ? tr('cam_savedToPhotos') : tr('cam_saveFailed'));
    }
  }

  /// Keep a copy inside the app (Saved → Photos) with its translation, so it can
  /// be pulled up later without digging through the gallery.
  Future<void> _saveToApp(String srcPath, String recognized, String translation,
      String srcCode) async {
    try {
      final Directory docs = await getApplicationDocumentsDirectory();
      final Directory dir = Directory('${docs.path}/kalam_photos');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final int now = DateTime.now().millisecondsSinceEpoch;
      final String dest = '${dir.path}/photo_$now.jpg';
      await File(srcPath).copy(dest);
      final SavedStore store = await SavedStore.load();
      await store.addPhoto(<String, dynamic>{
        'path': dest,
        'recognized': recognized,
        'translation': translation,
        'src': srcCode,
        'tgt': _into,
        'at': now,
      });
    } catch (e) {
      debugPrint('[saveApp] $e');
    }
  }

  /// Discard the captured photo and go back to live scanning.
  Future<void> _resumeLive() async {
    final CameraController? cam = _cam;
    if (mounted) {
      setState(() {
        _photoPath = null;
        _photoText = '';
        _photoTrans = '';
        _saveStatus = '';
        _detectedName = '';
        _blocks = const <OcrBlock>[];
        _shownSig = '';
        _candidateSig = '';
      });
    }
    if (cam != null && cam.value.isInitialized && !cam.value.isStreamingImages) {
      try {
        await cam.startImageStream(_onFrame);
      } catch (_) {}
      await _enableAutoFocus(cam);
    }
  }

  /// Restore continuous autofocus + auto-exposure. takePicture() locks focus, so
  /// without this the resumed preview stays stuck on the captured focus (blurry).
  Future<void> _enableAutoFocus(CameraController cam) async {
    try {
      await cam.setFocusMode(FocusMode.auto);
    } catch (_) {}
    try {
      await cam.setExposureMode(ExposureMode.auto);
    } catch (_) {}
  }

  /// Tap-to-focus: focus + meter exposure on the tapped point, then keep
  /// autofocusing from there. Helps when continuous AF won't lock on a sign.
  Future<void> _focusAt(Offset pos, Size view) async {
    final CameraController? cam = _cam;
    if (cam == null || !cam.value.isInitialized || _photoPath != null) return;
    final Offset p = Offset(
      (pos.dx / view.width).clamp(0.0, 1.0),
      (pos.dy / view.height).clamp(0.0, 1.0),
    );
    try {
      await cam.setExposurePoint(p);
    } catch (_) {}
    try {
      await cam.setFocusMode(FocusMode.auto);
      await cam.setFocusPoint(p);
    } catch (_) {}
    if (!mounted) return;
    setState(() => _focusRing = pos);
    Future<void>.delayed(const Duration(milliseconds: 1000), () {
      if (mounted) setState(() => _focusRing = null);
    });
  }

  Future<void> _pickFrom() async {
    if (_photoPath != null) await _resumeLive();
    if (!mounted) return;
    final String? code = await takiLanguageSheet(context,
        current: _from,
        accent: _c,
        title: tr('cam_languageToRead'),
        extraTop: <MapEntry<String, String>>[
          MapEntry<String, String>('auto', tr('cam_autoDetectLanguage'))
        ]);
    if (code == null || code == _from || !mounted) return;
    if (!_canRead(code)) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(trv('cam_liveUnavailableKey',
                {'lang': languageLabel(code)}))));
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
    if (_photoPath != null) await _resumeLive();
    if (!mounted) return;
    final String? code = await takiLanguageSheet(context,
        current: _into, accent: _c, title: tr('cam_showTranslationIn'));
    if (code == null || code == _into || !mounted) return;
    setState(() {
      _into = code;
      _tr.clear();
      _shownSig = '';
    });
    for (final OcrBlock b in _blocks) {
      unawaited(_translateBlock(b.text));
    }
  }

  /// Translate a whole captured-still reading from [srcCode] (strips romanization
  /// like the live path) and return the result.
  Future<String> _translateStill(String text, String srcCode) async {
    if (srcCode.isEmpty) return '';
    if (languageFor(srcCode).mtCode == languageFor(_into).mtCode) return text;
    String input = text;
    if (languageFor(srcCode).ocrScript != OcrScript.latin) {
      final String stripped = text
          .replaceAll(RegExp(r'[A-Za-z]+'), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (stripped.isNotEmpty) input = stripped;
    }
    String out = '';
    try {
      await for (final MtEvent e
          in _translator.translate(input, srcCode, _into)) {
        if (e is MtFinal) out = e.text;
      }
    } catch (_) {}
    return out;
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
    _stillRec.close();
    _langId.close();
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
                ? Center(
                    child: CircularProgressIndicator(color: _c))
                : _photoPath != null
                    ? _capturedView()
                    : Stack(
                        fit: StackFit.expand,
                        children: [
                          ClipRect(
                            child: LayoutBuilder(
                              builder: (BuildContext ctx, BoxConstraints c) {
                                final Size view = Size(c.maxWidth, c.maxHeight);
                                return GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTapDown: (TapDownDetails d) =>
                                      _focusAt(d.localPosition, view),
                                  child: _previewWithOverlay(view),
                                );
                              },
                            ),
                          ),
                          if (_focusRing != null)
                            Positioned(
                              left: _focusRing!.dx - 26,
                              top: _focusRing!.dy - 26,
                              child: IgnorePointer(
                                child: Container(
                                  width: 52,
                                  height: 52,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: Border.all(color: _c, width: 2.5),
                                  ),
                                ),
                              ),
                            ),
                          _topBar(),
                          _bottomBar(),
                          if (_capturing)
                            Positioned.fill(
                              child: ColoredBox(
                                color: const Color(0x66000000),
                                child: Center(
                                    child: CircularProgressIndicator(
                                        color: _c)),
                              ),
                            ),
                        ],
                      ),
      ),
    );
  }

  /// The captured still: frozen photo filling the screen + a translation panel.
  Widget _capturedView() {
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        Positioned.fill(
          child: Image.file(File(_photoPath!), fit: BoxFit.cover),
        ),
        _topBar(),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Container(
            constraints: const BoxConstraints(maxHeight: 320),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            color: const Color(0xE6101A2E),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (_detectedName.isNotEmpty) ...<Widget>[
                    Text(trv('cam_detected', {'name': _detectedName}),
                        style: TextStyle(
                            color: _c,
                            fontSize: 14,
                            fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                  ],
                  if (_photoText.isEmpty)
                    Text(tr('cam_noTextFound'),
                        style: TextStyle(color: _c, fontSize: 15))
                  else ...<Widget>[
                    Text(_photoText,
                        style: const TextStyle(
                            color: Color(0xFFC9D2E0), fontSize: 15)),
                    const SizedBox(height: 8),
                    Text(
                        _photoTrans.isNotEmpty
                            ? _photoTrans
                            : _detectedName == tr('cam_unknownLanguage')
                                ? tr('cam_notSupportedYet')
                                : tr('cam_translating'),
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 21,
                            fontWeight: FontWeight.w700)),
                  ],
                  if (_saveStatus.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 10),
                    Text(_saveStatus,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: _saveStatus.contains('✓')
                                ? const Color(0xFF8FD18A)
                                : _c,
                            fontSize: 13)),
                  ],
                  const SizedBox(height: 14),
                  _photoButton(
                      label: tr('cam_newPhoto'), filled: true, onTap: _resumeLive),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _photoButton(
      {required String label,
      required bool filled,
      required VoidCallback? onTap}) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          color: filled ? _c : Colors.transparent,
          borderRadius: BorderRadius.circular(T.rPill),
          border: Border.all(color: _c, width: 2),
        ),
        child: Text(label,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w700)),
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
            _overlayLabel(mapBox(blk.box), _tr[blk.text] ?? '', view),
      ],
    );
  }

  Widget _overlayLabel(Rect r, String text, Size view) {
    if (text.isEmpty) return const SizedBox.shrink();
    // Keep the label fully on-screen even when its block runs off an edge.
    final double w = r.width.clamp(40.0, view.width - 4);
    final double left = r.left.clamp(2.0, math.max(2.0, view.width - w - 2));
    final double top = r.top.clamp(2.0, math.max(2.0, view.height - 24));
    return Positioned(
      left: left,
      top: top,
      width: w,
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
              icon: Icon(Icons.chevron_left, color: T.fg(_c), size: 38),
              onPressed: () => Navigator.of(context).pop(),
            ),
            // Same left/right order as the home language bar (your language on
            // the left, the language you're reading on the right).
            Expanded(
                child: _langTab(
                    tr('cam_showIn'), languageLabel(_into), _pickInto)),
            IconButton(
              icon: Icon(Icons.swap_horiz, color: T.fg(_c), size: 28),
              onPressed: _swap,
            ),
            Expanded(
                child: _langTab(
                    tr('cam_reading'),
                    _from == 'auto' ? tr('cam_autoDetect') : languageLabel(_from),
                    _pickFrom)),
            const SizedBox(width: 6),
          ],
        ),
      ),
    );
  }

  Widget _langTab(String label, String value, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: TextStyle(color: T.fg(_c), fontSize: 11)),
          const SizedBox(height: 1),
          Text(value,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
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
        alignment: Alignment.center,
        // Shutter — take a real photo (saved + translated, online or offline).
        child: GestureDetector(
          onTap: _capturing ? null : _capture,
          child: Container(
            width: 74,
            height: 74,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: Colors.white24,
              border: Border.all(color: Colors.white, width: 4),
            ),
            child: const Icon(Icons.camera_alt, color: Colors.white, size: 34),
          ),
        ),
      ),
    );
  }

  Widget _errorView(String code) {
    final String msg = switch (code) {
      'live-unsupported' =>
        trv('cam_errLiveUnsupported', {'lang': languageLabel(_from)}),
      'no-permission' => tr('cam_errNoPermission'),
      _ => tr('cam_errCameraFailed'),
    };
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.photo_camera, color: Colors.white54, size: 56),
            const SizedBox(height: 16),
            Text(msg,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    color: Colors.white, fontSize: 17, height: 1.5)),
            const SizedBox(height: 24),
            SizedBox(
              width: 220,
              child: TakiButton(
                color: _c,
                icon: Icons.chevron_left_rounded,
                label: tr('cam_back'),
                onTap: () => Navigator.of(context).pop(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
