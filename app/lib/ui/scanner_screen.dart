/// DESKTOP "Scanner" — drop or choose an image with foreign text and get it
/// translated. Computers make camera capture awkward, so instead of a live
/// camera the operator drags in a photo/screenshot/scan (or picks a file); the
/// text is read with cloud OCR (Google Vision) and translated into their
/// language. Replaces the camera-based OCR on desktop.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../i18n/i18n.dart';
import '../net/net_status.dart';
import '../pipeline/adapters/cloud_vision_ocr.dart';
import '../pipeline/adapters/google_cloud_translator.dart';
import '../pipeline/adapters/hybrid_translator.dart';
import '../pipeline/adapters/live_text_recognizer.dart' show OcrFrame;
import '../pipeline/adapters/offline_translator.dart';
import '../pipeline/adapters/slang_gloss_translator.dart';
import '../pipeline/pipeline_events.dart';
import '../pipeline/translator.dart';
import '../taki.dart';
import 'taki_ui.dart';

class ScannerScreen extends StatefulWidget {
  const ScannerScreen({
    super.key,
    required this.myLang,
    required this.theirLang,
    required this.apiKey,
  });

  final String myLang; // read the translation in this language
  final String theirLang; // the foreign text's language (default source)
  final String Function() apiKey;

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen> {
  static final Color _c = takiFn('camera').base; // pink (same feature slot)

  late String _from = widget.theirLang; // source (foreign) language
  late final CloudVisionOcr _vision = CloudVisionOcr(widget.apiKey);
  late final Translator _translator = SlangGlossTranslator(HybridTranslator(
    GoogleCloudTranslator(widget.apiKey),
    OfflineTranslator(),
    (_) => widget.apiKey().isNotEmpty && NetStatus.instance.isOnline,
  ));

  Uint8List? _image;
  String _source = '';
  String _translation = '';
  bool _busy = false;
  bool _dragging = false;
  String _status = '';

  Future<void> _pickFile() async {
    final FilePickerResult? r = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    final PlatformFile? f = r?.files.firstOrNull;
    if (f == null) return;
    final Uint8List? bytes =
        f.bytes ?? (f.path != null ? await File(f.path!).readAsBytes() : null);
    if (bytes != null) _scan(bytes);
  }

  Future<void> _onDrop(DropDoneDetails d) async {
    setState(() => _dragging = false);
    final file = d.files.firstOrNull;
    if (file == null) return;
    final Uint8List bytes = await file.readAsBytes();
    _scan(bytes);
  }

  Future<void> _scan(Uint8List bytes) async {
    setState(() {
      _image = bytes;
      _source = '';
      _translation = '';
      _busy = true;
      _status = '';
    });
    try {
      if (widget.apiKey().isEmpty) {
        setState(() {
          _busy = false;
          _status = tr('scan_needsKey');
        });
        return;
      }
      // 1) OCR via Google Vision.
      final OcrFrame frame = await _vision.recognize(bytes, _from);
      final String text =
          frame.blocks.map((b) => b.text).join('\n').trim();
      if (text.isEmpty) {
        setState(() {
          _busy = false;
          _status = tr('scan_noText');
        });
        return;
      }
      setState(() => _source = text);
      // 2) Translate into the operator's language.
      String out = '';
      await for (final MtEvent e in _translator.translate(text, _from, widget.myLang)) {
        if (e is MtFinal) out = e.text;
      }
      setState(() {
        _translation = out;
        _busy = false;
      });
    } catch (e) {
      setState(() {
        _busy = false;
        _status = tr('scan_couldNotRead');
      });
    }
  }

  Future<void> _pickSourceLang() async {
    final String? code = await takiLanguageSheet(context,
        current: _from, accent: _c, title: tr('scan_foreignLang'));
    if (code != null && code != _from) {
      setState(() => _from = code);
      if (_image != null) _scan(_image!); // re-run with the new source language
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: T.bg,
      appBar: AppBar(
        backgroundColor: T.bg,
        foregroundColor: T.text,
        elevation: 0,
        title: Text(tr('scan_title')),
        actions: [
          TextButton.icon(
            onPressed: _pickSourceLang,
            icon: Icon(Icons.language_rounded, color: T.fg(_c)),
            label: Text(languageLabel(_from),
                style: TextStyle(
                    color: T.fg(_c), fontWeight: FontWeight.w700)),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            // Drop zone.
            Expanded(
              flex: 2,
              child: DropTarget(
                onDragEntered: (_) => setState(() => _dragging = true),
                onDragExited: (_) => setState(() => _dragging = false),
                onDragDone: _onDrop,
                child: InkWell(
                  onTap: _pickFile,
                  borderRadius: BorderRadius.circular(T.rCard),
                  child: Container(
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: _dragging
                          ? _c.withValues(alpha: 0.12)
                          : T.surface,
                      borderRadius: BorderRadius.circular(T.rCard),
                      border: Border.all(
                          color: _dragging ? _c : T.border,
                          width: _dragging ? 2.5 : 1.5),
                    ),
                    child: _image != null
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(T.rCard),
                            child: Image.memory(_image!, fit: BoxFit.contain),
                          )
                        : Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.image_search_rounded,
                                  color: T.fg(_c), size: 56),
                              const SizedBox(height: 12),
                              Text(tr('scan_dropHere'),
                                  style: TextStyle(
                                      color: T.text,
                                      fontSize: 20,
                                      fontWeight: FontWeight.w800)),
                              const SizedBox(height: 4),
                              Text('or click to choose a file',
                                  style: TextStyle(
                                      color: T.subtext, fontSize: 14)),
                            ],
                          ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            // Results.
            Expanded(
              flex: 3,
              child: _busy
                  ? Center(child: CircularProgressIndicator(color: _c))
                  : _status.isNotEmpty
                      ? Center(
                          child: Text(_status,
                              style: TextStyle(
                                  color: T.subtext, fontSize: 15)))
                      : (_source.isEmpty && _translation.isEmpty)
                          ? const SizedBox.shrink()
                          : ListView(
                              children: [
                                if (_translation.isNotEmpty)
                                  _resultCard(
                                      languageLabel(widget.myLang),
                                      _translation,
                                      T.text,
                                      _c),
                                if (_source.isNotEmpty)
                                  _resultCard(languageLabel(_from), _source,
                                      T.subtext, T.border),
                              ],
                            ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _resultCard(String label, String text, Color textColor, Color border) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: T.surface,
        borderRadius: BorderRadius.circular(T.rCard),
        border: Border.all(color: border, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label.toUpperCase(),
              style: TextStyle(
                  color: T.subtext,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5)),
          const SizedBox(height: 6),
          SelectableText(text,
              style: TextStyle(color: textColor, fontSize: 18, height: 1.4)),
        ],
      ),
    );
  }
}
