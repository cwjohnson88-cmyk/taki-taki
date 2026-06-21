/// Camera OCR translate: photograph text (a menu/sign), recognize it on-device
/// (ML Kit for Latin/CJK, Tesseract for Thai), translate it into your language.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_cropper/image_cropper.dart';
import 'package:image_picker/image_picker.dart';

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
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text('Language in the photo'),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final AppLanguage l in readable)
                    ListTile(
                      title: Text(l.name),
                      trailing:
                          l.code == _ocrLang ? const Icon(Icons.check) : null,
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
    return Scaffold(
      appBar: AppBar(title: const Text('Camera translate')),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (!isOcrSupported(widget.theirLang))
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'Camera OCR for ${languageName(widget.theirLang)} is coming soon. '
                  'You can still read other languages below.',
                  style: TextStyle(color: Theme.of(context).colorScheme.primary),
                ),
              ),
            OutlinedButton.icon(
              onPressed: _busy ? null : _pickReadingLanguage,
              icon: const Icon(Icons.translate),
              label: Text(
                  'Reading: ${languageName(_ocrLang)}  →  ${languageName(widget.myLang)}'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed:
                        _busy ? null : () => _capture(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt),
                    label: const Text('Camera'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed:
                        _busy ? null : () => _capture(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library),
                    label: const Text('Gallery'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_imagePath != null)
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 180),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(File(_imagePath!), fit: BoxFit.contain),
                ),
              ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            Expanded(
              child: ListView(
                children: [
                  if (_recognized.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    _Panel(
                        label: 'Recognized (${languageName(_ocrLang)})',
                        text: _recognized),
                    const SizedBox(height: 12),
                    _Panel(
                        label: 'Translation (${languageName(widget.myLang)})',
                        text: _translated.isEmpty ? '…' : _translated),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Panel extends StatelessWidget {
  const _Panel({required this.label, required this.text});
  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelMedium),
          const SizedBox(height: 6),
          SelectableText(text),
        ],
      ),
    );
  }
}
