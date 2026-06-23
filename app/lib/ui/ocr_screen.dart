/// Camera OCR translate: photograph text (a menu/sign), recognize it on-device
/// (ML Kit for Latin/CJK, Tesseract for Thai), translate it into your language.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';

import '../brand.dart';
import '../languages.dart';
import '../pipeline/adapters/mlkit_text_recognizer.dart';
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/adapters/routing_text_recognizer.dart';
import '../pipeline/adapters/tesseract_text_recognizer.dart';
import '../pipeline/image_text_recognizer.dart';
import '../pipeline/pipeline_events.dart';

class OcrScreen extends StatefulWidget {
  const OcrScreen({super.key, required this.myLang, required this.theirLang});

  /// The owner's language — OCR output is translated INTO this.
  final String myLang;

  /// Default language to read (the foreign side).
  final String theirLang;

  @override
  State<OcrScreen> createState() => _OcrScreenState();
}

class _OcrScreenState extends State<OcrScreen> {
  final ImagePicker _picker = ImagePicker();
  final ImageTextRecognizer _recognizer =
      RoutingTextRecognizer(MlKitTextRecognizer(), TesseractTextRecognizer());
  final OfflineTranslator _translator = OfflineTranslator();

  late String _ocrLang = isOcrSupported(widget.theirLang)
      ? widget.theirLang
      : 'en'; // fall back to a readable language
  String? _imagePath;
  String _recognized = '';
  String _translated = '';
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _recognizer.close();
    _translator.dispose();
    super.dispose();
  }

  Future<void> _capture(ImageSource source) async {
    try {
      final XFile? file =
          await _picker.pickImage(source: source, imageQuality: 90);
      if (file == null) return;

      // Crop to just the text — this is what removes surrounding clutter so OCR
      // reads only the words you want.
      final CroppedFile? cropped = await ImageCropper().cropImage(
        sourcePath: file.path,
        uiSettings: [
          AndroidUiSettings(
            toolbarTitle: 'Crop to the text',
            lockAspectRatio: false,
            hideBottomControls: false,
          ),
          IOSUiSettings(title: 'Crop to the text'),
        ],
      );
      if (cropped == null) return; // user cancelled the crop

      setState(() {
        _imagePath = cropped.path;
        _recognized = '';
        _translated = '';
        _error = null;
        _busy = true;
      });

      final String text = await _recognizer.recognize(cropped.path, _ocrLang);
      final String trimmed = text.trim();
      if (trimmed.isEmpty) {
        setState(() {
          _busy = false;
          _error = 'No text found — try a clearer, closer shot.';
        });
        return;
      }

      final String translated = await _translate(trimmed);
      if (!mounted) return;
      setState(() {
        _recognized = trimmed;
        _translated = translated;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Could not read the image: $e';
      });
    }
  }

  Future<String> _translate(String text) async {
    // Same translation language on both sides → nothing to translate.
    if (languageFor(_ocrLang).mtCode == languageFor(widget.myLang).mtCode) {
      return text;
    }
    String out = '';
    await for (final MtEvent e
        in _translator.translate(text, _ocrLang, widget.myLang)) {
      if (e is MtFinal) out = e.text;
    }
    return out;
  }

  Future<void> _pickReadingLanguage() async {
    final List<AppLanguage> readable =
        kSupportedLanguages.where((l) => isOcrSupported(l.code)).toList();
    final String? picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: K.navy,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Language in the photo',
                  style: TextStyle(color: K.gold, fontSize: 16)),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final AppLanguage l in readable)
                    ListTile(
                      title:
                          Text(l.name, style: const TextStyle(color: K.cream)),
                      trailing: l.code == _ocrLang
                          ? const Icon(Icons.check, color: K.gold)
                          : null,
                      onTap: () => Navigator.pop(ctx, l.code),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (picked != null) setState(() => _ocrLang = picked);
  }

  @override
  Widget build(BuildContext context) {
    return KFrame(
      title: 'Camera',
      onBack: () => Navigator.of(context).pop(),
      trailing: InkWell(
        onTap: _busy ? null : () => _capture(ImageSource.gallery),
        borderRadius: BorderRadius.circular(20),
        child: const Icon(Icons.photo_library, color: K.gold, size: 24),
      ),
      body: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: _busy ? null : _pickReadingLanguage,
              borderRadius: BorderRadius.circular(K.rPill),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                decoration: BoxDecoration(
                  color: K.cream,
                  borderRadius: BorderRadius.circular(K.rPill),
                  border: Border.all(color: K.gold, width: K.pillBorder),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.translate, color: K.blue, size: 20),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                          '${languageName(_ocrLang)}  →  ${languageName(widget.myLang)}',
                          style: const TextStyle(
                              color: K.navy,
                              fontSize: 16,
                              fontWeight: FontWeight.w600)),
                    ),
                  ],
                ),
              ),
            ),
            if (!isOcrSupported(widget.theirLang))
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  'Camera reading for ${languageName(widget.theirLang)} is coming soon — you can still read other languages.',
                  style: const TextStyle(color: K.gold, fontSize: 13),
                ),
              ),
            const SizedBox(height: 12),
            if (_imagePath != null)
              Container(
                constraints: const BoxConstraints(maxHeight: 170),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(K.rBox),
                  border: Border.all(color: K.gold, width: K.pillBorder),
                ),
                clipBehavior: Clip.antiAlias,
                child: Image.file(File(_imagePath!), fit: BoxFit.contain),
              ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator(color: K.gold)),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!, style: const TextStyle(color: K.stop)),
              ),
            Expanded(
              child: ListView(
                children: [
                  if (_recognized.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _Panel(label: languageName(_ocrLang), text: _recognized, mine: false),
                    const SizedBox(height: 10),
                    _Panel(
                        label: languageName(widget.myLang),
                        text: _translated.isEmpty ? '…' : _translated,
                        mine: true),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 10),
            KActionButton(
              icon: Icons.camera_alt,
              label: 'Take photo',
              onTap: _busy ? null : () => _capture(ImageSource.camera),
            ),
          ],
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.label, required this.text, required this.mine});
  final String label;
  final String text;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: mine ? K.blue : K.cream,
        borderRadius: BorderRadius.circular(K.rBox),
        border: Border.all(color: K.gold, width: K.boxBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(
                  color: mine ? const Color(0xFFD8C79A) : K.creamMuted,
                  fontSize: 12,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          SelectableText(text,
              style: TextStyle(
                  color: mine ? K.cream : K.navy,
                  fontSize: mine ? 19 : 16,
                  fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}
